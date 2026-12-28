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
        guard lstat(path, &st) == 0, st.st_mode & S_IFMT == S_IFDIR else { return false }
        if path.hasPrefix(root), st.st_uid == getuid(), st.st_mode & 0o077 != 0 { chmod(path, 0o700) }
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

// MARK: - What a request says

struct RequestText: Equatable {
    var line: String      // one line for the Touch Bar
    var full: String      // everything, for the approval window
    var lineIsAll: Bool   // `line` leaves nothing out, so it can be approved from the Touch Bar
}

enum Request {
    /// These need an answer, not a yes or no, so they are left to Claude's own window.
    static let needsSession: Set<String> = ["AskUserQuestion", "ExitPlanMode"]

    /// Makes characters visible that could make text read differently from what would run:
    /// control characters, text-direction overrides, zero-width and unusual spaces.
    static func visible(_ s: String, keepLines: Bool = true) -> String {
        var out = ""
        for u in s.unicodeScalars {
            if u == "\n" || u == "\t" {
                out += keepLines ? String(u) : (u == "\n" ? " ⏎ " : " ")
                continue
            }
            switch u.properties.generalCategory {
            case .control, .format, .surrogate, .privateUse, .unassigned, .lineSeparator, .paragraphSeparator:
                out += "⟨U+" + String(u.value, radix: 16, uppercase: true) + "⟩"
            case .spaceSeparator where u != " ":
                out += "⟨U+" + String(u.value, radix: 16, uppercase: true) + "⟩"
            default: out.unicodeScalars.append(u)
            }
        }
        return out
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
        func build(_ main: String, used: Set<String>, body: String = "") -> RequestText {
            let extra = rest(used.union(["description"]))
            var full = main
            if !body.isEmpty { full += "\n\n" + body }
            if !extra.isEmpty { full += "\n\nOther settings:\n" + pretty(extra) }
            if !str("description").isEmpty { full += "\n\n\(who)'s description: " + str("description") }
            return RequestText(line: visible(main, keepLines: false), full: visible(full),
                               lineIsAll: body.isEmpty && extra.isEmpty && !main.contains("\n"))
        }
        switch tool {
        case "Bash" where !str("command").isEmpty:
            return build(str("command"), used: ["command", "timeout"])
        case "apply_patch" where !str("command").isEmpty:      // Codex edits files with one patch that can touch several
            let files = patchFiles(str("command"))
            return build(files.isEmpty ? "Edit files" : files.joined(separator: ", "), used: ["command"], body: "Changes:\n" + str("command"))
        case "Write":
            return build(str("file_path"), used: ["file_path", "content"], body: "New contents:\n" + str("content"))
        case "Edit":
            return build(str("file_path"), used: ["file_path", "old_string", "new_string", "replace_all"],
                         body: "Replace\(input["replace_all"] as? Bool == true ? " every" : ""):\n" + str("old_string") + "\n\nWith:\n" + str("new_string"))
        case "Read" where !str("file_path").isEmpty:
            return build(str("file_path"), used: ["file_path", "offset", "limit"])
        case "WebFetch" where !str("url").isEmpty:
            return build(str("url"), used: ["url", "prompt"], body: str("prompt").isEmpty ? "" : "To find out:\n" + str("prompt"))
        case "WebSearch" where !str("query").isEmpty:
            return build(str("query"), used: ["query"])
        default:
            let p = pretty(input)
            return RequestText(line: tool + " " + visible(p, keepLines: false).replacingOccurrences(of: " ⏎ ", with: " "),
                               full: visible(p), lineIsAll: false)
        }
    }

    private static let commandRisks: [(String, String)] = [
        (#"\brm\s+(-[a-zA-Z]*[rRf]|--recursive|--force)|\bfind\b.*\s-delete\b|\bshred\b"#, "Deletes files"),
        (#"\bsudo\b|\bdoas\b|with administrator privileges"#, "Runs as administrator"),
        (#"\b(curl|wget)\b[\s\S]*\|\s*(sudo\s+)?\S*\b(ba|z|da|fi)?sh\b|\b(ba|z)?sh\s+(-c\s+)?["']?[<$]\(\s*(curl|wget)|base64\s+(-d|-D|--decode)[\s\S]*\|"#, "Runs code from the internet or hidden code"),
        (#"\bgit\b[\s\S]*\bpush\b[\s\S]*(\s-[a-zA-Z]*f\b|--force|--delete|--mirror|\s\+\S)"#, "Rewrites or deletes remote git history"),
        (#"\bgit\b[\s\S]*(\breset\b[\s\S]*--hard|\bclean\b[\s\S]*\s-[a-zA-Z]*f|\bcheckout\s+(--\s+)?\.|\brestore\b|\bstash\s+(drop|clear))"#, "Throws away local changes"),
        (#"\b(mkfs|fdisk)\b|\bdd\b[\s\S]*\bof=|\bdiskutil\b[\s\S]*(erase|partition)|>\s*/dev/r?disk"#, "Can erase a disk"),
        (#"\bchmod\b[\s\S]*(777|a\+w|\+s)|\bchown\s+-[a-zA-Z]*R|\bcsrutil\b|\bspctl\b|\bxattr\b[\s\S]*quarantine"#, "Changes file protection"),
        (#"\b(npm|pnpm|yarn|cargo|gem|twine)\b[\s\S]*\b(publish|push|upload)\b|\bgh\s+release\b"#, "Publishes something"),
        (#"(?i)\bdrop\s+(table|database|schema)\b|\btruncate\s+table\b|\bterraform\b[\s\S]*\b(apply|destroy)\b|\bkubectl\b[\s\S]*\bdelete\b"#, "Can destroy data or servers"),
        (#"\bosascript\b|\bcrontab\b|\blaunchctl\b|\bdefaults\s+(write|delete)\b"#, "Changes how your Mac behaves"),
    ]
    private static let privatePaths = #"(\.ssh/|\.aws/|\.gnupg/|\.netrc|\.npmrc|\.env\b|id_rsa|id_ed25519|/Keychains/|\bsecurity\s+(find|dump|export)|\.claude\.json|credentials)"#
    private static let controlPaths = #"(/\.claude/|^\.claude/|\.(zshrc|zprofile|zshenv|bashrc|bash_profile|profile|gitconfig)$|/LaunchAgents/|/LaunchDaemons/|\.git/hooks/|\.vscode/|\.mcp\.json$|^/etc/)"#

    /// The files a Codex patch adds, changes, deletes or moves.
    static func patchFiles(_ patch: String) -> [String] {
        patch.split(separator: "\n").compactMap { line in
            for p in ["*** Add File: ", "*** Update File: ", "*** Delete File: ", "*** Move to: "] where line.hasPrefix(p) {
                return line.dropFirst(p.count).trimmingCharacters(in: .whitespaces)
            }
            return nil
        }
    }

    /// Reasons to look twice. A help for your eyes, not a guarantee: a command with no warning can still do harm.
    static func risks(tool: String, input: [String: Any]) -> [String] {
        func hit(_ s: String, _ p: String) -> Bool { s.range(of: p, options: .regularExpression) != nil }
        var out: [String] = []
        let cmd = input["command"] as? String ?? ""
        if tool == "apply_patch" {      // a patch is file contents, not a command: judge it by the files it touches
            let files = patchFiles(cmd)
            if files.contains(where: { hit($0, privatePaths) }) { out.append("Touches passwords or keys") }
            if files.contains(where: { hit($0, controlPaths) || hit($0, #"(/\.codex/|^\.codex/)"#) }) { out.append("Changes settings that can run code later") }
            if visible(cmd) != cmd { out.append("Contains hidden characters") }
            return out
        }
        let path = input["file_path"] as? String ?? input["notebook_path"] as? String ?? ""
        if !cmd.isEmpty { for (p, why) in commandRisks where hit(cmd, p) { out.append(why) } }
        if hit(cmd, privatePaths) || hit(path, privatePaths) { out.append("Touches passwords or keys") }
        if ["Write", "Edit", "MultiEdit", "NotebookEdit"].contains(tool), hit(path, controlPaths) {
            out.append("Changes settings that can run code later")
        }
        if input["dangerouslyDisableSandbox"] as? Bool == true { out.append("Runs outside Claude's sandbox") }
        let all = cmd.isEmpty ? path : cmd
        if visible(all) != all { out.append("Contains hidden characters") }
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
              let ms = (c["fetchedAtMs"] as? NSNumber)?.doubleValue,
              let owner = c["accountUuid"] as? String, !owner.isEmpty,
              owner == (config["oauthAccount"] as? [String: Any])?["accountUuid"] as? String else { return nil }
        let at = ms / 1000
        func window(_ key: String) -> Window? {
            guard let w = u[key] as? [String: Any], let used = (w["utilization"] as? NSNumber)?.doubleValue else { return nil }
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
    var plan = "", limits: [Limit] = [], limitsAt = ""      // limitsAt: when they were reported, as the file writes times
    var tokensToday: Int { max(0, totalTokens - tokensBeforeDay) }

    private static let wanted = ["\"token_count\"", "\"task_started\"", "\"turn_context\""].map { Data($0.utf8) }

    /// `dayStart` is in the file's own time format (UTC, like 2026-12-28T05:37:29.196Z), so times compare as text.
    mutating func apply(_ line: Data, dayStart: String) {
        // Most lines are messages and tool output: those are skipped unread.
        guard Self.wanted.contains(where: { line.range(of: $0) != nil }),
              let o = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], let p = o["payload"] as? [String: Any] else { return }
        let time = o["timestamp"] as? String ?? "", today = time >= dayStart
        func int(_ v: Any?) -> Int? { (v as? NSNumber)?.intValue }
        switch (o["type"] as? String ?? "", p["type"] as? String ?? "") {
        case ("turn_context", _):
            if let m = p["model"] as? String { model = String(m.prefix(60)) }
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
                var found: [Limit] = []
                for key in ["primary", "secondary"] {
                    guard let w = r[key] as? [String: Any], let used = (w["used_percent"] as? NSNumber)?.doubleValue else { continue }
                    found.append(Limit(used: min(100, max(0, used)), minutes: int(w["window_minutes"]) ?? 0, reset: (w["resets_at"] as? NSNumber)?.doubleValue))
                }
                plan = String((r["plan_type"] as? String ?? "").prefix(24)); limits = found; limitsAt = time
            }
        default: break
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
