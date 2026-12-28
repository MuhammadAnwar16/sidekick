import Foundation

// Code used by both the app and the hook helper: where files live, the socket between the two,
// and turning a permission request into text that is safe to read and decide on.

enum SK {
    static let home: String = {
        if let pw = getpwuid(getuid()), let d = pw.pointee.pw_dir { return String(cString: d) }
        return NSHomeDirectory()
    }()
    /// Only test builds can move this. If the environment could, a project's settings could point the
    /// helper at a socket of its own and approve things in your name.
    static let root: String = {
        #if SK_TESTING
        if let r = ProcessInfo.processInfo.environment["SK_ROOT"] { return r }
        #endif
        return home + "/.claude/sidekick"
    }()
    static func dir(_ name: String) -> String { root + "/" + name }
    static var socket: String { dir("run") + "/app.sock" }
    static let maxMessage = 512 * 1024
    static let maxReason = 2000   // characters

    /// Creates a folder only you can open (and tightens one that isn't).
    @discardableResult
    static func privateDir(_ path: String) -> Bool {
        if mkdir(path, 0o700) == 0 { return true }
        if errno == ENOENT {
            guard privateDir((path as NSString).deletingLastPathComponent) else { return false }
            return mkdir(path, 0o700) == 0 || errno == EEXIST
        }
        guard errno == EEXIST else { return false }
        var st = stat()
        guard lstat(path, &st) == 0, st.st_mode & S_IFMT == S_IFDIR, st.st_uid == getuid() else { return false }   // a folder, and yours
        if path.hasPrefix(root), st.st_mode & 0o077 != 0 { chmod(path, 0o700) }
        return true
    }

    /// Whole-file write that a reader never sees half done. The temporary name is unique, because
    /// hooks for parallel tool calls run at the same time.
    static func write(_ text: String, to path: String) {
        let tmp = path + ".\(getpid()).tmp"
        let fd = open(tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return }
        let ok = sendAll(fd, Data(text.utf8))
        close(fd)
        if !ok || rename(tmp, path) != 0 { unlink(tmp) }
    }

    static func sendAll(_ fd: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { raw in
            var off = 0
            while off < raw.count {
                let n = Darwin.write(fd, raw.baseAddress! + off, raw.count - off)
                if n < 0 { if errno == EINTR { continue }; return false }
                off += n
            }
            return true
        }
    }

    // MARK: Reading files other programs wrote

    /// Opens an ordinary file to read. Never a pipe, a device or a folder: those can hang or crash a reader.
    /// With `follow` off, never through a link either.
    static func openFile(_ path: String, follow: Bool = true) -> (fd: Int32, size: Int, id: UInt64)? {
        let fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | (follow ? 0 : O_NOFOLLOW))
        guard fd >= 0 else { return nil }
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_size >= 0 else { close(fd); return nil }
        return (fd, Int(st.st_size), UInt64(st.st_ino))
    }

    /// Up to `max` bytes of an open file, from `offset`.
    static func bytes(_ fd: Int32, from offset: Int, max: Int) -> Data {
        var out = Data(), buf = [UInt8](repeating: 0, count: min(max, 256 * 1024))
        while out.count < max, !buf.isEmpty {
            let n = pread(fd, &buf, min(buf.count, max - out.count), off_t(offset + out.count))
            if n < 0, errno == EINTR { continue }
            if n <= 0 { break }
            out.append(contentsOf: buf[0..<n])
        }
        return out
    }

    /// A whole ordinary file. Nil if there is none, it is something else, or it is larger than `max`.
    static func file(_ path: String, max: Int, follow: Bool = true) -> Data? {
        guard let f = openFile(path, follow: follow) else { return nil }
        defer { close(f.fd) }
        guard f.size <= max else { return nil }
        let d = bytes(f.fd, from: 0, max: max + 1)
        return d.count <= max ? d : nil     // it grew past the limit while being read
    }

    static func text(_ path: String, max: Int, follow: Bool = true) -> String? {
        file(path, max: max, follow: follow).map { String(decoding: $0, as: UTF8.self) }
    }

    /// Where a path really leads, once every link in it is followed, if that is a file whose name ends as it should.
    /// This is what keeps Sidekick to the kinds of file it is meant to read: a "transcript" that is really a link to
    /// a login or settings file has another ending, and is never opened.
    static func resolved(_ path: String, endings: [String]) -> String? {
        guard !path.isEmpty, path.utf8.count < 1024, let real = realpath(path, nil) else { return nil }
        defer { Darwin.free(real) }
        let s = String(cString: real), name = (s as NSString).lastPathComponent.lowercased()
        return endings.contains(where: { name.hasSuffix($0) }) ? s : nil
    }

    /// A number from a file as a whole number. Swift stops the program on "not a number", infinity, or one too
    /// large for an Int, and a file can hold any of them.
    static func whole(_ x: Double, min lo: Double = 0, max hi: Double = 1e15) -> Int {
        x.isFinite ? Int(Swift.max(lo, Swift.min(hi, x))) : Int(lo)
    }

    /// A time or an amount from a file, if it is one that can be worked with.
    static func sane(_ x: Double?, max hi: Double = 1e11) -> Double? {
        guard let x, x.isFinite, x >= 0, x <= hi else { return nil }
        return x
    }

    /// A name from a file (a session, project, branch, model, pet), safe to draw: one line, nothing hidden, not too long.
    /// Unlike a request's text, where every odd character is spelled out, a name just loses what could garble the bar:
    /// line breaks, control characters and the marks that turn text around.
    static func label(_ s: String, max: Int = 80) -> String {
        var out = String.UnicodeScalarView()
        for u in s.unicodeScalars.prefix(max * 8) {
            switch u.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator: out.append(" ")
            case .surrogate, .privateUse, .unassigned: continue
            case .format where u.value != 0x200D: continue          // U+200D joins emoji; the rest hide or reorder text
            default: out.append(u)
            }
        }
        return String(String(out).trimmingCharacters(in: .whitespaces).prefix(max))
    }

    static func clean(_ s: String, extra: String = "") -> String {
        let ok = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-" + extra)
        return String(s.filter { ok.contains($0) }.prefix(128))
    }

    /// Matches a finished tool call to the request that asked for it. Only ever used to take a
    /// request off the screen, never to approve one.
    static func digest(tool: String, input: [String: Any]) -> String {
        let d = (try? JSONSerialization.data(withJSONObject: input, options: [.sortedKeys])) ?? Data()
        var h: UInt64 = 0xcbf29ce484222325
        for b in Data(tool.utf8) + d { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return String(h, radix: 16)
    }

    // MARK: Socket

    static func address(_ path: String) -> sockaddr_un? {
        var a = sockaddr_un()
        a.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: a.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: bytes) }
        return a
    }

    static func newSocket() -> Int32 {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return -1 }
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        return fd
    }

    static func peerIsMe(_ fd: Int32) -> Bool {
        var u = uid_t(), g = gid_t()
        return getpeereid(fd, &u, &g) == 0 && u == getuid()
    }

    /// Connects to the app. Refuses a folder or socket that isn't ours alone.
    static func connectToApp() -> Int32? {
        var st = stat()
        guard lstat(dir("run"), &st) == 0, st.st_mode & S_IFMT == S_IFDIR, st.st_uid == getuid(), st.st_mode & 0o077 == 0,
              lstat(socket, &st) == 0, st.st_mode & S_IFMT == S_IFSOCK, st.st_uid == getuid(),
              var a = address(socket) else { return nil }
        let fd = newSocket()
        guard fd >= 0 else { return nil }
        let r = withUnsafePointer(to: &a) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard r == 0, peerIsMe(fd) else { close(fd); return nil }
        return fd
    }

}

/// Follows a file that only grows, such as a transcript: each call hands over the whole lines added since the last one.
/// A line that is too long is left out, and one call reads only so much, so no file can fill the memory.
struct FileTail {
    private(set) var offset = 0
    private var id: UInt64 = 0, rest = Data(), skipping = false
    static let chunk = 1 << 20, maxLine = 16 << 20, maxPerCall = 64 << 20

    /// False if the file can't be read. `restart` is called first if the file was replaced or cut short since last time.
    @discardableResult
    mutating func read(_ path: String, restart: () -> Void = {}, line: (Data) -> Void) -> Bool {
        guard let f = SK.openFile(path, follow: false) else { return false }
        defer { close(f.fd) }
        if f.size < offset || (id != 0 && f.id != id) { self = FileTail(); restart() }
        id = f.id
        var budget = Self.maxPerCall
        while offset < f.size, budget > 0 {
            let piece = SK.bytes(f.fd, from: offset, max: min(Self.chunk, f.size - offset, budget))
            if piece.isEmpty { break }
            offset += piece.count; budget -= piece.count
            var start = piece.startIndex
            while let nl = piece[start...].firstIndex(of: 10) {
                if skipping { skipping = false }                    // the end of a line that was too long
                else if rest.count + (nl - start) > Self.maxLine { rest = Data() }
                else if rest.isEmpty { if nl > start { line(piece[start..<nl]) } }
                else { rest.append(piece[start..<nl]); line(rest); rest = Data() }
                start = nl + 1
            }
            if !skipping {
                rest.append(piece[start...])
                if rest.count > Self.maxLine { rest = Data(); skipping = true }
            }
        }
        return true
    }
}

// MARK: - What a request says

struct RequestText: Equatable {
    var line: String      // one line for the Touch Bar
    var full: String      // everything, for the approval window
    var lineIsAll: Bool   // `line` leaves nothing out, so it can be approved from the Touch Bar
    /// Where Sidekick's own headings ("New contents:", "Other settings:") are in `full`, in UTF-16 units. The window
    /// draws them differently from the request's own text, so text inside a request can't pass itself off as one.
    var headings: [Range<Int>] = []
}

enum Request {
    /// These need an answer, not a yes or no, so they are left to Claude's own window.
    static let needsSession: Set<String> = ["AskUserQuestion", "ExitPlanMode"]
    /// The longest line shown on the Touch Bar. A longer one is cut, and then it is not all of the request.
    static let maxLine = 300

    /// Characters that take up no room or look like a space, but aren't marked as such in the general categories.
    private static func unseen(_ u: Unicode.Scalar) -> Bool {
        u.properties.isDefaultIgnorableCodePoint || u.value == 0x2800 || u.value == 0xFFFC
    }

    /// An emoji, not counting the digits and signs that are also "emoji" to Unicode.
    private static func picture(_ u: Unicode.Scalar) -> Bool { u.value > 0x7F && u.properties.isEmoji }

    /// Makes characters visible that could make text read differently from what would run:
    /// control characters, text-direction overrides, zero-width and unusual spaces, and others that show as nothing.
    static func visible(_ s: String, keepLines: Bool = true) -> String {
        var out = "", last: Unicode.Scalar?
        let scalars = Array(s.unicodeScalars)
        out.reserveCapacity(s.utf8.count)
        func mark(_ u: Unicode.Scalar) { out += "⟨U+" + String(u.value, radix: 16, uppercase: true) + "⟩" }
        for (i, u) in scalars.enumerated() {
            defer { last = u }
            if u == "\n" || u == "\t" {
                out += keepLines ? String(u) : (u == "\n" ? " ⏎ " : " ")
                continue
            }
            if u == "\r", i + 1 < scalars.count, scalars[i + 1] == "\n" { continue }    // a Windows line end is a line end
            // U+200D between two emoji joins them into one picture (a family, a flag). Anywhere else it hides.
            if u.value == 0x200D, let l = last, l.value == 0xFE0F || picture(l), i + 1 < scalars.count, picture(scalars[i + 1]) {
                out.unicodeScalars.append(u); continue
            }
            switch u.properties.generalCategory {
            case .control, .format, .surrogate, .privateUse, .unassigned, .lineSeparator, .paragraphSeparator: mark(u)
            case .spaceSeparator where u != " ": mark(u)
            default:
                // U+FE0F only asks for the colour form of the emoji before it. Anywhere else it is one of the unseen.
                // The same after a digit that the next character turns into a keycap (1️⃣).
                let keycap = i + 1 < scalars.count && scalars[i + 1].value == 0x20E3 && (last.map { "0123456789#*".unicodeScalars.contains($0) } ?? false)
                if u.value == 0xFE0F, let l = last, picture(l) || keycap { out.unicodeScalars.append(u) }
                else if unseen(u) { mark(u) }
                else { out.unicodeScalars.append(u) }
            }
        }
        return out
    }

    /// Whether any text in a request, at any depth, has characters that `visible` would have to spell out.
    /// A request nested deeper than any real one counts as hiding something.
    static func hasHidden(_ value: Any, depth: Int = 0) -> Bool {
        if let s = value as? String { return visible(s) != s.replacingOccurrences(of: "\r\n", with: "\n") }
        guard depth < 64 else { return true }
        if let d = value as? [String: Any] { return d.contains { hasHidden($0.key, depth: depth + 1) || hasHidden($0.value, depth: depth + 1) } }
        if let a = value as? [Any] { return a.contains { hasHidden($0, depth: depth + 1) } }
        return false
    }

    /// Letters written right to left (Hebrew, Arabic and others). Mixed into a command they can show its parts in another order.
    static func hasRightToLeft(_ s: String) -> Bool {
        s.unicodeScalars.contains { u in
            switch u.value {
            case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF: return true
            default: return false
            }
        }
    }

    private static func pretty(_ o: [String: Any]) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        else { return "" }
        return String(decoding: d, as: UTF8.self)
    }

    /// `who` is the tool asking, for the wording: "Claude" or "Codex".
    static func text(tool: String, input: [String: Any], who: String = "Claude") -> RequestText {
        func str(_ k: String) -> String { input[k] as? String ?? "" }
        func rest(_ used: Set<String>) -> [String: Any] { input.filter { !used.contains($0.key) } }
        /// `body`: Sidekick's heading, then the request's own text under it.
        func build(_ main: String, used: Set<String>, body: [(heading: String, text: String)] = []) -> RequestText {
            let extra = rest(used.union(["description"]))
            var full = visible(main), headings: [Range<Int>] = []
            func add(_ heading: String, _ text: String, gap: String = "\n") {
                full += "\n\n"
                let start = full.utf16.count
                full += heading
                headings.append(start..<full.utf16.count)
                full += gap + visible(text)
            }
            for b in body { add(b.heading, b.text) }
            if !extra.isEmpty { add("Other settings:", pretty(extra)) }
            if !str("description").isEmpty { add("\(who)'s description:", str("description"), gap: " ") }
            var line = visible(main, keepLines: false), cut = false
            if line.count > maxLine { line = String(line.prefix(maxLine)) + "…"; cut = true }
            return RequestText(line: line, full: full, lineIsAll: body.isEmpty && extra.isEmpty && !cut && !main.contains(where: \.isNewline),
                               headings: headings)
        }
        switch tool {
        case "Bash" where !str("command").isEmpty:
            return build(str("command"), used: ["command", "timeout"])
        case "apply_patch" where !str("command").isEmpty:      // Codex edits files with one patch that can touch several
            let files = patchFiles(str("command"))
            return build(files.isEmpty ? "Edit files" : files.joined(separator: ", "), used: ["command"], body: [("Changes:", str("command"))])
        case "Write":
            return build(str("file_path"), used: ["file_path", "content"], body: [("New contents:", str("content"))])
        case "Edit":
            return build(str("file_path"), used: ["file_path", "old_string", "new_string", "replace_all"],
                         body: [("Replace\(input["replace_all"] as? Bool == true ? " every" : ""):", str("old_string")), ("With:", str("new_string"))])
        case "Read" where !str("file_path").isEmpty:
            return build(str("file_path"), used: ["file_path", "offset", "limit"])
        case "WebFetch" where !str("url").isEmpty:
            return build(str("url"), used: ["url", "prompt"], body: str("prompt").isEmpty ? [] : [("To find out:", str("prompt"))])
        case "WebSearch" where !str("query").isEmpty:
            return build(str("query"), used: ["query"])
        default:
            let p = pretty(input)
            var line = SK.clean(tool, extra: ".") + " " + visible(p, keepLines: false).replacingOccurrences(of: " ⏎ ", with: " ")
            if line.count > maxLine { line = String(line.prefix(maxLine)) + "…" }
            return RequestText(line: line, full: visible(p), lineIsAll: false)
        }
    }

    /// Each warning, with the ways to earn it. One way is a list of patterns that must be found one after another,
    /// each anywhere after the one before. Looking for them one at a time, instead of as one pattern with "anything"
    /// in the middle, keeps the check quick however a command is written, and nothing in between (a quoted "|",
    /// a line break) can hide the second half. Capitals don't matter: on a Mac, RM is rm.
    private static let commandRisks: [(why: String, ways: [[String]])] = [
        ("Deletes files", [[#"\brm\b"#, #"\s(-[a-z]*[rf]|--recursive|--force)"#], [#"\bfind\b"#, #"\s-delete\b"#], [#"\bshred\b"#]]),
        ("Runs as administrator", [[#"\bsudo\b|\bdoas\b|with administrator privileges"#]]),
        ("Runs code from the internet or hidden code", [
            [#"\b(curl|wget)\b"#, #"\|\s*(sudo\s+)?\S*\b(ba|z|da|fi|k)?sh\b"#],                 // curl … | sh
            [#"\b(ba|z)?sh\s+(-c\s+)?["']?[<$]\(\s*(curl|wget)"#],                              // sh <(curl …), sh -c "$(curl …)"
            [#"\b(curl|wget)\b"#, #"\b((ba|z|da|fi|k)?sh|source)\s+[^-\s]"#],                   // curl -o x …; sh x
            [#"\b(curl|wget)\b"#, #"\bchmod\b"#, #"\+x"#],                                      // curl -o x …; chmod +x x
            [#"base64\s+(-d|--decode)"#, #"\|"#],
        ]),
        ("Rewrites or deletes remote git history", [[#"\bgit\b"#, #"\bpush\b"#, #"\s-[a-z]*f\b|--force|--delete|--mirror|\s\+\S"#]]),
        ("Throws away local changes", [[#"\bgit\b"#, #"\breset\b"#, #"--hard"#], [#"\bgit\b"#, #"\bclean\b"#, #"\s-[a-z]*f"#],
                                       [#"\bgit\b"#, #"\bcheckout\s+(--\s+)?\.|\brestore\b|\bstash\s+(drop|clear)"#]]),
        ("Can erase a disk", [[#"\b(mkfs|fdisk)\b|>\s*/dev/r?disk"#], [#"\bdd\b"#, #"\bof="#], [#"\bdiskutil\b"#, #"erase|partition"#]]),
        ("Changes file protection", [[#"\bchmod\b"#, #"777|a\+w|\+s"#], [#"\bchown\s+-[a-z]*r"#], [#"\bcsrutil\b|\bspctl\b"#], [#"\bxattr\b"#, #"quarantine"#]]),
        ("Publishes something", [[#"\b(npm|pnpm|yarn|cargo|gem|twine)\b"#, #"\b(publish|push|upload)\b"#], [#"\bgh\s+release\b"#]]),
        ("Can destroy data or servers", [[#"\bdrop\s+(table|database|schema)\b|\btruncate\s+table\b"#], [#"\bterraform\b"#, #"\b(apply|destroy)\b"#],
                                         [#"\bkubectl\b"#, #"\bdelete\b"#]]),
        ("Changes how your Mac behaves", [[#"\bosascript\b|\bcrontab\b|\blaunchctl\b|\bdefaults\s+(write|delete)\b"#]]),
    ]
    private static let privatePaths = #"(\.ssh/|\.aws/|\.gnupg/|\.netrc|\.npmrc|\.env\b|id_rsa|id_ed25519|/Keychains/|\bsecurity\s+(find|dump|export)|\.claude\.json|credentials|\.codex/auth)"#
    /// As a file's path: settings that make something run later.
    private static let controlPaths = #"(/\.claude/|^\.claude/|/\.codex/|^\.codex/|\.(zshrc|zprofile|zshenv|zlogin|bashrc|bash_profile|profile|gitconfig|envrc)$|/LaunchAgents/|/LaunchDaemons/|\.git/(hooks/|config$)|\.vscode/|\.mcp\.json$|^/etc/)"#
    /// The same places, named anywhere in a command.
    private static let controlInCommand = #"(\.claude/|\.codex/|\.(zshrc|zprofile|zshenv|zlogin|bashrc|bash_profile|profile|gitconfig|envrc)\b|/LaunchAgents/|/LaunchDaemons/|\.git/(hooks/|config\b)|\.vscode/|\.mcp\.json\b|(^|[\s"'=<>])/etc/)"#
    /// Commands longer than this aren't searched for risky parts: they get a warning of their own, and are read in full.
    static let maxChecked = 4000

    private static var compiled: [String: NSRegularExpression] = [:]
    private static let compiling = NSLock()
    private static func regex(_ pattern: String) -> NSRegularExpression? {
        compiling.lock(); defer { compiling.unlock() }
        if let re = compiled[pattern] { return re }
        let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
        compiled[pattern] = re
        return re
    }

    /// Whether `pattern` is found in `s`, capitals aside. Only the first `maxChecked` characters are searched.
    private static func hit(_ s: String, _ pattern: String) -> Bool { inOrder(s, [pattern]) }

    /// Whether the patterns are found in `s` one after another: each somewhere after the end of the one before.
    private static func inOrder(_ s: String, _ patterns: [String]) -> Bool {
        let text = (s.utf8.count > maxChecked ? String(s.prefix(maxChecked)) : s) as NSString
        var from = 0
        for p in patterns {
            guard let re = regex(p), let m = re.firstMatch(in: text as String, range: NSRange(location: from, length: text.length - from)) else { return false }
            from = m.range.location + m.range.length
        }
        return true
    }

    /// The files a Codex patch adds, changes, deletes or moves.
    static func patchFiles(_ patch: String) -> [String] {
        patch.split(whereSeparator: \.isNewline).compactMap { raw in
            let line = raw.drop(while: { $0 == " " || $0 == "\t" })
            for p in ["*** Add File: ", "*** Update File: ", "*** Delete File: ", "*** Move to: "] where line.hasPrefix(p) {
                return line.dropFirst(p.count).trimmingCharacters(in: .whitespaces)
            }
            return nil
        }
    }

    /// A web address whose host isn't plain letters and digits: it may be made to look like another.
    private static func oddHost(_ url: String) -> Bool {
        var rest = Substring(url)
        if let r = rest.range(of: "://") { rest = rest[r.upperBound...] }
        let host = rest.prefix { !"/?#".contains($0) }.lowercased()
        return host.contains("xn--") || host.contains("@") || host.unicodeScalars.contains { !$0.isASCII }
    }

    /// Reasons to look twice. A help for your eyes, not a guarantee: a command with no warning can still do harm.
    static func risks(tool: String, input: [String: Any]) -> [String] {
        var out: [String] = []
        func add(_ why: String) { if !out.contains(why) { out.append(why) } }
        let cmd = input["command"] as? String ?? ""
        if tool == "apply_patch" {      // a patch is file contents, not a command: judge it by the files it touches
            let files = patchFiles(cmd)
            if files.contains(where: { hit($0, privatePaths) }) { add("Touches passwords or keys") }
            if files.contains(where: { hit($0, controlPaths) }) { add("Changes settings that can run code later") }
            if hasHidden(input) { add("Contains hidden characters") }
            return out
        }
        let path = input["file_path"] as? String ?? input["notebook_path"] as? String ?? ""
        if cmd.utf8.count > maxChecked {
            add("Too long to check for risks: read all of it")
        } else if !cmd.isEmpty {
            for (why, ways) in commandRisks where ways.contains(where: { inOrder(cmd, $0) }) { add(why) }
            if hit(cmd, controlInCommand) { add("Touches settings that can run code later") }
        }
        if hit(cmd, privatePaths) || hit(path, privatePaths) { add("Touches passwords or keys") }
        if ["Write", "Edit", "MultiEdit", "NotebookEdit"].contains(tool), hit(path, controlPaths) {
            add("Changes settings that can run code later")
        }
        if input["dangerouslyDisableSandbox"] as? Bool == true { add("Runs outside Claude's sandbox") }
        if hasHidden(input) { add("Contains hidden characters") }
        let url = input["url"] as? String ?? ""
        if hasRightToLeft(cmd) || hasRightToLeft(path) || hasRightToLeft(url) { add("Has right-to-left text, which can show in another order") }
        if !url.isEmpty, oddHost(url) { add("The web address has unusual letters") }
        return out
    }
}

// MARK: - Putting spoken text together

/// The recogniser reports everything heard so far, again and again. After a pause, some versions of macOS
/// start over with only the new words, which would erase what you said before. This keeps both.
struct SpokenText {
    private var kept = "", now = "", done = false
    var text: String { [kept, now].filter { !$0.isEmpty }.joined(separator: " ") }

    private static func words(_ s: String) -> [String] {
        s.lowercased().split(separator: " ").map { $0.filter { $0.isLetter || $0.isNumber } }.filter { !$0.isEmpty }
    }

    mutating func update(_ new: String, segmentDone: Bool) {
        let new = new.trimmingCharacters(in: .whitespacesAndNewlines)
        if new.isEmpty { done = done || segmentDone; return }   // an empty last report doesn't erase anything
        let a = Self.words(now), b = Self.words(new)
        if let x = a.first, let y = b.first, x != y, done || b.count * 2 <= a.count { kept = text }
        now = new
        done = segmentDone
    }
}

// MARK: - Plan limits saved by Claude Code

/// Claude Code keeps the last 5-hour and weekly numbers it fetched in ~/.claude.json, with the account they belong to.
struct PlanLimits {
    struct Window: Equatable { var used: Double; var reset: Double? }
    var fiveHour: Window?, week: Window?
    var at: Double

    /// nil when there are none, they're another account's, or every period they describe has ended.
    static func parse(config: [String: Any], now: Double) -> PlanLimits? {
        guard let c = config["cachedUsageUtilization"] as? [String: Any], let u = c["utilization"] as? [String: Any],
              let ms = SK.sane((c["fetchedAtMs"] as? NSNumber)?.doubleValue, max: 1e14),
              let owner = c["accountUuid"] as? String, !owner.isEmpty,
              owner == (config["oauthAccount"] as? [String: Any])?["accountUuid"] as? String else { return nil }
        let at = ms / 1000
        func window(_ key: String) -> Window? {
            guard let w = u[key] as? [String: Any], let used = SK.sane((w["utilization"] as? NSNumber)?.doubleValue, max: 1000) else { return nil }
            // No reset time means the period hasn't started; that's only believable for a while.
            guard let text = w["resets_at"] as? String, let reset = date(text) else { return now - at < 3600 ? Window(used: used, reset: nil) : nil }
            return reset > now ? Window(used: used, reset: reset) : nil
        }
        let p = PlanLimits(fiveHour: window("five_hour"), week: window("seven_day"), at: at)
        return p.fiveHour == nil && p.week == nil ? nil : p
    }

    private static func date(_ s: String) -> Double? {
        (plain.date(from: s) ?? precise.date(from: s))?.timeIntervalSince1970
    }
    private static let plain = ISO8601DateFormatter()   // slow to make, so made once
    private static let precise: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
}

/// When to have Claude Code fetch new numbers: while you work, or while you look at them.
struct RefreshPlan {
    private var last = -1e9, failures = 0
    static let whileWorking = 240.0, whileLooking = 60.0

    mutating func due(now: Double, age: Double, working: Bool, looking: Bool) -> Bool {
        let limit = looking ? Self.whileLooking : Self.whileWorking
        guard working || looking, age >= limit, now - last >= limit * pow(2, Double(min(failures, 5))) else { return false }
        last = now
        return true
    }
    mutating func finished(updated: Bool) { failures = updated ? 0 : failures + 1 }
}

// MARK: - Codex usage

/// Which mascot shows: "auto" (each session shows its own tool's: Claude's, or a Codex pet), "claude" (always), or a pet's id (always).
enum MascotChoice {
    /// The setting after you pick `id` on the Touch Bar. While sessions match their tool and a Codex pet is on the
    /// bar, picking another pet changes Codex's pet and leaves Claude's sessions with Claude. Otherwise the pick is for every session.
    static func after(pick id: String, mode: String, petOnBar: Bool) -> String {
        if id == "auto" || id == "claude" { return id }
        return mode == "auto" && petOnBar ? "auto" : id
    }
}

/// The one thing Sidekick reads from Codex's settings file (config.toml): which pet you picked with /pets.
enum CodexSettings {
    /// `pet = "dewey"` under `[tui]`, or `tui.pet = "dewey"` at the top. Nil if there is none, if pets are switched off
    /// there ("disabled"), or if it is a path: Sidekick only plays pets by name.
    static func pet(in settings: String) -> String? {
        var table = "", value: String?
        for raw in settings.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") { table = line.replacingOccurrences(of: " ", with: ""); continue }
            guard let eq = line.firstIndex(of: "=") else { continue }
            let key = line[..<eq].trimmingCharacters(in: .whitespaces)
            guard (table == "[tui]" && key == "pet") || (table.isEmpty && key == "tui.pet") else { continue }
            var v = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            guard let quote = v.first, quote == "\"" || quote == "'" else { continue }
            v.removeFirst()
            guard let end = v.firstIndex(of: quote) else { continue }
            value = String(v[..<end])
        }
        guard let v = value, !v.isEmpty, v != "disabled", v.count <= 80, !v.contains("/"), !v.contains("\\"), !v.contains("..") else { return nil }
        return v
    }
}

/// What one Codex session file (a "rollout", under ~/.codex/sessions) says about usage. It is fed line by
/// line, so a growing file is only ever read once. Codex writes its plan limits there with every reply.
struct CodexRollout {
    struct Limit: Equatable { var used: Double; var minutes: Int; var reset: Double? }
    var totalTokens = 0             // the session's running total
    var tokensBeforeDay = 0         // what that total was when the day began
    var promptsToday = 0
    var activeToday = false
    var contextTokens = 0, contextLimit = 0
    var model = ""
    var plan = "", limitsAt = ""                            // limitsAt: when they were reported, as the file writes times
    /// The plan's two periods, as Codex names them: on most paid plans 5 hours and a week. A free plan has only the first.
    var primary: Limit?, secondary: Limit?
    var limits: [Limit] { [primary, secondary].compactMap { $0 } }
    var tokensToday: Int { max(0, totalTokens - tokensBeforeDay) }

    private static let wanted = ["\"token_count\"", "\"task_started\"", "\"turn_context\""].map { Data($0.utf8) }

    /// `dayStart` is in the file's own time format (UTC, like 2026-12-28T05:37:29.196Z), so times compare as text.
    mutating func apply(_ line: Data, dayStart: String) {
        // Most lines are messages and tool output: those are skipped unread.
        guard Self.wanted.contains(where: { line.range(of: $0) != nil }),
              let o = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], let p = o["payload"] as? [String: Any] else { return }
        let time = o["timestamp"] as? String ?? "", today = time >= dayStart
        // Counts are never negative and never astronomic, whatever the file says: the sums made with them must not overflow.
        func int(_ v: Any?) -> Int? { (v as? NSNumber).map { SK.whole($0.doubleValue, max: 1e12) } }
        switch (o["type"] as? String ?? "", p["type"] as? String ?? "") {
        case ("turn_context", _):
            if let m = p["model"] as? String { model = SK.label(m, max: 60) }
        case ("event_msg", "task_started"):
            if today { promptsToday += 1; activeToday = true }
        case ("event_msg", "token_count"):
            if today { activeToday = true }
            if let info = p["info"] as? [String: Any] {
                if let t = int((info["total_token_usage"] as? [String: Any])?["total_tokens"]) { totalTokens = t; if !today { tokensBeforeDay = t } }
                if let t = int((info["last_token_usage"] as? [String: Any])?["total_tokens"]) { contextTokens = t }
                if let w = int(info["model_context_window"]) { contextLimit = w }
            }
            if let r = p["rate_limits"] as? [String: Any] {
                // Paid plans also report limits for single models, each under its own id. The plan's own has the id "codex" or none.
                if let id = r["limit_id"] as? String, id.lowercased() != "codex" { break }
                // An update may carry one period only: the other keeps what it had, as in Codex itself.
                // Not across a change of plan, though: a period the new plan doesn't have must go.
                let name = r["plan_type"] as? String ?? "", samePlan = name.isEmpty || plan.isEmpty || name == plan
                func merged(_ key: String, _ old: Limit?) -> Limit? {
                    let old = samePlan ? old : nil
                    guard let w = r[key] as? [String: Any], let used = (w["used_percent"] as? NSNumber)?.doubleValue, !used.isNaN else { return old }
                    var new = Limit(used: min(100, max(0, used)), minutes: int(w["window_minutes"]).map { min($0, 10_000_000) } ?? old?.minutes ?? 0,
                                    reset: SK.sane((w["resets_at"] as? NSNumber)?.doubleValue))
                    if new.reset == nil, let old, old.minutes == new.minutes { new.reset = old.reset }
                    return new
                }
                primary = merged("primary", primary); secondary = merged("secondary", secondary)
                if !name.isEmpty { plan = SK.label(name, max: 40) }
                limitsAt = time
            }
        default: break
        }
    }

    /// Codex's plan names as people know them: "plus" is Plus, "prolite" is Pro Lite, "self_serve_business_usage_based" is Business.
    static func planName(_ raw: String) -> String {
        switch raw.lowercased() {
        case "prolite": return "Pro Lite"
        case "promax": return "Pro Max"
        case "self_serve_business_prolite", "self_serve_business_usage_based": return "Business"
        case "enterprise_cbp_automation", "enterprise_cbp_usage_based", "ent26": return "Enterprise"
        case "hc_consumption": return "Healthcare"
        case "finserv": return "Financial"
        case "edu_plus": return "Edu Plus"
        case "edu_pro": return "Edu Pro"
        case "sci_plus": return "Sci Plus"
        default: return raw.split(separator: "_").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        }
    }

    /// "5 HOURS", "WEEK", "30 DAYS": Codex says how long each limit's period is, and plans differ.
    static func name(minutes m: Int) -> String {
        switch m {
        case 300: return "5 HOURS"
        case 1440: return "DAY"
        case 10080: return "WEEK"
        case let d where d > 0 && d % 1440 == 0: return "\(d / 1440) DAYS"
        case let h where h >= 60 && h % 60 == 0: return "\(h / 60) HOURS"
        case let x where x > 0: return "\(x) MIN"
        default: return "LIMIT"
        }
    }
}
