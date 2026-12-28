import Foundation

// sidekick-hook: what Claude Code runs on its hooks, and (with "statusline") as its status line.
// Codex runs it too, as "sidekick-hook codex": its hooks send the same kind of events.
// It notes what each session is doing in ~/.claude/sidekick. For a permission request it also asks the
// app, and passes on your answer. With no app, no answer or any error it prints nothing, and Claude's
// own prompt decides. It can never approve anything by itself.

umask(0o077)
signal(SIGPIPE, SIG_IGN)
/// What the tool sent, up to a size no real event comes near. More than that is left alone: the tool carries on as if
/// there were no helper.
func readInput() -> Data? {
    var data = Data(), buf = [UInt8](repeating: 0, count: 65536)
    while true {
        let n = read(0, &buf, buf.count)
        if n < 0, errno == EINTR { continue }
        if n <= 0 { return data }
        data.append(contentsOf: buf[0..<n])
        if data.count > 64 << 20 { return nil }
    }
}
guard let sent = readInput(), let input = try? JSONSerialization.jsonObject(with: sent) as? [String: Any]
else { exit(0) }
func str(_ k: String) -> String { input[k] as? String ?? "" }
let sid = SK.clean(str("session_id"))
guard !sid.isEmpty else { exit(0) }

let mode = CommandLine.arguments.dropFirst().first ?? ""
if mode == "statusline" { saveStatusLine(); exit(0) }
let codex = mode == "codex"

let event = str("hook_event_name")
let tool = SK.clean(str("tool_name"), extra: ".")
let toolInput = input["tool_input"] as? [String: Any] ?? [:]
let env = ProcessInfo.processInfo.environment
let now = Int(Date().timeIntervalSince1970)
let sessionFile = SK.dir("sessions") + "/" + sid
for d in ["sessions", "meta", "events"] { SK.privateDir(SK.dir(d)) }

switch event {
case "SessionStart":
    saveMeta()
    if str("source") != "compact" { record("idle") }   // compacting happens in the middle of work
case "UserPromptSubmit":
    saveMeta(); record("working"); clear()
case "PreToolUse":
    record(tool == "AskUserQuestion" ? "waiting" : "working", tool)
case "PostToolUse", "PostToolUseFailure":
    if event == "PostToolUse" { noteMilestone() }
    record("working", tool); clear(tool: true)
case "Notification":
    if ["permission_prompt", "elicitation_dialog"].contains(str("notification_type")) { record("waiting", tool) }
case "PermissionRequest":
    record("waiting", tool); ask()
case "Stop":
    // Agents still at work will wake Claude up again, so it isn't done. A shell left running
    // (a dev server, say) may never end, so that doesn't count.
    let busy = (input["background_tasks"] as? [[String: Any]] ?? [])
        .contains { ["subagent", "workflow", "teammate"].contains($0["type"] as? String ?? "") }
    saveMeta(); record(busy ? "working" : "done", busy ? "Agent" : ""); clear()
case "StopFailure":
    record("waiting", "error:" + SK.clean(str("error"))); clear()
case "Interrupt":
    record("idle"); clear()
case "SessionEnd":
    clear()
    for p in [sessionFile, SK.dir("meta") + "/" + sid, SK.dir("events") + "/" + sid,
              SK.dir("status") + "/" + sid + ".json", SK.dir("status") + "/" + sid + ".account"] { unlink(p) }
default: break
}
exit(0)

// MARK: - Session state

/// "state since workStart updated tool", the same layout Touchbar Claude uses.
func record(_ state: String, _ tool: String = "") {
    let old = (SK.text(sessionFile, max: 4096, follow: false) ?? "").split(separator: " ").map(String.init)
    let was = old.first ?? "", busy = was == "working" || was == "waiting"
    var since = now, work = now
    if old.count >= 4 {
        if state != "idle", busy { work = Int(old[2]) ?? now }
        if was == state { since = Int(old[1]) ?? now }
        if event == "UserPromptSubmit" { since = now; work = now }
    }
    SK.write("\(state) \(since) \(work) \(now) \(tool)\n", to: sessionFile)
}

func noteMilestone() {
    guard tool == "Bash", let cmd = toolInput["command"] as? String else { return }
    let tests = ["npm test", "npm run test", "pnpm test", "pnpm run test", "yarn test", "bun test", "pytest", "go test",
                 "cargo test", "swift test", "vitest", "jest", "xcodebuild test", "rspec", "phpunit", "mix test", "dotnet test"]
    let kind = cmd.contains("git push") ? "push" : cmd.contains("git commit") ? "commit" : tests.contains(where: cmd.contains) ? "tests" : ""
    guard !kind.isEmpty else { return }
    let fd = open(SK.dir("events") + "/" + sid, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW, 0o600)
    guard fd >= 0 else { return }
    _ = SK.sendAll(fd, Data("\(kind) \(now)\n".utf8))
    close(fd)
}

/// One fact per line: transcript, folder, app, process ids, project, branch, project commands,
/// how Claude was started, the Claude app's own id for the session, and which tool the session runs in.
func saveMeta() {
    let fm = FileManager.default
    let cwd = str("cwd")
    var pids: [String] = [], p = getppid()
    while p > 1, pids.count < 15 {
        pids.append(String(p))
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, p]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { break }
        p = info.kp_eproc.e_ppid
    }
    // Project and branch, read straight from .git: no git process, so no repository setting can run anything.
    var project = (cwd as NSString).lastPathComponent, branch = "", top = cwd
    var dir = cwd
    while dir.hasPrefix("/"), dir != "/" {
        let git = dir + "/.git"
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: git, isDirectory: &isDir) {
            var gitDir = git
            top = dir; project = (dir as NSString).lastPathComponent
            // A project's files are somebody else's: only the start of an ordinary file is read, never a pipe or a device.
            if !isDir.boolValue, let s = SK.text(git, max: 4096), s.hasPrefix("gitdir:") {
                gitDir = s.dropFirst(7).trimmingCharacters(in: .whitespacesAndNewlines)
                if !gitDir.hasPrefix("/") { gitDir = dir + "/" + gitDir }       // a path given from the project's folder
                if let r = gitDir.range(of: "/.git/worktrees/") { project = (String(gitDir[..<r.lowerBound]) as NSString).lastPathComponent }
            }
            if let h = SK.text(gitDir + "/HEAD", max: 4096), h.hasPrefix("ref: refs/heads/") {
                branch = h.dropFirst(16).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            break
        }
        dir = (dir as NSString).deletingLastPathComponent
    }
    var commands: [String] = []
    for root in Set([cwd, top]) where !root.isEmpty && !codex {
        for f in ((try? fm.contentsOfDirectory(atPath: root + "/.claude/commands")) ?? []).prefix(500) where f.hasSuffix(".md") { commands.append(String(f.dropLast(3))) }
        for f in ((try? fm.contentsOfDirectory(atPath: root + "/.claude/skills")) ?? []).prefix(500)
        where fm.fileExists(atPath: root + "/.claude/skills/\(f)/SKILL.md") { commands.append(f) }
    }
    // A name that isn't plain is left out whole. Tidying it up would turn it into the name of a different command.
    commands = Array(Set(commands.filter { !$0.isEmpty && $0.count <= 64 && $0 == SK.clean($0, extra: ".:") })).sorted()
    /// One line of the file, whatever the text holds: a folder's name may have a line break in it, and that must not start a new line here.
    func oneLine(_ s: String, max: Int) -> String {
        String(String.UnicodeScalarView(s.unicodeScalars.prefix(max).map {
            switch $0.properties.generalCategory { case .control, .lineSeparator, .paragraphSeparator: return " "; default: return $0 }
        }))
    }
    let lines = [str("transcript_path"), cwd, SK.clean(env["__CFBundleIdentifier"] ?? "", extra: "."), pids.joined(separator: " "),
                 project, branch, commands.prefix(300).joined(separator: " "),
                 // Claude Code's own variables say nothing about a Codex session, even one started from a terminal inside Claude Code.
                 codex ? "" : SK.clean(env["CLAUDE_CODE_ENTRYPOINT"] ?? ""), codex ? "" : SK.clean(env["CLAUDE_CODE_HOST_SESSION_ID"] ?? ""), codex ? "codex" : "claude"]
    SK.write(lines.enumerated().map { oneLine($1, max: $0 == 6 ? 20_000 : 1024) }.joined(separator: "\n") + "\n", to: SK.dir("meta") + "/" + sid)
}

/// Keeps only the usage numbers, not the rest of what Claude Code sends a status line.
func saveStatusLine() {
    SK.privateDir(SK.dir("status"))
    var keep: [String: Any] = [:]
    for k in ["rate_limits", "context_window"] { if let v = input[k] { keep[k] = v } }
    if let m = input["model"] as? [String: Any], let id = m["id"] as? String { keep["model"] = ["id": id] }
    guard let d = try? JSONSerialization.data(withJSONObject: keep) else { return }
    // Whose numbers these are, so another account's usage is never shown.
    var account = ""
    if let c = SK.file(SK.home + "/.claude.json", max: 64 << 20),
       let o = try? JSONSerialization.jsonObject(with: c) as? [String: Any], let a = o["oauthAccount"] as? [String: Any] {
        account = SK.clean(a["accountUuid"] as? String ?? "")
    }
    SK.write(account, to: SK.dir("status") + "/" + sid + ".account")
    SK.write(String(decoding: d, as: UTF8.self), to: SK.dir("status") + "/" + sid + ".json")
}

// MARK: - Talking to the app

/// Scripts (claude -p, the SDK) have nobody there to answer. Codex only sends a request when it is about to ask a person.
var interactive: Bool { codex || ["cli", "claude-vscode", "claude-desktop"].contains(env["CLAUDE_CODE_ENTRYPOINT"] ?? "") }

func message(_ o: [String: Any]) -> Data? {
    (try? JSONSerialization.data(withJSONObject: o)).map { $0 + Data([10]) }
}

/// Tells the app a request was settled elsewhere, so it stops showing it.
func clear(tool only: Bool = false) {
    guard let fd = SK.connectToApp() else { return }
    var m: [String: Any] = ["kind": "clear", "sid": sid]
    if only { m["digest"] = SK.digest(tool: str("tool_name"), input: toolInput) }
    if let d = message(m) { _ = SK.sendAll(fd, d) }
    close(fd)
}

func ask() {
    guard interactive,
          str("permission_mode") != "dontAsk", !Request.needsSession.contains(str("tool_name")),
          let fd = SK.connectToApp() else { return }
    let id = UUID().uuidString
    guard let d = message(["kind": "ask", "id": id, "sid": sid, "tool": str("tool_name"), "input": toolInput, "cwd": str("cwd"), "agent": codex ? "codex" : "claude",
                           "digest": SK.digest(tool: str("tool_name"), input: toolInput)]),
          d.count <= SK.maxMessage,   // too long to review: leave it to Claude's own prompt
          SK.sendAll(fd, d) else { return }
    var reply = Data(), buf = [UInt8](repeating: 0, count: 4096)
    let parent = getppid(), end = Date().addingTimeInterval(590)
    while Date() < end, getppid() == parent, reply.count < SK.maxMessage {
        var app = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        if poll(&app, 1, 500) < 0 && errno != EINTR { return }
        // Once Claude stops reading our output, the answer no longer matters. (macOS only reports that
        // when asked about writing, which is nearly always possible, so this can't be part of the wait above.)
        var out = pollfd(fd: 1, events: Int16(POLLOUT), revents: 0)
        if poll(&out, 1, 0) > 0, out.revents & Int16(POLLHUP | POLLERR | POLLNVAL) != 0 { return }
        guard app.revents != 0 else { continue }
        let got = read(fd, &buf, buf.count)
        if got <= 0 { return }
        reply.append(contentsOf: buf[0..<got])
        if reply.last == 10 { break }
    }
    guard let r = try? JSONSerialization.jsonObject(with: reply) as? [String: Any], r["id"] as? String == id else { return }
    var decision: [String: Any]
    switch r["decision"] as? String {
    case "allow": decision = ["behavior": "allow"]
    case "deny":
        let why = r["reason"] as? String ?? ""
        decision = ["behavior": "deny", "message": why.isEmpty
            ? "The user said no to this. Don't try another way around it: stop and ask what they'd like instead."
            // Plain facts: Claude rightly distrusts tool output that gives it orders.
            : "The user denied this in Sidekick and typed this note:\n\(why)"]
    default: return
    }
    if let out = message(["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": decision]]) { _ = SK.sendAll(1, out) }
}
