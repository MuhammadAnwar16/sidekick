import Cocoa

// MARK: - The logged-in Claude account

/// Who is logged in to Claude Code, read from ~/.claude.json (re-read only when that file changes).
/// Logging out and in with another account changes it, and the Touch Bar follows.
struct ClaudeAccount: Equatable {
    var uuid: String, name: String, plan: String

    static var configURL: URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        if let dir = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"] {
            let u = URL(fileURLWithPath: dir).appendingPathComponent(".claude.json")
            if FileManager.default.fileExists(atPath: u.path) { return u }
        }
        return home.appendingPathComponent(".claude.json")
    }

    private static var cache: (stamp: Date?, account: ClaudeAccount?) = (nil, nil)
    private static let lock = NSLock()

    /// nil when logged out (or Claude Code has never logged in).
    static func current() -> ClaudeAccount? {
        lock.lock(); defer { lock.unlock() }
        let url = configURL
        let stamp = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        if let c = cache.stamp, c == stamp { return cache.account }
        var a: ClaudeAccount?
        if let data = SK.file(url.path, max: 64 << 20),
           let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let acct = o["oauthAccount"] as? [String: Any], let uuid = acct["accountUuid"] as? String, !uuid.isEmpty {
            let email = acct["emailAddress"] as? String ?? ""
            var name = (acct["displayName"] as? String) ?? (acct["fullName"] as? String) ?? ""
            if name.isEmpty { name = email.split(separator: "@").first.map(String.init) ?? "Claude" }
            name = SK.label(name, max: 60)
            let type = (acct["organizationType"] as? String ?? "").lowercased()
            let plan = type.contains("max") ? "Max" : type.contains("pro") ? "Pro"
                : type.contains("team") ? "Team" : type.contains("enterprise") ? "Enterprise" : ""
            a = ClaudeAccount(uuid: uuid, name: name, plan: plan)
        }
        cache = (stamp, a)
        return a
    }

    /// Whether a status line snapshot was saved while this account was logged in. Snapshots from before
    /// this version (no tag) are trusted only while nobody is logged in to check against.
    static func owns(_ snapshot: URL, current: ClaudeAccount? = ClaudeAccount.current()) -> Bool {
        guard let current else { return true }
        let tag = snapshot.deletingPathExtension().appendingPathExtension("account")
        guard let saved = SK.text(tag.path, max: 256, follow: false) else { return false }
        return saved.trimmingCharacters(in: .whitespacesAndNewlines) == current.uuid
    }
}

// MARK: - Plan usage, shared by every session

/// Plan usage (5-hour and weekly) is account-wide, so whichever Terminal session's status line saw
/// it last knows it for all sessions, the Claude app's included (the app doesn't run status lines).
struct AccountUsage {
    var fiveHour: Double?, fiveReset: Double?
    var week: Double?, weekReset: Double?
    var at: Date   // when a status line (or the Claude app) last saved it
    var fromDesktop = false

    static let statusDir = URL(fileURLWithPath: SK.dir("status"))

    /// The newest of: what Claude Code last fetched, a Terminal status line snapshot, or the Claude app's own sample.
    /// Asked for on every redraw, so the files are looked at once every 2 seconds at most. Main thread only.
    static func latest(now: Date = Date(), dir: URL = statusDir) -> AccountUsage? {
        if let r = recent, r.dir == dir, abs(now.timeIntervalSince(r.at)) < 2 { return r.usage }
        let u = newest(now: now, dir: dir)
        recent = (now, dir, u)
        return u
    }
    private static var recent: (at: Date, dir: URL, usage: AccountUsage?)?

    private static func newest(now: Date, dir: URL) -> AccountUsage? {
        // The Claude app's sample doesn't say whose it is or when it resets, so it's only good for a short while.
        var app = DesktopApp.planUsage()
        if let a = app, now.timeIntervalSince(a.at) > 3600 { app = nil }
        let all = [fromClaudeCode(now: now), fromStatusLines(now: now, dir: dir), app].compactMap { $0 }
        return all.max { $0.at < $1.at }
    }

    private static var config: (stamp: Date?, json: [String: Any]) = (nil, [:])   // main thread only
    static func fromClaudeCode(now: Date = Date()) -> AccountUsage? {
        let url = ClaudeAccount.configURL
        let stamp = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        if stamp == nil || stamp != config.stamp { config = (stamp, json(url) ?? [:]) }
        guard let p = PlanLimits.parse(config: config.json, now: now.timeIntervalSince1970) else { return nil }
        return AccountUsage(fiveHour: p.fiveHour?.used, fiveReset: p.fiveHour?.reset, week: p.week?.used, weekReset: p.week?.reset,
                            at: Date(timeIntervalSince1970: p.at))
    }

    static func fromStatusLines(now: Date = Date(), dir: URL = statusDir) -> AccountUsage? {
        let account = ClaudeAccount.current()
        for (url, saved) in statusFiles(dir) {
            guard ClaudeAccount.owns(url, current: account), let o = json(url), let rl = o["rate_limits"] as? [String: Any] else { continue }
            func window(_ key: String) -> (Double, Double)? {
                guard let w = rl[key] as? [String: Any], let used = SK.sane((w["used_percentage"] as? NSNumber)?.doubleValue, max: 1000),
                      let reset = SK.sane((w["resets_at"] as? NSNumber)?.doubleValue), reset > now.timeIntervalSince1970 else { return nil }
                return (used, reset)
            }
            var u = AccountUsage(at: saved)
            if let (used, reset) = window("five_hour") { u.fiveHour = used; u.fiveReset = reset }
            if let (used, reset) = window("seven_day") { u.week = used; u.weekReset = reset }
            if u.fiveHour != nil || u.week != nil { return u }
        }
        return nil
    }

    /// The context window another session's status line reported for this exact model. Only
    /// trusted for a plain model id (no "[1m]" marker), and never when the context is already past it.
    static func contextLimit(model: String, tokens: Int, dir: URL = statusDir) -> Int? {
        guard !model.isEmpty else { return nil }
        let base = SessionDetails.baseModel(model)
        for (url, _) in statusFiles(dir) {
            guard let o = json(url), let id = (o["model"] as? [String: Any])?["id"] as? String,
                  !id.contains("[1m]"), SessionDetails.baseModel(id) == base,
                  let size = (o["context_window"] as? [String: Any])?["context_window_size"] as? Int,
                  size > 0, tokens <= size else { continue }
            return size
        }
        return nil
    }

    /// Status line snapshots, newest first.
    private static func statusFiles(_ dir: URL) -> [(URL, Date)] {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { u in (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate.map { (u, $0) } }
            .sorted { $0.1 > $1.1 }
    }

    private static func json(_ url: URL) -> [String: Any]? {
        SK.file(url.path, max: 64 << 20).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }
}

// MARK: - Keeping the limits up to date

/// Runs Claude Code's own "/usage" command in the background. It saves the new numbers in ~/.claude.json, where
/// Sidekick reads them. It uses no tokens, and Sidekick itself never touches your login or the network.
final class UsageRefresher {
    private var plan = RefreshPlan(), running = false

    func check(working: Bool, looking: Bool) {
        let now = Date(), before = AccountUsage.fromClaudeCode(now: now)?.at ?? .distantPast
        guard !running, plan.due(now: CACurrentMediaTime(), age: now.timeIntervalSince(before), working: working, looking: looking),
              let claude = ClaudePresence.executable() else { return }
        // `claude` has passed ClaudePresence.trusted: yours or the system's, and not something a project could have dropped in.
        let p = Process()
        p.executableURL = URL(fileURLWithPath: claude)
        // No settings, hooks, MCP servers, tools or saved session: only this command.
        p.arguments = ["-p", "/usage", "--setting-sources", "", "--strict-mcp-config", "--tools", "", "--no-session-persistence"]
        var env = ["DISABLE_AUTOUPDATER": "1", "PATH": "/usr/bin:/bin:/usr/sbin:/sbin:" + (claude as NSString).deletingLastPathComponent]
        for k in ["HOME", "USER", "LOGNAME", "TMPDIR", "LANG", "CLAUDE_CONFIG_DIR"] { env[k] = ProcessInfo.processInfo.environment[k] }
        p.environment = env
        p.currentDirectoryURL = URL(fileURLWithPath: SK.dir("run"))
        p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        p.qualityOfService = .utility
        p.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                self?.running = false
                self?.plan.finished(updated: AccountUsage.fromClaudeCode()?.at ?? .distantPast > before)
            }
        }
        do { try p.run(); running = true } catch { plan.finished(updated: false); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { if p.isRunning { p.terminate() } }
    }
}

// MARK: - Today's totals across every session

/// Tokens, prompts and sessions since midnight (without the conversation Claude re-reads on every step,
/// which costs little and would drown out the rest), read from all Claude Code transcripts
/// (Terminal and the Claude app alike). Reads only the bytes added since the last pass.
final class TodayStats {
    struct Totals: Equatable { var tokens = 0; var output = 0; var prompts = 0; var sessions = 0 }

    private(set) var totals = Totals()
    private var lastRun = -1e9
    private var busy = false
    private let queue = DispatchQueue(label: "sidekick.todaystats", qos: .utility)

    // Only touched on `queue`.
    private var dayStart = Date.distantPast
    private var startISO = ""
    private var files: [String: FileTail] = [:]
    private var replies: [String: (tokens: Int, output: Int)] = [:]   // per API reply, deduped by message id
    private var prompts = Set<String>()
    private var sessionIds = Set<String>()
    private let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    func refresh(ifOlderThan age: Double) {
        let now = CACurrentMediaTime()
        guard !busy, now - lastRun >= age else { return }
        busy = true
        lastRun = now
        queue.async { [weak self] in
            guard let self else { return }
            let t = self.scan()
            DispatchQueue.main.async { self.totals = t; self.busy = false }
        }
    }

    private func scan() -> Totals {
        let start = Calendar.current.startOfDay(for: Date())
        if start != dayStart {   // a new day: start over
            dayStart = start
            startISO = iso.string(from: start)   // transcripts use the same UTC format, so strings compare in time order
            files = [:]; replies = [:]; prompts = []; sessionIds = []
        }
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        if let walk = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) {
            for case let url as URL in walk where url.pathExtension == "jsonl" {
                guard let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true,
                      let m = v.contentModificationDate, m >= start else { continue }
                read(url)
            }
        }
        var t = Totals()
        for r in replies.values { t.tokens &+= r.tokens; t.output &+= r.output }
        t.prompts = prompts.count
        t.sessions = sessionIds.count
        return t
    }

    private func read(_ url: URL) {
        var f = files[url.path] ?? FileTail()
        f.read(url.path) { apply($0) }
        files[url.path] = f
    }

    private func apply(_ line: Data) {
        guard let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let ts = o["timestamp"] as? String, ts >= startISO,
              let type = o["type"] as? String, let msg = o["message"] as? [String: Any] else { return }
        let sidechain = (o["isSidechain"] as? Bool) == true
        if type == "assistant" {
            guard let id = msg["id"] as? String, msg["model"] as? String != "<synthetic>",
                  let u = msg["usage"] as? [String: Any] else { return }
            let n = { (k: String) in min(1_000_000_000, max(0, (u[k] as? Int) ?? 0)) }   // a file can say anything; sums must not overflow
            let out = n("output_tokens")
            let all = n("input_tokens") + n("cache_creation_input_tokens") + out
            let prev = replies[id]
            replies[id] = (max(prev?.tokens ?? 0, all), max(prev?.output ?? 0, out))   // a reply can span several lines
            if !sidechain, let sid = o["sessionId"] as? String { sessionIds.insert(sid) }
        } else if type == "user", !sidechain, (o["isMeta"] as? Bool) != true, (o["isCompactSummary"] as? Bool) != true,
                  let uuid = o["uuid"] as? String, Self.isPrompt(msg["content"]) {
            prompts.insert(uuid)
        }
    }

    /// Something you typed, not a tool result, command output or interruption notice.
    private static func isPrompt(_ content: Any?) -> Bool {
        func typed(_ s: String) -> Bool {
            !(s.hasPrefix("<local-command") || s.hasPrefix("Caveat:") || s.hasPrefix("[Request interrupted")
              || s.hasPrefix("<task-notification") || s.hasPrefix("<system-reminder"))
        }
        if let s = content as? String { return typed(s) }
        guard let parts = content as? [[String: Any]], !parts.contains(where: { $0["type"] as? String == "tool_result" }) else { return false }
        return parts.contains { $0["type"] as? String == "text" && typed($0["text"] as? String ?? "") }
    }
}

// MARK: - The stats page

/// Swipe, or tap the arrow at the end, for what doesn't fit.
final class StatsView: NSView, NSGestureRecognizerDelegate {
    let model: StatusModel
    let today: TodayStats
    private var scroll: CGFloat = 0, overflow: CGFloat = 0, dragStart: CGFloat = 0, next: CGFloat = 0
    private(set) var more: CGRect?
    private(set) var shown: [String] = []   // labels you can see in full
    private var dragging = false
    private static let moreWidth: CGFloat = 34

    init(model: StatusModel, today: TodayStats) {
        self.model = model
        self.today = today
        super.init(frame: .zero)
        wantsLayer = true
        let tap = NSClickGestureRecognizer(target: self, action: #selector(tapped(_:)))
        let drag = NSPanGestureRecognizer(target: self, action: #selector(dragged(_:)))
        let hold = NSPressGestureRecognizer(target: self, action: #selector(held(_:)))
        hold.minimumPressDuration = 0.45
        for g in [tap, drag, hold] as [NSGestureRecognizer] { g.allowedTouchTypes = .direct; g.delegate = self; addGestureRecognizer(g) }
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    func gestureRecognizer(_ a: NSGestureRecognizer, shouldRecognizeSimultaneouslyWith b: NSGestureRecognizer) -> Bool { true }
    func toStart() { scroll = 0 }
    #if SK_TESTING
    func sample(_ x: CGFloat) { scroll = x; display() }
    /// Opens the picker and says which mascots it offers.
    func samplePicker() -> [String] { openPicker(); display(); return tiles.map(\.id) }
    #endif

    @objc private func tapped(_ g: NSClickGestureRecognizer) {
        let at = g.location(in: self)
        if isPicking {
            guard !dragging, !ignoreTap else { return }
            pickUntil = CACurrentMediaTime() + Self.pickerStays
            if at.x < Self.mascotWidth { picking = false }                                   // the mascot again: never mind
            else if let m = more, at.x >= m.minX - 6 { pickScroll = pickNext }
            else if let t = tiles.first(where: { $0.rect.insetBy(dx: -2, dy: -3).contains(at) }) {
                CodexPet.pick(t.id, petOnBar: model.scene().character == .codex)
                picking = false
            }
            display()
            return
        }
        guard !dragging, let m = more, at.x >= m.minX - 6 else { return }
        scroll = next
        display()
    }

    @objc private func dragged(_ g: NSPanGestureRecognizer) {
        if isPicking {
            if g.state == .began { dragStart = pickScroll; dragging = true }
            pickScroll = min(max(0, dragStart - g.translation(in: self).x), pickOverflow)
            pickUntil = CACurrentMediaTime() + Self.pickerStays
            display()
            if g.state == .ended || g.state == .cancelled {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.dragging = false }
            }
            return
        }
        if g.state == .began { dragStart = scroll; dragging = true }
        scroll = min(max(0, dragStart - g.translation(in: self).x), overflow)
        display()
        if g.state == .ended || g.state == .cancelled {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.dragging = false }
        }
    }

    // MARK: Picking a mascot
    // Hold the mascot on this page and the numbers make way for every mascot there is: "Auto" (each session shows its
    // own tool's), Claude, and the Codex pets on this Mac. A tap picks one. It closes by itself if you leave it alone.

    private static let mascotWidth: CGFloat = 54, pickerStays = 12.0
    private var picking = false, pickUntil = 0.0, pickScroll: CGFloat = 0, pickOverflow: CGFloat = 0, pickNext: CGFloat = 0
    private var ignoreTap = false
    private var pets: [CodexPetInfo] = []
    private var tiles: [(rect: CGRect, id: String)] = []
    private var isPicking: Bool { picking && CACurrentMediaTime() < pickUntil }
    /// Each pet's standing frame, by the path of its sheet. Made once, off the main thread, one sheet at a time.
    private static var stills: [String: PetSheet.Still] = [:], asked = Set<String>()
    private static let loading = DispatchQueue(label: "local.sidekick.pet-stills", qos: .userInitiated)

    @objc private func held(_ g: NSPressGestureRecognizer) {
        guard g.state == .began, g.location(in: self).x < Self.mascotWidth else { return }
        ignoreTap = true        // lifting the finger is not a tap on what just appeared
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.ignoreTap = false }
        if isPicking { picking = false } else { openPicker() }
        display()
    }

    private func openPicker() {
        picking = true; pickUntil = CACurrentMediaTime() + Self.pickerStays; pickScroll = 0
        pets = Array(CodexPets.found().prefix(40))
        for pet in pets where Self.asked.insert(pet.sheet.path).inserted {
            let url = pet.sheet
            Self.loading.async {
                let still = PetSheet.still(url)
                DispatchQueue.main.async { [weak self] in Self.stills[url.path] = still; self?.needsDisplay = true }
            }
        }
    }

    private func drawPicker(_ c: CGContext, from x0: CGFloat) {
        let mode = CodexPet.choice, ids = ["auto", "claude"] + pets.map(\.id)
        // Tiles as tall as the bar, so each mascot is the size it has when it stands on the bar.
        let w: CGFloat = 46, gap: CGFloat = 4, top: CGFloat = 0, h = bounds.height
        let length = CGFloat(ids.count) * (w + gap) - gap
        var room = bounds.maxX - 4 - x0
        if length > room { room -= Self.moreWidth + 6 }
        pickOverflow = max(0, length - room); pickScroll = min(pickScroll, pickOverflow)
        tiles = []
        c.saveGState()
        c.clip(to: CGRect(x: x0, y: bounds.minY, width: room, height: bounds.height))
        for (i, id) in ids.enumerated() {
            let r = CGRect(x: x0 - pickScroll + CGFloat(i) * (w + gap), y: top, width: w, height: h)
            guard r.maxX > x0, r.minX < x0 + room else { continue }
            // Lit: the setting. Outlined: under "Auto", the pet Codex's sessions get.
            let lit = id == mode, second = mode == "auto" && id == CodexPet.currentId
            let box = CGPath(roundedRect: r, cornerWidth: 6, cornerHeight: 6, transform: nil)
            c.setFillColor(CGColor(gray: 1, alpha: lit ? 0.30 : 0.10)); c.addPath(box); c.fillPath()
            if lit || second {
                c.setStrokeColor(CGColor(gray: 1, alpha: lit ? 0.85 : 0.45)); c.setLineWidth(1)
                c.addPath(CGPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 5.5, cornerHeight: 5.5, transform: nil)); c.strokePath()
            }
            c.saveGState()
            c.clip(to: r.insetBy(dx: 1, dy: 0))
            switch id {
            case "auto":
                let f = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
                DetailsRenderer.text("AUTO", f, NSColor(white: 1, alpha: 0.9), at: NSPoint(x: r.midX - DetailsRenderer.width("AUTO", f) / 2, y: r.midY - 8))
            case "claude":
                Renderer.draw(c, bounds: CGRect(x: r.midX - 23, y: r.minY, width: 46, height: h), scene: Scene(mood: .idle, t: 0, title: "", subtitle: ""), compact: true)
            default:
                if let s = pets.first(where: { $0.id == id }).flatMap({ Self.stills[$0.sheet.path] }) {
                    let k = min((h - 3) / CGFloat(s.bottom - s.top + 1), (w - 2) / CGFloat(PetSheet.cellWidth) * 1.8)
                    let size = CGSize(width: CGFloat(PetSheet.cellWidth) * k, height: CGFloat(PetSheet.cellHeight) * k)
                    c.interpolationQuality = .high
                    c.translateBy(x: r.midX - size.width / 2, y: r.maxY - 1.5 + CGFloat(PetSheet.cellHeight - 1 - s.bottom) * k)
                    c.scaleBy(x: 1, y: -1)
                    c.draw(s.image, in: CGRect(origin: .zero, size: size))
                } else {        // still being read, or unreadable
                    c.setFillColor(CGColor(gray: 1, alpha: 0.25)); c.fillEllipse(in: CGRect(x: r.midX - 2, y: r.midY - 2, width: 4, height: 4))
                }
            }
            c.restoreGState()
            tiles.append((r.intersection(CGRect(x: x0, y: 0, width: room, height: bounds.height)), id))
        }
        c.restoreGState()
        // The first tile cut off comes first on the next page; after the last, back to the start.
        pickNext = 0
        if pickScroll < pickOverflow - 0.5 {
            let cut = ids.indices.first { CGFloat($0) * (w + gap) + w - pickScroll > room + 1 } ?? 0
            pickNext = min(max(CGFloat(cut) * (w + gap), pickScroll + 1), pickOverflow)
        }
        guard pickOverflow > 0 else { more = nil; return }
        drawMore(c, forward: pickNext > 0)
    }

    private func drawMore(_ c: CGContext, forward: Bool) {
        let b = CGRect(x: bounds.maxX - 4 - Self.moreWidth, y: 4, width: Self.moreWidth, height: 22)
        more = b
        c.setFillColor(CGColor(gray: 1, alpha: 0.28))
        c.addPath(CGPath(roundedRect: b, cornerWidth: 6, cornerHeight: 6, transform: nil))
        c.fillPath()
        let label = forward ? "›" : "‹", f = NSFont.systemFont(ofSize: 16, weight: .bold)
        DetailsRenderer.text(label, f, .white, at: NSPoint(x: b.midX - DetailsRenderer.width(label, f) / 2, y: b.midY - 11))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        Renderer.draw(c, bounds: NSRect(x: 0, y: 0, width: 46, height: bounds.height), scene: model.scene(), compact: true)
        if isPicking { shown = []; drawPicker(c, from: bounds.minX + Self.mascotWidth); return }
        picking = false
        let (d, l) = model.detailInfo(), usage = model.accountUsage(), account = ClaudeAccount.current()
        let codex = model.focusCodexRollout()
        if codex != nil { CodexStats.shared.refresh(ifOlderThan: 5) }
        let x0 = bounds.minX + 54
        // Drawn on a row as long as it needs to be, of which this much shows.
        func row(_ room: CGFloat) -> ChipRow {
            c.saveGState()
            defer { c.restoreGState() }
            c.clip(to: CGRect(x: x0, y: bounds.minY, width: room, height: bounds.height))
            let b = CGRect(x: bounds.minX - scroll, y: bounds.minY, width: 4000, height: bounds.height)
            // A Codex session on the bar shows Codex's plan and numbers, a Claude session Claude's.
            if let path = codex { return StatsRenderer.drawCodex(c, bounds: b, stats: CodexStats.shared.snapshot, session: path) }
            return StatsRenderer.draw(c, bounds: b, account: account, usage: usage, details: d, limits: l, today: today.totals)
        }
        let room = bounds.maxX - 4 - x0 - Self.moreWidth - 6
        let r = row(room), starts = r.chips.map { $0.x + scroll - x0 }, length = r.x + scroll - x0
        overflow = max(0, length - room)
        if scroll > overflow { scroll = overflow; needsDisplay = true }
        shown = r.chips.filter { $0.x >= x0 - 1 && $0.end <= x0 + room + 1 }.map(\.label)
        // The first one cut off comes first on the next page; after the last, back to the start.
        next = 0
        if scroll < overflow - 0.5, let i = r.chips.firstIndex(where: { $0.end > x0 + room + 1 }) { next = min(max(starts[i], scroll + 1), overflow) }
        guard overflow > 0 else { more = nil; return }
        drawMore(c, forward: next > 0)
    }
}

/// A row of label-over-value "chips" with thin dividers, drawn left to right until the room runs out.
struct ChipRow {
    let c: CGContext
    let bounds: CGRect
    var x: CGFloat
    private var first = true
    private(set) var chips: [(label: String, x: CGFloat, end: CGFloat)] = []
    static let labelFont = NSFont.systemFont(ofSize: 9, weight: .semibold)
    static let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)

    init(_ c: CGContext, bounds: CGRect, x: CGFloat) { self.c = c; self.bounds = bounds; self.x = x }

    mutating func chip(_ label: String, _ value: String, gauge pct: Double? = nil, gaugeWidth: CGFloat = 32,
                       joined: Bool = false, dim: Bool = false) {
        let w = DetailsRenderer.width
        let room = bounds.maxX - 4 - x - (first ? 0 : joined ? 14 : 17)
        // Leave a chip out rather than cut its label off (long values may still truncate).
        guard room > (pct == nil ? max(24, min(w(value, Self.valueFont), 60)) : gaugeWidth + 6 + w(value, Self.valueFont)),
              room >= w(label, Self.labelFont) else { return }
        if joined && !first {
            x += 14
        } else if !first {
            c.setFillColor(CGColor(gray: 1, alpha: 0.15))
            c.fill(CGRect(x: x + 8, y: bounds.minY + 5, width: 1, height: bounds.height - 10))
            x += 17
        }
        first = false
        let vx = x + (pct == nil ? 0 : gaugeWidth + 6)
        DetailsRenderer.text(label, Self.labelFont, NSColor(white: 1, alpha: 0.45), at: NSPoint(x: x, y: bounds.minY + 1), maxWidth: room)
        if let pct { DetailsRenderer.gauge(c, x: x, y: bounds.minY + 18, pct: pct, width: gaugeWidth) }
        DetailsRenderer.text(value, Self.valueFont, NSColor(white: 1, alpha: dim ? 0.55 : 1),
                             at: NSPoint(x: vx, y: bounds.minY + 13), maxWidth: room - (vx - x))
        let from = x
        x += min(room, ceil(max(w(label, Self.labelFont), vx - x + w(value, Self.valueFont))))
        chips.append((label, from, x))
    }
}

enum StatsRenderer {
    static func draw(_ c: CGContext, bounds: CGRect, account a: ClaudeAccount?, usage u: AccountUsage?,
                     details d: SessionDetails?, limits l: Limits?, today t: TodayStats.Totals) -> ChipRow {
        var row = ChipRow(c, bounds: bounds, x: bounds.minX + 54)
        let w = DetailsRenderer.width

        // Who is logged in: follows you when you log out and in with another account.
        if let a {
            row.chip(a.plan.isEmpty ? "ACCOUNT" : "ACCOUNT · \(a.plan.uppercased())", a.name)
        } else {
            row.chip("ACCOUNT", "logged out", dim: true)
        }

        // Plan usage: account-wide, so shown even for Claude app sessions.
        if let u {
            func limit(_ name: String, _ used: Double, _ reset: Double?, joined: Bool) {
                let label = reset.map { "\(name) ↻\(DetailsRenderer.resetIn($0))" } ?? name, value = "\(SK.whole(used.rounded()))%"
                let bar = max(40, ceil(w(label, ChipRow.labelFont) - w(value, ChipRow.valueFont)) - 6)
                row.chip(label, value, gauge: used / 100, gaugeWidth: bar, joined: joined)
            }
            if let used = u.fiveHour { limit("5 HOURS", used, u.fiveReset, joined: false) }
            if let used = u.week { limit("WEEK", used, u.weekReset, joined: u.fiveHour != nil) }
            let age = Date().timeIntervalSince(u.at)
            if age > Limits.freshFor { row.chip("AS OF", ago(age), joined: true, dim: true) }
        } else {
            row.chip("PLAN USAGE", "not known yet", dim: true)
        }

        // The session the bar is about: how full its context is.
        if let d, d.contextTokens > 0 {
            if let limit = l?.contextLimit {
                row.chip("CONTEXT", "\(compactTokens(d.contextTokens))/\(compactTokens(limit))",
                         gauge: Double(d.contextTokens) / Double(limit))
            } else {
                row.chip("CONTEXT", compactTokens(d.contextTokens))
            }
        }

        // Today, every session.
        row.chip("TOKENS TODAY", compactTokens(t.tokens))
        row.chip("PROMPTS", "\(t.prompts)", joined: true)
        row.chip("SESSIONS", "\(t.sessions)", joined: true)
        return row
    }

    static func ago(_ s: Double) -> String {
        let m = SK.whole(s / 60)
        if m < 60 { return "\(m)m ago" }
        if m < 24 * 60 { return "\(m / 60)h ago" }
        return "\(m / 1440)d ago"
    }
}
