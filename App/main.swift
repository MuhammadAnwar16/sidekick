import Cocoa
import QuartzCore

// MARK: - Private Touch Bar API (the same calls Pock / MTMR use to own the Touch Bar globally)

enum PrivateTouchBar {
    private static let dfr = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_NOW)

    static func setControlStripPresence(_ id: NSTouchBarItem.Identifier, _ on: Bool) {
        guard let sym = dlsym(dfr, "DFRElementSetControlStripPresenceForIdentifier") else { return }
        typealias F = @convention(c) (CFString, Bool) -> Void
        unsafeBitCast(sym, to: F.self)(id.rawValue as CFString, on)
    }

    static func showCloseBox(_ on: Bool) {
        guard let sym = dlsym(dfr, "DFRSystemModalShowsCloseBoxWhenFrontMost") else { return }
        typealias F = @convention(c) (Bool) -> Void
        unsafeBitCast(sym, to: F.self)(on)
    }

    static func addSystemTrayItem(_ item: NSTouchBarItem) {
        let sel = NSSelectorFromString("addSystemTrayItem:")
        guard let m = class_getClassMethod(NSTouchBarItem.self, sel) else { return }
        typealias F = @convention(c) (AnyClass, Selector, NSTouchBarItem) -> Void
        unsafeBitCast(method_getImplementation(m), to: F.self)(NSTouchBarItem.self, sel, item)
    }

    static func present(_ bar: NSTouchBar, trayId: NSTouchBarItem.Identifier) {
        let sel = NSSelectorFromString("presentSystemModalTouchBar:systemTrayItemIdentifier:")
        guard let m = class_getClassMethod(NSTouchBar.self, sel) else { return }
        typealias F = @convention(c) (AnyClass, Selector, NSTouchBar, NSString) -> Void
        unsafeBitCast(method_getImplementation(m), to: F.self)(NSTouchBar.self, sel, bar, trayId.rawValue as NSString)
    }

    static func minimize(_ bar: NSTouchBar) {
        let sel = NSSelectorFromString("minimizeSystemModalTouchBar:")
        guard let m = class_getClassMethod(NSTouchBar.self, sel) else { return }
        typealias F = @convention(c) (AnyClass, Selector, NSTouchBar) -> Void
        unsafeBitCast(method_getImplementation(m), to: F.self)(NSTouchBar.self, sel, bar)
    }
}

// MARK: - Status model (reads the files the Claude Code hook writes)

final class StatusModel {
    struct Session { var id: String; var state: String; var since: Double; var workStart: Double; var updated: Double; var tool: String }

    static let dir = URL(fileURLWithPath: SK.dir("sessions"))
    static let doneHold: Double = 60         // wave the flag this long, then go back to idle
    static let staleWorking: Double = 20 * 60

    private(set) var mood: Mood = .idle
    private(set) var animStart = CACurrentMediaTime()
    private(set) var sessions: [Session] = []
    /// Finished sessions you have already looked at: grey on the Sessions page until they change again.
    var seenDone: [String: Double] = [:]
    var seenAt: [String: Double] = [:]
    /// Requests waiting for an answer here, oldest first.
    var approvals: [Approval] = [] { didSet { lastPoll = 0 } }
    var answeredAt: [String: Double] = [:]   // see ApprovalCenter
    private var lastPoll = 0.0
    private var preview: (mood: Mood, until: Double)?
    /// What a menu preview shows on top of the mood (activity, celebration, night...).
    struct PreviewExtras { var activity: Activity? = nil; var celebration: Celebration = .normal
        var night = false; var heavy = false; var workSecs: Double = 30 }
    private var previewExtras = PreviewExtras()
    var onMoodChange: ((Mood) -> Void)?
    enum SessionEvent { case needsYou, finished }
    var onSessionEvent: ((SessionEvent) -> Void)?
    private var lastStates: [String: String] = [:], known = false
    var previewing: Bool { preview != nil }
    var onEscaped: ((String) -> Void)?

    private func escapedAt(_ sid: String) -> Double? {
        guard let path = SessionMeta.lines(sid).first, !path.isEmpty else { return nil }
        return reader.details(transcript: path)?.interrupted?.timeIntervalSince1970
    }

    func tick() {
        let now = CACurrentMediaTime()
        guard now - lastPoll >= 0.4 else { return }
        lastPoll = now
        sessions = Self.readSessions().map { s in
            // Parallel tool calls keep reporting work; the session still needs you while a request is open.
            var s = s
            let request = approvals.first { $0.sid == s.id }
            // Older versions of Claude Code don't report Esc, but the transcript has it.
            if s.state == "working" || s.state == "waiting", let esc = escapedAt(s.id),
               esc >= request?.at.timeIntervalSince1970 ?? s.updated {
                s.state = "idle"
                if request != nil { DispatchQueue.main.async { self.onEscaped?(s.id) } }
                return s
            }
            guard let a = request else {
                if s.state == "waiting", !s.tool.hasPrefix("error:"), s.updated <= answeredAt[s.id] ?? 0 { s.state = "working" }
                return s
            }
            s.state = "waiting"; s.since = a.at.timeIntervalSince1970; s.tool = a.tool
            return s
        }
        updateView(now)
        // A session that starts needing you, or finishes, is news whichever window you are in.
        for s in sessions where known && lastStates[s.id] != s.state {
            if s.state == "waiting" { onSessionEvent?(.needsYou) }
            if s.state == "done" { onSessionEvent?(.finished) }
        }
        lastStates = Dictionary(sessions.map { ($0.id, $0.state) }, uniquingKeysWith: { a, _ in a }); known = true
        var m = computeMood()
        if let p = preview {
            if now < p.until { m = p.mood } else { preview = nil }
        }
        setMood(m)
    }

    /// Reads the sessions' files now, however recently they were read.
    func tickNow() { lastPoll = 0; tick() }

    func startPreview(_ m: Mood, extras: PreviewExtras = PreviewExtras()) {
        previewExtras = extras
        preview = (m, CACurrentMediaTime() + (m == .done ? 20 : (extras.workSecs > 600 ? 26 : 12)))
        mood = m == .idle ? .working : .idle   // force a change so the animation restarts
        lastPoll = 0
        tick()
    }

    private func setMood(_ m: Mood) {
        guard m != mood else { return }
        mood = m
        animStart = CACurrentMediaTime()
        onMoodChange?(m)
    }

    private static func readSessions() -> [Session] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(atPath: dir.path) else { return [] }
        let now = Date().timeIntervalSince1970
        var out: [Session] = []
        for f in files where !f.hasPrefix(".") && !f.hasSuffix(".tmp") {
            let url = dir.appendingPathComponent(f)
            // A file's name is the session's id, and goes into other paths: only a plain one counts.
            guard f == SK.clean(f), let s = SK.text(url.path, max: 4096, follow: false) else { continue }
            let parts = s.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ", maxSplits: 4).map(String.init)
            // Times are seconds since 1970. Anything else ("inf", 1e300, a negative) would break the sums done with them.
            guard parts.count >= 4, let since = SK.sane(Double(parts[1])), let ws = SK.sane(Double(parts[2])), let up = SK.sane(Double(parts[3])) else { continue }
            if now - up > 12 * 3600 { try? fm.removeItem(at: url); continue }   // abandoned session
            let session = Session(id: f, state: parts[0], since: since, workStart: ws, updated: up, tool: SK.label(parts.count > 4 ? parts[4] : "", max: 80))
            if SessionMeta.isAlive(f), !SessionMeta.isSpare(session) { out.append(session) }
        }
        return out
    }

    // MARK: Which sessions the bar is about

    private var frontPid: pid_t = 0
    private var hosts: [String: (at: Double, pid: pid_t)] = [:]
    /// The sessions in the app you are in. The bar follows them, so going from an editor running Claude to a
    /// terminal running Codex changes the bar with you. In an app that runs no session, it is about all of them.
    private(set) var inView: [Session] = []

    private func updateView(_ now: Double) {
        // Sidekick's own window coming forward (to answer a request) isn't you going somewhere else.
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != getpid() { frontPid = front.processIdentifier }
        hosts = hosts.filter { id, _ in sessions.contains { $0.id == id } }
        let mine = sessions.filter { s in
            if let h = hosts[s.id], now - h.at < 3 { return h.pid == frontPid }
            let pid = Self.hostApp(meta(s.id))?.processIdentifier ?? -1
            hosts[s.id] = (now, pid)
            return pid == frontPid
        }
        inView = mine.isEmpty ? sessions : mine
    }

    var working: [Session] {
        let now = Date().timeIntervalSince1970
        return inView.filter { $0.state == "working" && now - $0.updated < Self.staleWorking }
    }
    /// A session that needs you is shown wherever you are.
    var waiting: [Session] { sessions.filter { $0.state == "waiting" } }
    var done: [Session] {
        let now = Date().timeIntervalSince1970
        return inView.filter { $0.state == "done" && now - $0.since < Self.doneHold }
    }

    /// "Claude" or "Codex": the tool a session runs in, for the bar's wording.
    func who(_ sid: String) -> String { SessionMeta.agent(sid) == "codex" ? "Codex" : "Claude" }

    private func computeMood() -> Mood {
        if !waiting.isEmpty { return .waiting }
        if !working.isEmpty { return .working }
        if !done.isEmpty { return .done }
        return .idle
    }

    // MARK: Details (shown when you tap the mascot)

    private let reader = TranscriptReader()
    private var detailCache: (at: Double, sid: String?, details: SessionDetails?, limits: Limits?)?

    /// The session the bar is currently about: the one driving the mood, else the most recent.
    var focusSession: Session? {
        let group: [Session]
        switch mood {
        case .waiting: group = waiting
        case .working: group = working
        case .done: group = done
        case .idle: group = inView
        }
        return (group.isEmpty ? inView : group).max { $0.updated < $1.updated }
    }

    func detailInfo(for sessionId: String? = nil) -> (SessionDetails?, Limits?) {
        let now = CACurrentMediaTime()
        let sid = sessionId ?? focusSession?.id
        if let c = detailCache, now - c.at < 1, c.sid == sid { return (c.details, c.limits) }
        var d: SessionDetails?
        if let sid {
            let lines = meta(sid)
            if lines.count > 1 {
                if lines.count > 9, lines[9] == "codex" {      // Codex keeps these in its own session file
                    CodexStats.shared.refresh(ifOlderThan: 5)
                    let all = CodexStats.shared.snapshot, r = all.sessions[lines[0]]
                    var info = SessionDetails(), lim = Limits()
                    info.model = r?.model ?? ""; info.contextTokens = r?.contextTokens ?? 0
                    info.project = SK.label(lines[4], max: 60); info.branch = SK.label(lines[5], max: 60)
                    if let size = r?.contextLimit, size > 0 { lim.contextLimit = size }
                    for x in all.limits {
                        if x.minutes == 300 { lim.fiveHour = x.used; lim.fiveReset = x.reset }
                        if x.minutes == 10080 { lim.week = x.used; lim.weekReset = x.reset }
                    }
                    detailCache = (now, sid, info, lim)
                    return (info, lim)
                }
                var info = reader.details(transcript: lines[0]) ?? SessionDetails()
                // Lines 5-6 come from the hook; a session last seen by an older hook only has its folder.
                info.project = SK.label(lines.count > 5 ? lines[4] : (lines[1] as NSString).lastPathComponent, max: 60)
                info.branch = SK.label(lines.count > 5 ? lines[5] : "", max: 60)
                d = info
            }
        }
        var l: Limits?
        if let sid, let d { l = Limits.read(sessionId: sid, details: d) }
        detailCache = (now, sid, d, l)
        return (d, l)
    }

    // MARK: Jump to the session (tap)

    /// Brings the app running the focus session to the front (Terminal, iTerm, VS Code, Claude...).
    func activateFocusApp() {
        if let sid = focusSession?.id { activate(sessionId: sid); return }
        focusApp()?.activate(options: [.activateIgnoringOtherApps, .activateAllWindows])
    }

    /// Jumps to one session: its chat in the Claude app, its own Terminal tab, else the app hosting it.
    func activate(sessionId sid: String) {
        if let s = sessions.first(where: { $0.id == sid }), s.state == "done" {
            seenDone[sid] = s.since
            seenAt[sid] = Date().timeIntervalSince1970
        }
        if let chat = DesktopApp.chat(forCli: sid) { DesktopApp.open(chat); return }
        let target = Self.hostApp(meta(sid))
        let terminal = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Terminal").first
        if let terminal, target == nil || target == terminal,
           TerminalTabs.select(tty: TerminalTabs.tty(pids: SessionMeta.pids(sid)), title: SessionTitles.title(sessionId: sid)) { return }
        (target ?? focusApp())?.activate(options: [.activateIgnoringOtherApps, .activateAllWindows])
    }

    func name(sessionId sid: String) -> String { SessionTitles.title(sessionId: sid) ?? SessionMeta.names(sid).short }

    /// Context used by one session, in percent of its window.
    func contextPct(sessionId sid: String) -> Double? {
        let lines = meta(sid)
        guard let path = lines.first, !path.isEmpty, let d = reader.details(transcript: path), d.contextTokens > 0 else { return nil }
        let limit = Limits.read(sessionId: sid, details: d)?.contextLimit
            ?? DesktopApp.defaultContextLimit(model: d.model, tokens: d.contextTokens)
        return 100 * Double(d.contextTokens) / Double(limit)
    }

    /// The hook's notes on a session: transcript, cwd, app, ancestor pids, project, branch, project commands.
    func meta(_ sid: String) -> [String] { SessionMeta.lines(sid) }

    /// The GUI app hosting a session: walk up from its first ancestor still alive, else its bundle id.
    private static func hostApp(_ lines: [String]) -> NSRunningApplication? {
        if let live = SessionMeta.pids(in: lines).first(where: { kill($0, 0) == 0 }), let app = guiApp(above: live) { return app }
        if lines.count > 2, !lines[2].isEmpty {
            return NSRunningApplication.runningApplications(withBundleIdentifier: lines[2]).first
        }
        return nil
    }

    func focusApp() -> NSRunningApplication? {
        if let sid = focusSession?.id, let app = Self.hostApp(meta(sid)) { return app }
        // No session info: fall back to the Claude desktop app if it's open.
        return NSRunningApplication.runningApplications(withBundleIdentifier: CommandCatalog.desktopBundleId).first
    }

    /// Where a slash command should go: the app you're in, if it runs a Claude session (its most
    /// recent one), else the app of the session the bar is about.
    func commandTarget() -> (app: NSRunningApplication?, meta: [String]) {
        if let front = NSWorkspace.shared.frontmostApplication {
            for s in sessions.sorted(by: { $0.updated > $1.updated }) {
                let lines = meta(s.id)
                if Self.hostApp(lines)?.processIdentifier == front.processIdentifier { return (front, lines) }
            }
        }
        return (focusApp(), focusSession.map { meta($0.id) } ?? [])
    }

    /// Whether a session in this app is waiting for an answer to a permission request or a question.
    func asksInApp(_ pid: pid_t) -> Bool {
        sessions.contains { s in
            ((s.state == "waiting" && !s.tool.hasPrefix("error:")) || approvals.contains { $0.sid == s.id }) && Self.hostApp(meta(s.id))?.processIdentifier == pid
        }
    }

    private var usageCache: (at: Double, usage: AccountUsage?)?
    /// Plan usage from the newest status line snapshot of any session (account-wide).
    func accountUsage() -> AccountUsage? {
        let now = CACurrentMediaTime()
        if let c = usageCache, now - c.at < 2 { return c.usage }
        let u = AccountUsage.latest()
        usageCache = (now, u)
        return u
    }

    private static func guiApp(above pid: pid_t) -> NSRunningApplication? {
        var p = pid
        for _ in 0..<20 where p > 1 {
            if let app = NSRunningApplication(processIdentifier: p), app.activationPolicy == .regular { return app }
            p = parentPid(p)
        }
        return nil
    }

    private static func parentPid(_ pid: pid_t) -> pid_t {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return 0 }
        return info.kp_eproc.e_ppid
    }

    // MARK: Text for the bar

    /// The mascot follows the tool of the session being shown, unless the menu says otherwise.
    func scene() -> Scene {
        var s = baseScene()
        let inCodex = preview == nil && focusSession.map { SessionMeta.agent($0.id) == "codex" } ?? false
        if CodexPet.shows(codexSession: inCodex) { s.character = .codex; s.petAge = preview == nil ? CodexPet.age : .infinity }
        return s
    }

    private func baseScene() -> Scene {
        let t = CACurrentMediaTime() - animStart
        let now = Date().timeIntervalSince1970
        let isPreview = preview != nil
        let x = previewExtras
        var heavy = isPreview ? x.heavy : false
        if !isPreview, let pct = focusContextPct() { heavy = pct >= 80 }
        switch mood {
        case .idle:
            let night = isPreview ? x.night : Self.isNight()
            var sc = Scene(mood: .idle, t: t, title: night ? "Sleeping" : "Ready",
                           subtitle: night ? "Waiting for your prompt · zzz" : "Waiting for your prompt")
            sc.night = night; sc.heavy = heavy
            return sc
        case .waiting:
            let n = waiting.count
            let asking = waiting.first.map { who($0.id) } ?? "Claude"
            var sub = n > 1 ? "\(n) sessions are waiting for you" : "\(asking) is asking for permission"
            if !isPreview, let a = approvals.first {
                sub = a.text.line
            } else if n == 1, let s = waiting.first, !isPreview {
                if s.tool == "AskUserQuestion" { sub = "\(asking) has a question for you" }
                if s.tool == "ExitPlanMode" { sub = "The plan is ready to review" }
                if s.tool.hasPrefix("error:") { sub = "Stopped by an error: " + s.tool.dropFirst(6).replacingOccurrences(of: "_", with: " ") }
            }
            var sc = Scene(mood: .waiting, t: t, title: "Needs you", subtitle: sub)
            sc.heavy = heavy
            sc.trouble = !isPreview && approvals.isEmpty && n == 1 && (waiting.first?.tool.hasPrefix("error:") ?? false)
            return sc
        case .working:
            let dots = String(repeating: ".", count: SK.whole(t * 2.5) % 4)
            let w = working.sorted { $0.updated > $1.updated }
            var sub: String
            var activity = Activity.build, workSecs = 0.0
            if let s = w.first, !isPreview {
                activity = Activity.from(tool: s.tool)
                workSecs = now - s.workStart
                sub = "\(Self.label(for: s.tool)) · \(Self.duration(workSecs))"
                if w.count > 1 { sub += " · \(w.count) sessions" }
            } else {
                activity = x.activity ?? .build
                workSecs = x.workSecs + t
                sub = "\(Self.label(for: Self.sampleTool(activity))) · \(Self.duration(t))"
            }
            if heavy { sub = "Context nearly full · " + sub }
            // A new spinner verb every few seconds, starting somewhere different each prompt.
            let seed = SK.whole(working.first?.workStart ?? 0) % SpinnerVerbs.all.count
            let verb = SpinnerVerbs.all[(seed + SK.whole(t / 3.2, max: 1e9) * 11) % SpinnerVerbs.all.count]  // 11 is coprime with the count, so every verb comes up
            var sc = Scene(mood: .working, t: t, title: verb + dots, subtitle: sub)
            sc.activity = activity; sc.workSecs = workSecs; sc.heavy = heavy
            return sc
        case .done:
            var sub = "All finished"
            var cel = isPreview ? x.celebration : .normal
            if let s = done.max(by: { $0.since < $1.since }), !isPreview, s.workStart > 0, s.since > s.workStart {
                sub = "Finished in \(Self.duration(s.since - s.workStart))"
                cel = celebration(sessionId: s.id, since: s.workStart)
            }
            switch cel {
            case .push: sub = "Pushed · " + sub
            case .commit: sub = "Committed · " + sub
            case .tests: sub = "Tests passed · " + sub
            case .normal: break
            }
            var sc = Scene(mood: .done, t: t, title: "Done!", subtitle: sub)
            sc.celebration = cel
            return sc
        }
    }

    static func sampleTool(_ a: Activity) -> String {
        switch a {
        case .build: return "mcp__x"; case .read: return "Read"; case .write: return "Edit"
        case .command: return "Bash"; case .web: return "WebFetch"; case .search: return "Grep"
        case .agent: return "Agent"; case .think: return ""
        }
    }

    /// 11 pm to 6 am (switch off with `defaults write local.sidekick.app nightMode -bool NO`).
    static func isNight() -> Bool {
        guard UserDefaults.standard.object(forKey: "nightMode") as? Bool ?? true else { return false }
        let h = Calendar.current.component(.hour, from: Date())
        return h >= 23 || h < 6
    }

    /// The Codex session file of the session the bar is about ("" if Codex gave none); nil when that session isn't Codex's.
    func focusCodexRollout() -> String? {
        guard preview == nil, let s = focusSession, SessionMeta.agent(s.id) == "codex" else { return nil }
        return SessionMeta.lines(s.id).first ?? ""
    }

    /// Context of the session the bar is about, in percent.
    func focusContextPct() -> Double? {
        if let path = focusCodexRollout() {
            CodexStats.shared.refresh(ifOlderThan: 10)
            guard let r = CodexStats.shared.snapshot.sessions[path], r.contextTokens > 0, r.contextLimit > 0 else { return nil }
            return 100 * Double(r.contextTokens) / Double(r.contextLimit)
        }
        let (d, l) = detailInfo()
        guard let d, d.contextTokens > 0, let lim = l?.contextLimit, lim > 0 else { return nil }
        return 100 * Double(d.contextTokens) / Double(lim)
    }

    /// A few characters for small spaces (the island's right side): time at work, "!" or "✓".
    func shortStatus() -> (String, NSColor) {
        switch mood {
        case .idle: return ("", .clear)
        case .waiting: return ("!", NSColor(srgbRed: 1, green: 0.62, blue: 0.2, alpha: 1))
        case .done: return ("✓", NSColor(srgbRed: 0.45, green: 0.85, blue: 0.5, alpha: 1))
        case .working:
            let secs: Double
            if preview == nil, let s = working.max(by: { $0.updated < $1.updated }) {
                secs = Date().timeIntervalSince1970 - s.workStart
            } else {
                secs = CACurrentMediaTime() - animStart
            }
            let s = SK.whole(secs)
            return (s < 60 ? "\(s)s" : s < 3600 ? "\(s / 60)m" : "\(s / 3600)h", NSColor(white: 1, alpha: 0.8))
        }
    }

    private var celebrationCache: [String: (at: Double, kind: Celebration)] = [:]
    /// What a finished turn achieved, from the events the hook logged (git push, commit, passing tests).
    func celebration(sessionId sid: String, since: Double) -> Celebration {
        let now = CACurrentMediaTime()
        if let c = celebrationCache[sid], now - c.at < 2 { return c.kind }
        let url = Self.dir.deletingLastPathComponent().appendingPathComponent("events/\(sid)")
        var best = Celebration.normal
        let rank: [Celebration: Int] = [.normal: 0, .tests: 1, .commit: 2, .push: 3]
        for line in (SK.text(url.path, max: 1 << 20, follow: false) ?? "").split(separator: "\n") {
            let parts = line.split(separator: " ")
            guard parts.count >= 2, let ts = Double(parts[1]), ts >= since - 1 else { continue }
            let k: Celebration = parts[0] == "push" ? .push : parts[0] == "commit" ? .commit : parts[0] == "tests" ? .tests : .normal
            if rank[k]! > rank[best]! { best = k }
        }
        celebrationCache[sid] = (now, best)
        return best
    }

    static func label(for tool: String) -> String {
        switch tool {
        case "": return "Thinking"
        case "Bash", "BashOutput", "KillShell", "exec_command": return "Running a command"
        case "Edit", "MultiEdit", "Write", "NotebookEdit", "apply_patch": return "Editing files"
        case "Read": return "Reading files"
        case "Grep", "Glob", "LS": return "Searching the code"
        case "WebFetch", "WebSearch": return "Browsing the web"
        case "Task", "Agent", "spawn_agent": return "Running a subagent"
        case "TodoWrite", "update_plan": return "Planning"
        default: return tool.hasPrefix("mcp__") ? "Using a tool" : tool
        }
    }

    static func duration(_ s: Double) -> String {
        let s = SK.whole(s)
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m \(s % 60)s" }
        return "\(s / 3600)h \(s % 3600 / 60)m"
    }
}

// MARK: - Spinner verbs (the playful words Claude Code shows while it works)

enum SpinnerVerbs {
    // Only words of similar width (about 65-86 pt at the title font), so the subtitle column
    // stays tight: no gap left by one very long word, no tiny ones that look lost.
    static let all = [
        "Forging", "Herding", "Stewing", "Brewing", "Ideating", "Crafting", "Honking",
        "Hustling", "Whirring", "Thinking", "Clauding", "Doodling", "Noodling", "Hatching",
        "Finagling", "Churning", "Shucking", "Puttering", "Tinkering", "Moseying", "Conjuring",
        "Mustering", "Wrangling", "Pondering", "Crunching", "Cogitating", "Marinating", "Simmering",
    ]
}

// MARK: - Views

final class MascotView: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }   // clickable in the island
    let model: StatusModel
    let compact: Bool
    var onTap: (() -> Void)?
    /// Tap with its position; return true when handled (then onTap is skipped).
    var onTapAt: ((CGPoint) -> Bool)?
    var onLongPress: (() -> Void)?
    private var swallowTap = false
    /// Full bar only: show model / context / usage instead of the status text.
    var detailsUntil: Double = 0
    var showingDetails: Bool { !compact && CACurrentMediaTime() < detailsUntil }
    func toggleDetails() { detailsUntil = showingDetails ? 0 : CACurrentMediaTime() + 15 }

    init(model: StatusModel, compact: Bool) {
        self.model = model
        self.compact = compact
        super.init(frame: NSRect(x: 0, y: 0, width: compact ? 46 : MascotView.fullWidth, height: 30))
        wantsLayer = true
        let tap = NSClickGestureRecognizer(target: self, action: #selector(tapped(_:)))
        tap.allowedTouchTypes = .direct
        addGestureRecognizer(tap)
        let hold = NSPressGestureRecognizer(target: self, action: #selector(held(_:)))
        hold.allowedTouchTypes = .direct
        hold.minimumPressDuration = 0.45
        addGestureRecognizer(hold)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Room for the page + the page switcher (100 + 8). The 15"/16" Touch Bar has 660 pt for apps; the 13" one
    /// (2008 px, not 2170) about 81 pt less, and the switcher buttons would be dropped if the page didn't shrink.
    /// Override with `defaults write local.sidekick.app pageWidth -float <pt>`.
    static let fullWidth: CGFloat = {
        #if SK_TESTING
        // The tests name the width, so they see the same pages on any Mac, with a Touch Bar or without.
        if let w = ProcessInfo.processInfo.environment["SK_PAGE_WIDTH"].flatMap(Double.init), w >= 300, w <= 1200 { return CGFloat(w) }
        #endif
        if let w = UserDefaults.standard.object(forKey: "pageWidth") as? Double, w >= 300, w <= 1200 { return CGFloat(w) }
        return smallTouchBar ? 443 : 528   // plus 8 and the four page buttons (124)
    }()

    /// 13-inch MacBook Pros with a Touch Bar (2016-2022).
    static var smallTouchBar: Bool {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var buf = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &buf, &size, nil, 0)
        let model = String(cString: buf)
        return ["MacBookPro13,2", "MacBookPro13,1", "MacBookPro14,2", "MacBookPro15,2", "MacBookPro15,4",
                "MacBookPro16,1", "MacBookPro16,2", "MacBookPro16,3", "MacBookPro16,4", "MacBookPro17,1", "Mac14,7"].contains(model)
    }
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: compact ? 46 : Self.fullWidth, height: 30) }

    @objc private func tapped(_ g: NSClickGestureRecognizer) {
        if swallowTap { swallowTap = false; return }   // the finger-up that ended a long press
        if onTapAt?(g.location(in: self)) == true { return }
        onTap?()
    }

    @objc private func held(_ g: NSPressGestureRecognizer) {
        guard g.state == .began else { return }
        swallowTap = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.swallowTap = false }
        onLongPress?()
    }

    /// Yes is offered here only when all of the request fits on this line and nothing about it looks risky.
    func needsReview(_ a: Approval) -> Bool {
        !a.text.lineIsAll || !a.risks.isEmpty || DetailsRenderer.width(a.text.line, Self.requestFont) > Self.requestRoom - 2
    }
    private static let requestFont = NSFont.systemFont(ofSize: 12, weight: .medium)
    private static let requestRoom = fullWidth - AnswerButtons.width - 8 - 54
    /// After you tap Review, the bar says where to answer for a few seconds.
    var reviewUntil = 0.0

    /// The request gets all the room there is: a small heading, and what Claude wants to do under it.
    private func drawRequest(_ c: CGContext, _ a: Approval) {
        Renderer.draw(c, bounds: NSRect(x: 0, y: 0, width: 46, height: bounds.height), scene: model.scene(), compact: true)
        let review = needsReview(a), tapped = review && CACurrentMediaTime() < reviewUntil
        DetailsRenderer.text(tapped ? "ANSWER IN THE WINDOW ON YOUR SCREEN" : ApprovalPanel.ask(a.tool).uppercased(), .systemFont(ofSize: 9, weight: .semibold),
                             tapped ? NSColor(srgbRed: 1, green: 0.75, blue: 0.35, alpha: 1) : NSColor(white: 1, alpha: 0.6),
                             at: NSPoint(x: 54, y: 1), maxWidth: Self.requestRoom)
        DetailsRenderer.text(a.text.line, Self.requestFont, .white, at: NSPoint(x: 54, y: 12), maxWidth: Self.requestRoom)
        AnswerButtons.draw(c, bounds: bounds, review: review)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        if model.mood == .waiting {
            // Pulse the background orange so it's seen from the corner of the eye.
            let t = model.scene().t
            let k = 0.5 + 0.5 * sin(t * 2 * .pi / 1.2)
            let a = t < 10 ? 0.12 + 0.2 * k : 0.06 + 0.08 * k
            c.setFillColor(CGColor(srgbRed: 1, green: 0.55, blue: 0.15, alpha: CGFloat(a)))
            c.fill(bounds)
        }
        if showingDetails {
            Renderer.draw(c, bounds: NSRect(x: 0, y: 0, width: 46, height: bounds.height), scene: model.scene(), compact: true)
            let (d, l) = model.detailInfo()
            DetailsRenderer.draw(c, bounds: bounds, details: d, limits: l)
        } else if compact {
            Renderer.draw(c, bounds: bounds, scene: model.scene(), compact: true)
        } else {
            // While Claude asks for permission, Yes / No take the right side; otherwise the status has it all.
            if model.mood == .waiting, let request = model.approvals.first { drawRequest(c, request) }
            else { Renderer.draw(c, bounds: bounds, scene: model.scene(), compact: false) }
        }
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSTouchBarDelegate, NSMenuDelegate {
    let model = StatusModel()
    let trayId = NSTouchBarItem.Identifier("local.sidekick.tray")
    let mainId = NSTouchBarItem.Identifier("local.sidekick.main")
    let navId = NSTouchBarItem.Identifier("local.sidekick.nav")
    var bar: NSTouchBar!
    var trayView: MascotView!
    var fullView: MascotView!
    var statusItem: NSStatusItem!

    // Pages: the mascot (status), "/" (slash commands) and stats, switched from the right of the bar.
    enum Page: Int { case status, sessions, commands, stats }
    private(set) var page: Page = .status
    let pageHost = NSView()
    let commandsPage = CommandsPage(frame: .zero)
    let today = TodayStats()
    var statsView: StatsView!
    var sessionsPage: SessionsPage!
    let center = ApprovalCenter()
    let approvalPanel = ApprovalPanel()
    var nav: NSSegmentedControl!
    static let navWidth: CGFloat = 124

    static func option(_ key: String, _ fallback: Bool) -> Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? fallback }
    var timer: Timer?
    let statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let mascotMenu = NSMenu()

    /// Bring the bar back on every status change, Ready included. Closing it with ✕ (or Hide)
    /// still works: it stays closed until Claude's status next changes.
    var keepShowing: Bool {
        get { UserDefaults.standard.object(forKey: "keepShowing") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "keepShowing") }
    }
    /// While any screenshot UI is on screen (⌘⇧3 thumbnail, ⌘⇧4 crosshair, ⌘⇧5 toolbar, ⌘⇧6),
    /// the bar steps aside so the Touch Bar shows the screenshot controls (Cancel, Options...).
    private var steppedAside = false
    private var lastScreenshotCheck = 0.0
    private static let screenshotApps: Set<String> = ["com.apple.screencaptureui", "com.apple.screencapture", "com.apple.Screenshot"]

    /// Checks window owners only (no window titles or contents, so no Screen Recording permission).
    private static func screenshotOnScreen() -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        return list.contains { w in
            let name = (w[kCGWindowOwnerName as String] as? String ?? "").lowercased()
            if name.contains("screencapture") || name == "screenshot" { return true }
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t else { return false }
            return screenshotApps.contains(NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "")
        }
    }

    private func checkScreenshot() {
        let now = CACurrentMediaTime()
        guard now - lastScreenshotCheck > 0.4 else { return }
        lastScreenshotCheck = now
        let on = Self.screenshotOnScreen()
        if on, !steppedAside {
            steppedAside = true
            PrivateTouchBar.minimize(bar)
        } else if !on, steppedAside {
            steppedAside = false
            if keepShowing { showBar() }
        }
    }

    var autoShow: Bool {
        get { UserDefaults.standard.object(forKey: "autoShow") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "autoShow") }
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        guard center.start() else { NSApp.terminate(nil); return }   // already running
        CodexPet.restore()
        center.enabled = Self.option("answerHere", true)
        let titleFont = NSFont.systemFont(ofSize: 14, weight: .semibold)
        Renderer.workingTitleWidth = SpinnerVerbs.all
            .map { NSAttributedString(string: $0 + "...", attributes: [.font: titleFont]).size().width }
            .max() ?? 82
        fullView = MascotView(model: model, compact: false)
        fullView.widthAnchor.constraint(equalToConstant: MascotView.fullWidth).isActive = true
        trayView = MascotView(model: model, compact: true)
        trayView.widthAnchor.constraint(equalToConstant: 46).isActive = true
        // Tap: jump to the app running Claude. Long-press: model / context / usage details.
        trayView.onTap = { [weak self] in self?.showBar() }
        trayView.onLongPress = { [weak self] in
            self?.showBar()
            self?.setPage(.status)
            self?.fullView.detailsUntil = CACurrentMediaTime() + 15
        }
        fullView.onTap = { [weak self] in self?.model.activateFocusApp() }
        fullView.onTapAt = { [weak self] pt in self?.tappedStatus(at: pt) ?? false }
        fullView.onLongPress = { [weak self] in self?.fullView.toggleDetails() }
        setupPages()

        if useScreenTop {
            // No Touch Bar (or you'd rather see it on screen): the same pages live in the island instead.
            island = Island(model: model, pageHost: pageHost, nav: nav, pageWidth: MascotView.fullWidth, navWidth: Self.navWidth)
            island?.opensItself = autoShow
        } else {
            bar = NSTouchBar()
            bar.delegate = self
            bar.defaultItemIdentifiers = [mainId, navId]

            let tray = NSCustomTouchBarItem(identifier: trayId)
            tray.view = trayView
            PrivateTouchBar.addSystemTrayItem(tray)
            PrivateTouchBar.setControlStripPresence(trayId, true)
            PrivateTouchBar.showCloseBox(false)   // no ✕: hide the bar from the menu bar icon instead
        }

        setupMenuBar()

        model.onMoodChange = { [weak self] m in
            guard let self, !self.steppedAside else { return }
            if self.keepShowing || (self.autoShow && m != .idle) { self.showBar() }
            if m == .waiting { self.setPage(.status) }   // Claude needs you: show that, whatever page is up
            self.island?.moodChanged(m)
            if m == .working, self.page == .status, Self.option("preferSessions", true), self.model.chips().count > 1 { self.setPage(.sessions) }
            if self.model.previewing { self.playSound(m == .waiting ? .needsYou : m == .done ? .finished : nil) }
        }
        // Sounds go with what a session did, not with what the bar shows: the bar follows the window you are in.
        model.onSessionEvent = { [weak self] e in
            guard let self, !self.steppedAside else { return }
            self.playSound(e)
        }
        model.tick()
        if onlyWithClaude && !ClaudePresence.isRunning() {
            sleep()   // started at login with no Claude around: stay out of sight until one starts
        } else {
            startAnimating()
            showBar()
        }
        watchForClaude()
        center.onChange = { [weak self] in self?.approvalsChanged() }
        model.onEscaped = { [weak self] sid in self?.center.settled(session: sid) }
        approvalPanel.onAnswer = { [weak self] a, yes, why in self?.center.answer(a.id, allow: yes, reason: why) }
        approvalPanel.onOpen = { [weak self] a in self?.model.activate(sessionId: a.sid) }
    }

    func applicationWillTerminate(_ n: Notification) { center.stop() }

    // MARK: Approvals

    private func approvalsChanged() {
        model.answeredAt = center.answeredAt
        model.approvals = center.pending
        model.tick()
        guard let a = center.pending.first else { approvalPanel.hide(); return }
        fullView.detailsUntil = 0      // the request takes the bar: its Yes and No are never under another view
        approvalPanel.fill(a, session: model.name(sessionId: a.sid), count: center.pending.count)
        if Self.option("approvalWindow", true) { approvalPanel.show() }
        setPage(.status)
        touchReadyAt = CACurrentMediaTime() + 0.7
    }
    /// The Touch Bar buttons also wait a moment after a new request appears.
    private var touchReadyAt = 0.0

    // MARK: Only while Claude is running

    /// Show the bar, the Control Strip mascot and the menu bar icon only while the Claude app or
    /// Claude Code in a terminal is running. Otherwise everything is hidden and the animation stops.
    var onlyWithClaude: Bool {
        get { UserDefaults.standard.object(forKey: "onlyWithClaude") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "onlyWithClaude") }
    }
    private(set) var asleep = false
    private var goneSince: Double?
    private var presenceTimer: Timer?

    private func watchForClaude() {
        // The Claude app opening or quitting is announced; Claude Code in a terminal is checked every 2 s.
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] n in
                let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                if app?.bundleIdentifier == CommandCatalog.desktopBundleId { self?.checkForClaude() }
            }
        }
        for (name, off) in [(NSWorkspace.screensDidSleepNotification, true), (NSWorkspace.screensDidWakeNotification, false)] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                self.displayOff = off
                if self.timer != nil { self.timer?.invalidate(); self.timer = nil; self.startAnimating() }
            }
        }
        presenceTimer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.checkForClaude() }
        RunLoop.main.add(presenceTimer!, forMode: .common)
    }

    private func checkForClaude() {
        if !onlyWithClaude || !center.pending.isEmpty || ClaudePresence.isRunning() {
            goneSince = nil
            if asleep { wake() }
        } else if !asleep {
            // Wait a moment first, so quitting and restarting Claude doesn't make the bar flicker.
            let now = CACurrentMediaTime()
            if let since = goneSince, now - since >= 3 { sleep() } else if goneSince == nil { goneSince = now }
        }
    }

    private func sleep() {
        asleep = true
        goneSince = nil
        if let island {
            island.hide()
        } else {
            PrivateTouchBar.minimize(bar)
            PrivateTouchBar.setControlStripPresence(trayId, false)
        }
        statusItem.isVisible = false
        timer?.invalidate()
        timer = nil
        setPage(.status)
    }

    private func wake() {
        asleep = false
        if island == nil { PrivateTouchBar.setControlStripPresence(trayId, true) }
        statusItem.isVisible = true
        model.tick()
        startAnimating()
        showBar()
    }

    private func startAnimating() {
        guard timer == nil else { return }
        rate = wantedRate()
        let t = Timer(timeInterval: 1 / rate, repeats: true) { [weak self] _ in self?.frame() }
        t.tolerance = 0.15 / rate   // lets macOS wake up for several things at once
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Frames per second. Drawing is nearly all the app costs, so it only goes as fast as what's showing needs.
    /// Never below 4 while the display is on, so a request always shows up right away.
    private var rate = 0.0
    private var displayOff = false
    private func wantedRate() -> Double {
        if displayOff { return 1 }   // nothing to see, but sounds still work
        let r: Double
        switch model.mood {
        case .idle: r = CodexPet.lively ? 12 : 6        // a pet walking or waving needs its frames
        case .working: r = 12
        case .waiting: r = 15
        case .done: r = CACurrentMediaTime() - model.animStart < 8 ? 24 : 10   // the celebration, then the flag
        }
        return Self.option("lowPower", false) ? max(4, r / 2) : r
    }
    private var lastStatsDraw = 0.0, lastCommandsCheck = 0.0

    private func frame() {
        model.tick()
        if let island { island.tick() } else { checkScreenshot() }
        switch page {
        case .status: fullView.needsDisplay = true
        case .sessions: sessionsPage.needsDisplay = true
        case .stats:
            today.refresh(ifOlderThan: 15)
            if CACurrentMediaTime() - lastStatsDraw > 0.5 { lastStatsDraw = CACurrentMediaTime(); statsView.needsDisplay = true }
        case .commands:     // gone from Claude's window to Codex's, or back: show that tool's commands
            if CACurrentMediaTime() - lastCommandsCheck > 1 {
                lastCommandsCheck = CACurrentMediaTime()
                let t = model.commandTarget()
                if (t.meta.count > 9 && t.meta[9] == "codex") != commandsAreCodex { loadCommands() }
            }
        }
        trayView.needsDisplay = true
        checkUsage()
        if wantedRate() != rate { timer?.invalidate(); timer = nil; startAnimating() }
    }

    // MARK: Pages

    private func setupPages() {
        statsView = StatsView(model: model, today: today)
        sessionsPage = SessionsPage(model: model)
        sessionsPage.onTap = { [weak self] sid in self?.model.activate(sessionId: sid) }
        commandsPage.onPick = { [weak self] cmd in self?.send(cmd) }
        pageHost.translatesAutoresizingMaskIntoConstraints = false
        pageHost.widthAnchor.constraint(equalToConstant: MascotView.fullWidth).isActive = true
        pageHost.heightAnchor.constraint(equalToConstant: 30).isActive = true
        for v in [fullView!, sessionsPage!, commandsPage, statsView!] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            pageHost.addSubview(v)
            NSLayoutConstraint.activate([
                v.leadingAnchor.constraint(equalTo: pageHost.leadingAnchor),
                v.trailingAnchor.constraint(equalTo: pageHost.trailingAnchor),
                v.topAnchor.constraint(equalTo: pageHost.topAnchor),
                v.bottomAnchor.constraint(equalTo: pageHost.bottomAnchor),
            ])
        }

        // Four pages: the mascot (status), sessions, "/" (slash commands) and stats.
        nav = FirstClickSegmentedControl(labels: ["", "", "/", ""], trackingMode: .selectOne, target: self, action: #selector(navChanged(_:)))
        nav.setImage(Self.menuIcon(), forSegment: 0)
        nav.setImage(NSImage(systemSymbolName: "rectangle.stack.fill", accessibilityDescription: "Sessions"), forSegment: 1)
        nav.setImage(NSImage(systemSymbolName: "chart.bar.fill", accessibilityDescription: "Stats"), forSegment: 3)
        nav.font = .systemFont(ofSize: 17, weight: .semibold)
        for i in 0..<4 { nav.setWidth((Self.navWidth - 8) / 4, forSegment: i) }
        nav.widthAnchor.constraint(equalToConstant: Self.navWidth).isActive = true
        setPage(.status)
    }

    func setPage(_ p: Page) {
        if p == .sessions, page != .sessions { sessionsPage.toStart() }
        if p == .stats, page != .stats { statsView.toStart() }
        page = p
        fullView.isHidden = p != .status
        commandsPage.isHidden = p != .commands
        sessionsPage.isHidden = p != .sessions
        statsView.isHidden = p != .stats
        nav.selectedSegment = p.rawValue
        switch p {
        case .commands: loadCommands()
        case .stats: today.refresh(ifOlderThan: 5)
        case .status, .sessions: break
        }
    }

    @objc private func navChanged(_ sender: NSSegmentedControl) {
        setPage(Page(rawValue: sender.selectedSegment) ?? .status)
    }

    /// The commands for the session you'd be typing into: Codex's for a Codex session, else Claude Code's
    /// (where the app decides which built-ins apply).
    private var commandsAreCodex = false
    private func loadCommands() {
        let target = model.commandTarget()
        commandsAreCodex = target.meta.count > 9 && target.meta[9] == "codex"
        if commandsAreCodex { commandsPage.setCommands(CommandCatalog.codex); return }
        let desktop = target.app?.bundleIdentifier == CommandCatalog.desktopBundleId
            || (target.meta.count > 2 && target.meta[2] == CommandCatalog.desktopBundleId)
            // No terminal in the VS Code / Cursor extension panel or the Claude app: leave out terminal-only commands.
            || (target.meta.count > 7 && ["claude-vscode", "claude-desktop"].contains(target.meta[7]))
        let project = target.meta.count > 6 ? target.meta[6].split(separator: " ").map(String.init) : []
        commandsPage.setCommands(CommandCatalog.load(desktop: desktop, projectCommands: project))
    }

    /// Puts "/name" in front of Claude or Codex: copied for you to paste, or typed if you turned that on. You press Return.
    private var askedToType = false, typingNow = false
    private func send(_ cmd: SlashCommand) {
        guard !typingNow, CommandCatalog.typable(cmd.name) else { return }      // one at a time: two would mix their letters
        // Without the permission to type, it's copied instead, so a tap always gets you something.
        let wanted = Self.option("typeCommands", false), typing = wanted && KeyTyper.allowed
        if wanted, !typing, !askedToType { askedToType = true; KeyTyper.requestAccess() }
        let text = "/" + cmd.name
        let target = model.commandTarget()
        // The list on show must be the one for the session it would go to: you may have changed windows since it was filled.
        if (target.meta.count > 9 && target.meta[9] == "codex") != commandsAreCodex {
            loadCommands()
            commandsPage.toast(commandsAreCodex ? "Now showing Codex's commands. Tap again" : "Now showing Claude Code's commands. Tap again", seconds: 3)
            return
        }
        guard let app = target.app else { commandsPage.toast("No session found. Start Claude Code or Codex first"); return }
        let name = app.localizedName ?? (commandsAreCodex ? "Codex" : "Claude")
        // A session asking for permission takes single keys as its answer. Nothing is typed at one: letters
        // meant as a command must never be read as "yes".
        if typing { model.tickNow() }
        if typing, model.asksInApp(app.processIdentifier) {
            commandsPage.toast("\(commandsAreCodex ? "Codex" : "Claude") is asking for permission. Answer that first", seconds: 3)
            return
        }
        app.activate(options: [.activateIgnoringOtherApps, .activateAllWindows])
        if !typing {
            KeyTyper.board.clearContents()
            KeyTyper.board.setString(text, forType: .string)
            commandsPage.toast(wanted ? "Copied \(text): press ⌘V. To type it, allow Accessibility" : "Copied \(text). Press ⌘V then Return in \(name)", seconds: wanted ? 5 : 2.2)
            return
        }
        typingNow = true
        func attempt(_ n: Int) {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier {
                // Asked again at the last moment: a request may have come up while the app was coming forward.
                model.tickNow()
                guard !model.asksInApp(app.processIdentifier) else {
                    typingNow = false
                    commandsPage.toast("\(commandsAreCodex ? "Codex" : "Claude") is asking for permission. Answer that first", seconds: 3)
                    return
                }
                KeyTyper.type(text, into: app) { [weak self] ok in
                    self?.typingNow = false
                    self?.commandsPage.toast(ok ? "Typed \(text) in \(name). Press Return to run it" : "Stopped: \(name) is no longer in front")
                }
            } else if n < 20 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { attempt(n + 1) }
            } else {
                typingNow = false
                commandsPage.toast("Couldn't bring \(name) to the front. Click it, then tap again")
            }
        }
        attempt(0)
    }

    @objc func showBar() {
        guard !asleep else { return }
        if let island { island.show() } else { PrivateTouchBar.present(bar, trayId: trayId) }
    }
    @objc func hideBar() {
        if let island { island.hide() } else { PrivateTouchBar.minimize(bar) }
    }

    // MARK: Touch Bar or top of screen

    var island: Island?
    /// Show Sidekick at the top of the screen (the island) instead of on the Touch Bar.
    /// Always on for Macs without a Touch Bar.
    var useScreenTop: Bool {
        get { !Hardware.hasTouchBar || (UserDefaults.standard.object(forKey: "useScreenTop") as? Bool ?? false) }
        set { UserDefaults.standard.set(newValue, forKey: "useScreenTop") }
    }

    @objc private func toggleScreenTop(_ sender: NSMenuItem) {
        useScreenTop.toggle()
        relaunch()
    }

    /// Switching between the Touch Bar and the island takes a fresh start.
    private func relaunch() {
        center.stop()   // so the new copy can take over
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: cfg) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }

    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier id: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        let item = NSCustomTouchBarItem(identifier: id)
        switch id {
        case mainId: item.view = pageHost
        case navId: item.view = nav
        default: return nil
        }
        return item
    }

    // MARK: Menu bar

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.isVisible = true   // macOS remembers it hidden from the last time Claude wasn't running
        statusItem.button?.image = Self.menuIcon()
        statusItem.button?.imagePosition = .imageLeading
        let menu = NSMenu()
        menu.delegate = self
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Show Sidekick", action: #selector(showBar), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Hide Sidekick", action: #selector(hideBar), keyEquivalent: "").target = self
        menu.addItem(.separator())
        func group(_ title: String) -> NSMenu {
            let m = NSMenu()
            menu.setSubmenu(m, for: menu.addItem(withTitle: title, action: nil, keyEquivalent: ""))
            return m
        }
        func toggle(_ m: NSMenu, _ title: String, _ key: String, _ fallback: Bool) {
            let i = m.addItem(withTitle: title, action: #selector(toggleOption(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = [key, fallback] as [Any]
            i.state = Self.option(key, fallback) ? .on : .off
        }
        let approvals = group("Approvals")
        toggle(approvals, "Answer permission requests here", "answerHere", true)
        toggle(approvals, "Show the approval window", "approvalWindow", true)
        let display = group("Display")
        if Hardware.hasTouchBar {
            let top = display.addItem(withTitle: "Show at top of screen instead of Touch Bar", action: #selector(toggleScreenTop(_:)), keyEquivalent: "")
            top.target = self
            top.state = useScreenTop ? .on : .off
        }
        toggle(display, "Keep showing", "keepShowing", true)
        toggle(display, "Pop up when status changes", "autoShow", true)
        toggle(display, "Only while Claude or Codex is running", "onlyWithClaude", true)
        toggle(display, "Open Sessions when several are running", "preferSessions", true)
        toggle(display, "Show plan usage in the menu bar", "menuUsage", true)
        toggle(display, "Keep plan limits up to date", "freshUsage", true)
        toggle(display, "Sleep at night", "nightMode", true)
        toggle(display, "Simpler animation (saves battery)", "lowPower", false)
        mascotMenu.delegate = self
        display.setSubmenu(mascotMenu, for: display.addItem(withTitle: "Mascot", action: nil, keyEquivalent: ""))
        fillMascotMenu()
        let sounds = group("Sounds")
        toggle(sounds, "When a session needs you", "soundWaiting", true)
        toggle(sounds, "When a session finishes", "soundDone", false)
        toggle(sounds, "When plan usage passes 80% and 95%", "soundUsage", true)
        toggle(sounds, "Quiet from 11 pm to 6 am", "quietNights", true)
        let commands = group("Slash commands")
        toggle(commands, "Type them for me (needs Accessibility)", "typeCommands", false)
        let previews = group("Preview animation")
        for (i, (title, _)) in Self.previews.enumerated() {
            if title.isEmpty { previews.addItem(.separator()); continue }
            let it = previews.addItem(withTitle: title, action: #selector(preview(_:)), keyEquivalent: "")
            it.target = self
            it.tag = i
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: Self.versionLine, action: nil, keyEquivalent: "").isEnabled = false
        menu.addItem(withTitle: "Quit Sidekick", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    /// Claude, then every Codex pet whose pictures are on this Mac. Filled again each time it opens.
    private func fillMascotMenu() {
        mascotMenu.removeAllItems()
        let chosen = CodexPet.choice
        func choice(_ title: String, _ id: String) {
            let i = mascotMenu.addItem(withTitle: title, action: #selector(chooseMascot(_:)), keyEquivalent: "")
            i.target = self; i.representedObject = id; i.state = id == chosen ? .on : .off
        }
        choice("Match the tool of each session", "auto")
        choice("Always Claude", "claude")
        mascotMenu.addItem(.separator())
        let pets = CodexPets.found()
        let header = mascotMenu.addItem(withTitle: pets.isEmpty ? "No Codex pets on this Mac yet" : "Always this Codex pet", action: nil, keyEquivalent: "")
        header.isEnabled = false
        for p in pets { choice(p.name, p.id) }
    }

    private func playSound(_ e: StatusModel.SessionEvent?) {
        guard let e, !(Self.option("quietNights", true) && StatusModel.isNight()) else { return }
        switch e {
        case .needsYou: if Self.option("soundWaiting", true) { NSSound(named: "Glass")?.play() }
        case .finished: if Self.option("soundDone", false) { NSSound(named: "Hero")?.play() }
        }
    }

    @objc private func chooseMascot(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        CodexPet.pick(id, petOnBar: false)      // the menu says "always", and means it
    }

    @objc private func toggleOption(_ sender: NSMenuItem) {
        guard let o = sender.representedObject as? [Any], let key = o[0] as? String, let fallback = o[1] as? Bool else { return }
        let on = !Self.option(key, fallback)
        UserDefaults.standard.set(on, forKey: key)
        sender.state = on ? .on : .off
        switch key {
        case "answerHere": center.enabled = on
        case "approvalWindow": if on { approvalPanel.show() } else if let a = approvalPanel.current { approvalPanel.hide(); approvalPanel.fill(a, session: model.name(sessionId: a.sid), count: center.pending.count) }
        case "onlyWithClaude": checkForClaude()
        case "keepShowing": if on { showBar() }
        case "autoShow": island?.opensItself = on
        case "lowPower": timer?.invalidate(); timer = nil; if !asleep { startAnimating() }
        case "typeCommands": if on, !KeyTyper.allowed { KeyTyper.requestAccess() }
        case "menuUsage": lastUsageCheck = 0
        default: break
        }
    }

    // MARK: Plan usage in the menu bar, and a sound as it runs out

    private var lastUsageCheck = 0.0
    private let usageRefresher = UsageRefresher()
    private var lastUsage: Double?
    private var usageIsCodex = false
    private func checkUsage() {
        let now = CACurrentMediaTime()
        guard now - lastUsageCheck > 5 else { return }
        lastUsageCheck = now
        if Self.option("freshUsage", true), !displayOff {
            let recent = Date().timeIntervalSince1970 - 600
            usageRefresher.check(working: model.sessions.contains { $0.updated > recent }, looking: page == .stats)
        }
        // Old numbers mislead, so they are left out. With a Codex session on the bar, the number is Codex's first limit.
        let inCodex = model.focusCodexRollout() != nil
        if inCodex != usageIsCodex { usageIsCodex = inCodex; lastUsage = nil }
        var used: Double?
        if inCodex {
            CodexStats.shared.refresh(ifOlderThan: 10)
            let s = CodexStats.shared.snapshot
            if let at = s.limitsAt, Date().timeIntervalSince(at) < 3600 { used = s.limits.first?.used }
        } else {
            used = model.accountUsage().flatMap { Date().timeIntervalSince($0.at) < 3600 ? $0.fiveHour : nil }
        }
        statusItem.button?.title = Self.option("menuUsage", true) ? used.map { " \(SK.whole($0.rounded()))%" } ?? "" : ""
        guard let used else { return }
        if let before = lastUsage, [80.0, 95.0].contains(where: { before < $0 && used >= $0 }), Self.option("soundUsage", true),
           !(Self.option("quietNights", true) && StatusModel.isNight()) { NSSound(named: "Funk")?.play() }
        lastUsage = used
    }

    func menuWillOpen(_ menu: NSMenu) {
        if menu === mascotMenu { fillMascotMenu(); return }
        let s = model.scene()
        statusLine.title = "\(s.title.trimmingCharacters(in: CharacterSet(charactersIn: "."))) — \(s.subtitle.prefix(80))"
    }

    /// The right side of the status page while a request is open: Yes (or Review) and No. A tap anywhere else jumps to the session.
    private func tappedStatus(at pt: CGPoint) -> Bool {
        guard model.mood == .waiting else { return false }
        // The details view draws no Yes or No, so a tap on it must not be one. It goes back to the request instead.
        if fullView.showingDetails { fullView.detailsUntil = 0; return true }
        guard let a = model.approvals.first else {
            guard let s = model.focusSession else { return false }
            model.activate(sessionId: s.id)
            return true
        }
        let left = fullView.bounds.maxX - AnswerButtons.width
        guard pt.x > left - 4 else { model.activate(sessionId: a.sid); return true }
        guard CACurrentMediaTime() >= touchReadyAt else { return true }
        if pt.x > left + AnswerButtons.width / 2 { center.answer(a.id, allow: false) }
        else if fullView.needsReview(a) {
            approvalPanel.show()
            approvalPanel.flash()
            fullView.reviewUntil = CACurrentMediaTime() + 4
        }
        else { center.answer(a.id, allow: true) }
        return true
    }

    private static let previews: [(String, (Mood, StatusModel.PreviewExtras))] = {
        typealias X = StatusModel.PreviewExtras
        return [
            ("Idle", (.idle, X())),
            ("Sleeping (night)", (.idle, X(night: true))),
            ("Needs you", (.waiting, X())),
            ("", (.idle, X())),
            ("Working: building", (.working, X(activity: .build))),
            ("Working: reading", (.working, X(activity: .read))),
            ("Working: writing", (.working, X(activity: .write))),
            ("Working: command", (.working, X(activity: .command))),
            ("Working: web", (.working, X(activity: .web))),
            ("Working: searching", (.working, X(activity: .search))),
            ("Working: subagents", (.working, X(activity: .agent))),
            ("Working: thinking", (.working, X(activity: .think))),
            ("Coffee break (10+ min)", (.working, X(activity: .command, workSecs: 650))),
            ("Tired and sweating (30+ min, context full)", (.working, X(activity: .build, heavy: true, workSecs: 1900))),
            ("", (.idle, X())),
            ("Done", (.done, X())),
            ("Done: commit", (.done, X(celebration: .commit))),
            ("Done: push", (.done, X(celebration: .push))),
            ("Done: tests", (.done, X(celebration: .tests))),
        ]
    }()

    @objc private func preview(_ sender: NSMenuItem) {
        guard Self.previews.indices.contains(sender.tag) else { return }
        let (m, extras) = Self.previews[sender.tag].1
        showBar()
        setPage(.status)
        model.startPreview(m, extras: extras)
        island?.peek(m == .done ? 20 : 12)   // open the island for as long as the preview plays
    }

    /// The small mark for the menu bar and the Touch Bar's first tab: the app icon's bar with
    /// its two eyes cut out. One colour, so macOS tints it for light and dark menu bars.
    /// "Sidekick 0.1.0", with the commit when the build isn't exactly that release. It is what a bug report should quote.
    static let versionLine: String = {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "", commit = info["SKCommit"] as? String ?? ""
        return "Sidekick" + (version.isEmpty ? "" : " " + version) + (commit.isEmpty ? "" : " (\(commit))")
    }()

    private static func menuIcon() -> NSImage {
        let img = NSImage(size: NSSize(width: 24, height: 18), flipped: true) { r in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            let bar = CGRect(x: 1, y: 3.5, width: r.width - 2, height: 11)
            let path = CGMutablePath()
            path.addRoundedRect(in: bar, cornerWidth: 3.4, cornerHeight: 3.4)
            let eye = CGSize(width: 2.6, height: 5.2)
            for dx in [-2.7, 2.7] as [CGFloat] {
                let e = CGRect(x: bar.midX + dx - eye.width / 2, y: bar.midY - eye.height / 2, width: eye.width, height: eye.height)
                path.addRoundedRect(in: e, cornerWidth: eye.width / 2, cornerHeight: eye.width / 2)
            }
            c.addPath(path)
            c.setFillColor(NSColor.black.cgColor)
            c.fillPath(using: .evenOdd)
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = "Sidekick"
        return img
    }
}

let app = NSApplication.shared
#if SK_TESTING
/// "--drive": the real pages in a window nobody sees, clicked with real events. One command per line, one answer each.
extension AppDelegate {
    func drive(typing: Bool) {
        UserDefaults.standard.register(defaults: ["approvalWindow": false, "typeCommands": typing])
        guard center.start() else { print("BUSY"); exit(3) }
        fullView = MascotView(model: model, compact: false)
        fullView.onTap = { print("jump") }
        fullView.onTapAt = { [weak self] in self?.tappedStatus(at: $0) ?? false }
        setupPages()
        let w = NSWindow(contentRect: NSRect(x: -9000, y: -9000, width: MascotView.fullWidth + 8 + Self.navWidth, height: 30), styleMask: .borderless, backing: .buffered, defer: false)
        for v in [pageHost, nav!] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; w.contentView!.addSubview(v) }
        NSLayoutConstraint.activate([pageHost.leadingAnchor.constraint(equalTo: w.contentView!.leadingAnchor), nav.leadingAnchor.constraint(equalTo: pageHost.trailingAnchor, constant: 8)])
        w.contentView!.layoutSubtreeIfNeeded()
        w.orderFrontRegardless()   // far off the screen, but macOS only delivers clicks to windows it knows
        center.onChange = { [weak self] in self?.approvalsChanged() }
        func click(_ v: NSView, _ p: NSPoint) {
            let at = v.convert(p, to: nil)
            func e(_ t: NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(with: t, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            }
            if v is NSSegmentedControl { NSApp.postEvent(e(.leftMouseUp), atStart: false); w.sendEvent(e(.leftMouseDown)) }   // it waits for the release itself
            else { w.sendEvent(e(.leftMouseDown)); w.sendEvent(e(.leftMouseUp)) }
        }
        func run(_ p: [String]) -> String? {
            let b = fullView.bounds, arg = p.count > 1 ? p[1] : ""
            switch p[0] {
            case "left": click(fullView, NSPoint(x: b.maxX - AnswerButtons.width * 0.75, y: 15))
            case "right": click(fullView, NSPoint(x: b.maxX - AnswerButtons.width * 0.25, y: 15))
            case "nav": click(nav, NSPoint(x: (CGFloat(Int(arg)!) + 0.5) * nav.bounds.width / 4, y: nav.bounds.midY))
            case "chip":
                model.tick(); setPage(.sessions); sessionsPage.display()
                _ = sessionsPage.bitmapImageRepForCachingDisplay(in: sessionsPage.bounds).map { sessionsPage.cacheDisplay(in: sessionsPage.bounds, to: $0) }
                guard let r = sessionsPage.place(of: arg) else { return "no such button" }
                click(sessionsPage, NSPoint(x: r.midX, y: r.midY))
            case "more", "swipe":
                let v: NSView = page == .stats ? statsView : sessionsPage
                func redraw() { if let b = v.bitmapImageRepForCachingDisplay(in: v.bounds) { v.cacheDisplay(in: v.bounds, to: b) } }
                model.tick(); if page != .stats, page != .sessions { setPage(.sessions) }; redraw()
                if arg == "look" { break }
                if p[0] == "more" {
                    guard let r = page == .stats ? statsView.more : sessionsPage.moreButton else { return "no more button" }
                    click(v, NSPoint(x: r.midX, y: r.midY))
                } else {
                    let dx = CGFloat(Double(arg)!), y = v.bounds.midY
                    func e(_ t: NSEvent.EventType, _ x: CGFloat) { w.sendEvent(NSEvent.mouseEvent(with: t, location: v.convert(NSPoint(x: x, y: y), to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!) }
                    e(.leftMouseDown, 250); for i in 1...10 { e(.leftMouseDragged, 250 + dx * CGFloat(i) / 10) }; e(.leftMouseUp, 250 + dx)
                }
                redraw()
            case "pick":
                setPage(.commands)
                guard let c = commandsPage.commands.first(where: { $0.name == arg }) else { return "no such command" }
                send(c)
            case "details": fullView.toggleDetails(); return fullView.showingDetails ? "details" : "status"
            case "mascots": setPage(.stats); return statsView.samplePicker().joined(separator: " ")
            case "cmds": model.tick(); setPage(.commands); return commandsPage.commands.prefix(3).map(\.name).joined(separator: " ")
            case "quit": center.stop(); exit(0)
            default: break
            }
            return nil
        }
        Thread.detachNewThread {
            while let l = readLine() {
                let p = l.split(separator: " ").map(String.init)
                let early = DispatchQueue.main.sync { run(p) }
                Thread.sleep(forTimeInterval: p[0] == "pick" ? 1.5 : 0.45)
                DispatchQueue.main.sync {
                    self.model.tick()
                    let window = self.approvalPanel.view.window?.isVisible == true
                    if window { self.approvalPanel.hide() }
                    let o: [String: Any] = ["early": early ?? "", "mood": self.model.mood.rawValue, "open": self.center.pending.count, "window": window, "stats": self.statsView.shown, "shown": self.sessionsPage.shown, "flashes": self.approvalPanel.flashes, "page": self.page.rawValue,
                                            "nav": Double(self.nav.frame.maxX), "front": NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "",
                                            "toast": self.commandsPage.message, "mayType": KeyTyper.allowed]
                    print(String(decoding: try! JSONSerialization.data(withJSONObject: o), as: UTF8.self))
                }
            }
            exit(0)
        }
        print("READY")
    }
}
/// "--shots": the whole app on the real Touch Bar, told by Tests/shots.py which page to show.
extension AppDelegate {
    func followShots() {
        Thread.detachNewThread {
            while let l = readLine() {
                let p = l.split(separator: " ").map(String.init)
                DispatchQueue.main.sync {
                    switch p[0] {
                    case "page": self.setPage(Page(rawValue: Int(p[1])!)!)
                    case "hold": self.setPage(.sessions); self.sessionsPage.sampleHold(p[1])
                    case "end": self.setPage(.stats); self.statsView.sample(9999)
                    case "mascots": self.setPage(.stats); _ = self.statsView.samplePicker()
                    default: break
                    }
                    self.showBar()
                }
                Thread.sleep(forTimeInterval: 1.2)   // new buttons slide into place
                DispatchQueue.main.sync { print(self.model.mood.rawValue, self.page.rawValue, self.center.pending.count) }
            }
            exit(0)
        }
    }
}
if CommandLine.arguments.contains("--shots") { setvbuf(stdout, nil, _IOLBF, 0); DispatchQueue.main.asyncAfter(deadline: .now() + 1) { (NSApp.delegate as? AppDelegate)?.followShots(); print("READY") } }
if CommandLine.arguments.contains("--drive") {
    setvbuf(stdout, nil, _IOLBF, 0)
    let d = AppDelegate()
    app.setActivationPolicy(.accessory)
    DispatchQueue.main.async { d.drive(typing: CommandLine.arguments.contains("--typing")) }
    app.run()
}
if CommandLine.arguments.contains("--panel-test") { let bad = ApprovalPanel.selfTest(); print(bad.isEmpty ? "panel ok" : "\(bad)"); exit(bad.isEmpty ? 0 : 1) }
if let i = CommandLine.arguments.firstIndex(of: "--trust-test") {      // rules that guard what the app runs and types; the folder holds files made for it
    let d = CommandLine.arguments[i + 1]
    var bad: [String] = []
    func check(_ ok: Bool, _ what: String) { if !ok { bad.append(what) } }
    check(ClaudePresence.trusted(d + "/good/claude") && ClaudePresence.trusted(d + "/good/link"), "your own program, also through a link")
    check(!ClaudePresence.trusted(d + "/open/claude"), "a program anyone can change")
    check(!ClaudePresence.trusted(d + "/shared/claude"), "a program in a folder anyone can write to")
    check(!ClaudePresence.trusted(d + "/good/data") && !ClaudePresence.trusted(d + "/good") && !ClaudePresence.trusted(d + "/good/missing"), "a file that can't be run, a folder, nothing")
    check(!ClaudePresence.trusted("/private/tmp/claude") && !ClaudePresence.trusted("/Users/Shared/claude"), "anything in a shared or temporary place")
    check(["compact", "code-review", "postman:api-testing", "a.b_c"].allSatisfy(CommandCatalog.typable), "ordinary command names")
    check(!["", "2", "1yes", "a b", "x;rm", "a\nb", "-x", "/x", "é", String(repeating: "a", count: 65)].contains(where: CommandCatalog.typable), "names that could be an answer or a command of their own")
    print(bad.isEmpty ? "trust ok" : "\(bad)"); exit(bad.isEmpty ? 0 : 1)
}
if CommandLine.arguments.contains("--view") {      // which sessions the bar would follow right now
    let m = StatusModel(); m.tick()
    print("front:", NSWorkspace.shared.frontmostApplication?.localizedName ?? "?")
    for s in m.sessions { print(SessionMeta.agent(s.id), s.state, m.name(sessionId: s.id), m.inView.contains { $0.id == s.id } ? "in view" : "elsewhere") }
    print("bar:", m.mood.rawValue, m.focusSession.map { SessionMeta.agent($0.id) } ?? "none"); exit(0)
}
if CommandLine.arguments.contains("--states") { let m = StatusModel(); m.tick(); print(m.sessions.map { $0.id + ":" + $0.state }.sorted().joined(separator: " ")); exit(0) }
if let i = CommandLine.arguments.firstIndex(of: "--snapshot") { snapshot(to: CommandLine.arguments[i + 1]); exit(0) }
if let i = CommandLine.arguments.firstIndex(of: "--mascots") { mascotSheets(to: CommandLine.arguments[i + 1]); exit(0) }
if let i = CommandLine.arguments.firstIndex(of: "--gallery") { mascotGallery(to: CommandLine.arguments[i + 1]); exit(0) }
#endif
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
