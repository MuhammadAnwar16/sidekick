import Cocoa
import Darwin

/// Is Claude or Codex running? The Claude desktop app, Claude Code in a terminal (or an editor), Codex in a terminal,
/// or Codex in its own app or an editor, which shows only by its sessions.
/// Sidekick shows itself only while one is, and tucks itself away when they've all quit.
enum ClaudePresence {
    /// Hidden testing switch (`defaults write local.sidekick.app ignoreDesktopApp -bool YES`):
    /// count only Claude Code in a terminal, as if the Claude app weren't open.
    static var ignoreDesktop: Bool { UserDefaults.standard.bool(forKey: "ignoreDesktopApp") }

    static func isRunning() -> Bool {
        if !ignoreDesktop,
           !NSRunningApplication.runningApplications(withBundleIdentifier: CommandCatalog.desktopBundleId).isEmpty { return true }
        return cliRunning() || codexRunning() || codexSessionActive()
    }

    /// Codex's app and its editor extension work through "codex app-server", which stays on in the background after
    /// you quit them, so that process says nothing. A Codex session that did something in the last half hour does.
    static func codexSessionActive() -> Bool {
        let dir = SK.dir("sessions"), fm = FileManager.default, now = Date()
        for name in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where !name.hasPrefix(".") {
            guard let changed = (try? fm.attributesOfItem(atPath: dir + "/" + name))?[.modificationDate] as? Date,
                  now.timeIntervalSince(changed) < 1800, SessionMeta.agent(name) == "codex" else { continue }
            return true
        }
        return false
    }

    private static var lastCodex: pid_t?

    /// Codex in a terminal. Its background helper ("codex app-server"), which stays on after you quit, doesn't count.
    static func codexRunning() -> Bool {
        func isCodex(_ pid: pid_t) -> Bool {
            var buf = [CChar](repeating: 0, count: 1024)
            guard isMine(pid), proc_name(pid, &buf, UInt32(buf.count)) > 0, String(cString: buf) == "codex" else { return false }
            return !arguments(pid).dropFirst().contains { $0 == "app-server" || $0 == "exec-server" }
        }
        if let pid = lastCodex, isCodex(pid) { return true }
        lastCodex = nil
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0, size > 0 else { return false }
        let stride = MemoryLayout<kinfo_proc>.stride
        var procs = [kinfo_proc](repeating: kinfo_proc(), count: size / stride + 32)
        size = procs.count * stride
        guard sysctl(&mib, 4, &procs, &size, nil, 0) == 0 else { return false }
        for p in procs.prefix(size / stride) {
            let name = withUnsafeBytes(of: p.kp_proc.p_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            if name == "codex", p.kp_proc.p_pid > 1, isCodex(p.kp_proc.p_pid) { lastCodex = p.kp_proc.p_pid; return true }
        }
        return false
    }

    /// A Claude Code process: the native install (~/.local/share/claude/versions/<version>), any
    /// executable named "claude" (Homebrew, the Claude app's own copy), or Node running the npm package.
    static func cliRunning() -> Bool {
        if let pid = lastFound, isClaudeProcess(pid) { return true }   // still the same one: no need to look again
        lastFound = nil
        // One call lists every process with its short name; only likely names get a closer look.
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0, size > 0 else { return false }
        let stride = MemoryLayout<kinfo_proc>.stride
        var procs = [kinfo_proc](repeating: kinfo_proc(), count: size / stride + 32)
        size = procs.count * stride
        guard sysctl(&mib, 4, &procs, &size, nil, 0) == 0 else { return false }
        let me = getpid()
        for p in procs.prefix(size / stride) {
            let pid = p.kp_proc.p_pid
            guard pid > 1, pid != me else { continue }
            let name = withUnsafeBytes(of: p.kp_proc.p_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            // "claude", "node", or a version number (the native install's binary is named after its version)
            guard name == "claude" || name == "node" || (name.first?.isNumber == true && name.allSatisfy { $0.isNumber || $0 == "." })
            else { continue }
            if isClaudeProcess(pid) { lastFound = pid; return true }
        }
        return false
    }

    private static var lastFound: pid_t?

    /// The Claude Code program to run for "/usage": the one you're running, else where it's normally installed.
    /// Either way it must pass `trusted`: Sidekick starts this program itself, so it has to be yours.
    static func executable() -> String? {
        if cliRunning(), let pid = lastFound {
            var buf = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
            if proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 {
                let path = String(cString: buf)
                if isClaude(path), trusted(path) { return path }
            }
        }
        return [SK.home + "/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"].first { trusted($0) }
    }

    /// Whether nobody but you or the system could have put this program there or changed it: where the path leads is
    /// an ordinary file that can be run, owned by you or by root, that no one else can write to. The folders it and
    /// its link sit in aren't open to everyone, and it isn't in a place for temporary or shared files.
    static func trusted(_ path: String) -> Bool {
        guard let r = realpath(path, nil) else { return false }
        defer { free(r) }
        let real = String(cString: r), me = getuid()
        var st = stat()
        guard stat(real, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_mode & 0o111 != 0, st.st_mode & 0o022 == 0,
              st.st_uid == me || st.st_uid == 0 else { return false }
        for folder in Set([real, path].map { ($0 as NSString).deletingLastPathComponent }) {
            var dir = stat()
            guard stat(folder, &dir) == 0, dir.st_mode & 0o002 == 0, dir.st_uid == me || dir.st_uid == 0 else { return false }
        }
        return !["/tmp/", "/private/tmp/", "/var/tmp/", "/private/var/tmp/", "/private/var/folders/", "/Users/Shared/", "/Volumes/"]
            .contains { real.hasPrefix($0) || path.hasPrefix($0) }
    }

    /// Whether a process is one of yours. Another person's on the same Mac is none of Sidekick's business.
    static func isMine(_ pid: pid_t) -> Bool {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        return pid > 1 && proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size && info.pbi_uid == getuid()
    }

    private static func isClaudeProcess(_ pid: pid_t) -> Bool {
        var buf = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))   // PROC_PIDPATHINFO_MAXSIZE
        guard isMine(pid), proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 else { return false }
        let path = String(cString: buf)
        if ignoreDesktop, path.contains("/Claude.app/") || path.contains("/Application Support/Claude/") { return false }
        if isClaude(path) { return true }
        return path.hasSuffix("/node") && arguments(pid).contains { $0.contains("claude-code") || $0.hasSuffix("/claude") }
    }

    /// Whether a process with this short name is running (e.g. "TouchBarServer").
    static func processRunning(named target: String) -> Bool {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0, size > 0 else { return false }
        let stride = MemoryLayout<kinfo_proc>.stride
        var procs = [kinfo_proc](repeating: kinfo_proc(), count: size / stride + 32)
        size = procs.count * stride
        guard sysctl(&mib, 4, &procs, &size, nil, 0) == 0 else { return false }
        return procs.prefix(size / stride).contains { p in
            withUnsafeBytes(of: p.kp_proc.p_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) } == target
        }
    }

    static func isClaude(_ path: String) -> Bool {
        path.contains("/claude/versions/") || (path as NSString).lastPathComponent == "claude"
    }

    /// A process's command-line arguments (KERN_PROCARGS2: argc, exec path, padding, then argv).
    private static func arguments(_ pid: pid_t) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0, size > 4 else { return [] }
        let argc = Int(buf.withUnsafeBytes { $0.load(as: Int32.self) })
        var i = 4
        while i < size, buf[i] != 0 { i += 1 }   // the executable path
        while i < size, buf[i] == 0 { i += 1 }   // padding
        var out: [String] = []
        while out.count < argc, i < size {
            let start = i
            while i < size, buf[i] != 0 { i += 1 }
            out.append(String(decoding: buf[start..<i], as: UTF8.self))
            i += 1
        }
        return out
    }
}
