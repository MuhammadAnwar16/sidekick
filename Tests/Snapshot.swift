import Cocoa
/// Draws each page and the approval window into PNG files, without putting anything on screen.
func snapshot(to dir: String) {
    let model = StatusModel()
    func save(_ v: NSView, _ name: String) {
        v.layoutSubtreeIfNeeded()
        guard let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: r)
        let img = NSImage(size: v.bounds.size, flipped: false) { b in NSColor(white: name.hasPrefix("window") ? 0.16 : 0, alpha: 1).setFill(); b.fill(); r.draw(in: b, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil); return true }
        let out = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(v.bounds.width * 2), pixelsHigh: Int(v.bounds.height * 2), bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        let g = NSGraphicsContext(bitmapImageRep: out)!
        NSGraphicsContext.current = g
        g.cgContext.scaleBy(x: 2, y: 2)
        img.draw(in: v.bounds)
        NSGraphicsContext.restoreGraphicsState()
        try? out.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + "/" + name + ".png"))
    }
    let size = NSRect(x: 0, y: 0, width: MascotView.fullWidth, height: 30)
    model.tick()
    let sessions = SessionsPage(model: model); sessions.frame = size; save(sessions, "sessions")
    let today = TodayStats(); today.refresh(ifOlderThan: 0)
    let end = Date().addingTimeInterval(20)
    while today.totals.tokens == 0, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
    let stats = StatsView(model: model, today: today); stats.frame = size; save(stats, "stats")
    stats.sample(310); save(stats, "stats-2")
    print("today", today.totals)
    func request(_ tool: String, _ input: [String: Any]) -> Approval { .sample(tool: tool, input: input, sid: model.sessions.first?.id ?? "a") }
    let status = MascotView(model: model, compact: false); status.frame = size
    for (n, a) in [("safe", request("Bash", ["command": "npm test"])),
                   ("medium", request("Bash", ["command": "touch ~/test.txt && ls -l ~/test.txt"])),
                   ("risky", request("Bash", ["command": "git push --force origin main && rm -rf ./dist", "description": "Publish the build"]))] {
        model.approvals = [a]; model.tick()
        save(status, "touchbar-" + n)
        let p = ApprovalPanel(); p.fill(a, session: "login bug", count: 2)
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))   // until the buttons are enabled
        p.view.setFrameSize(p.view.fittingSize); save(p.view, "window-" + n)
        p.sampleReason("Don't force push. Open a pull request instead, and leave dist alone.")
        p.view.setFrameSize(p.view.fittingSize); save(p.view, "window-reason-" + n)
    }
    // A Codex request: a change to two files, as Codex writes it.
    let patch = "*** Begin Patch\n*** Update File: src/parser.swift\n@@\n func read(_ line: String) throws -> Entry? {\n-    return nil\n+    return try parse(line)\n }\n"
              + "*** Add File: Tests/ParserTests.swift\n+import XCTest\n+@testable import Shop\n*** End Patch\n"
    let codex = Approval.sample(tool: "apply_patch", input: ["command": patch], sid: model.sessions.first?.id ?? "a", agent: "codex")
    let p = ApprovalPanel(); p.fill(codex, session: "parser", count: 1)
    RunLoop.main.run(until: Date().addingTimeInterval(0.8))
    p.view.setFrameSize(p.view.fittingSize); save(p.view, "window-codex")
}

/// Draws every Codex pet found under CODEX_HOME in every state, as Sidekick shows it: one PNG per animation, its frames
/// stacked top to bottom, 25 a second. For looking at the pets before they go on a Touch Bar: build/t/app --mascots DIR
func mascotSheets(to dir: String) {
    let w = 300, h = 30, k = 3, fps = 25.0
    func sheet(_ name: String, seconds: Double, _ make: (Double) -> Scene) {
        let n = Int((seconds * fps).rounded())
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w * k, pixelsHigh: h * k * n, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let c = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
        c.translateBy(x: 0, y: CGFloat(h * k * n)); c.scaleBy(x: CGFloat(k), y: -CGFloat(k))      // flipped, like the views
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
        for i in 0..<n {
            var sc = make(Double(i) / fps + 0.001); sc.character = .codex
            let r = CGRect(x: 0, y: i * h, width: w, height: h)
            c.setFillColor(.black); c.fill(r)
            Renderer.draw(c, bounds: r, scene: sc, compact: false)
        }
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        print(name, n)
    }
    for pet in CodexPets.found() {
        guard CodexPet.use(pet) else { print("can't read", pet.sheet.path); continue }
        let id = pet.id.replacingOccurrences(of: ":", with: "-")
        sheet(id + "-ready", seconds: 8) { Scene(mood: .idle, t: $0, title: "Ready", subtitle: "Waiting for your prompt") }                       // two waves, then the calm loop
        sheet(id + "-arrives", seconds: 3) { var s = Scene(mood: .idle, t: $0 + 60, title: "Ready", subtitle: "Waiting for your prompt"); s.petAge = $0; return s }   // walks in and waves
        sheet(id + "-stroll", seconds: 3.2) { Scene(mood: .idle, t: $0 + 1.4 + 39.6, title: "Ready", subtitle: "Waiting for your prompt") }      // a few steps left and back
        sheet(id + "-error", seconds: 1.3) { var s = Scene(mood: .waiting, t: $0, title: "Needs you", subtitle: "Stopped by an error"); s.trouble = true; return s }
        sheet(id + "-needs-you", seconds: 1.01) { Scene(mood: .waiting, t: $0, title: "Needs you", subtitle: "Waiting for your answer") }
        sheet(id + "-working", seconds: 0.82) { var s = Scene(mood: .working, t: $0, title: "Working", subtitle: "Running a command"); s.activity = .command; return s }
        sheet(id + "-done", seconds: 6) { Scene(mood: .done, t: $0, title: "Done!", subtitle: "All finished") }
    }
    if let codex = CodexPets.found().first, CodexPet.use(codex) { codexStatsPicture(to: dir) }
}

/// Every mascot Sidekick can show, side by side with its name: Claude's, then each Codex pet found under CODEX_HOME.
/// For the README: build/t/app --gallery DIR
func mascotGallery(to dir: String) {
    let pets = CodexPets.found()
    let tile = CGSize(width: 66, height: 47), k = 4, n = pets.count + 1
    let w = Int(tile.width) * n, h = Int(tile.height)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w * k, pixelsHigh: h * k, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let c = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    c.translateBy(x: 0, y: CGFloat(h * k)); c.scaleBy(x: CGFloat(k), y: -CGFloat(k))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
    c.setFillColor(.black); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
    let font = NSFont.systemFont(ofSize: 8.5, weight: .medium)
    func draw(_ i: Int, _ name: String, _ character: Character) {
        let x = CGFloat(i) * tile.width
        var sc = Scene(mood: .idle, t: 0.001, title: "", subtitle: ""); sc.character = character
        sc.night = character == .codex       // a pet holds still at night: its first standing frame, not its wave
        Renderer.draw(c, bounds: CGRect(x: x + (tile.width - 46) / 2, y: 2, width: 46, height: 30), scene: sc, compact: true)
        DetailsRenderer.text(name, font, NSColor(white: 1, alpha: 0.75), at: NSPoint(x: x + (tile.width - DetailsRenderer.width(name, font)) / 2, y: 33))
    }
    draw(0, "Claude", .claude)
    for (i, pet) in pets.enumerated() where CodexPet.use(pet) { draw(i + 1, pet.name, .codex) }
    NSGraphicsContext.restoreGraphicsState()
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + "/mascots.png"))
    print("gallery", ["Claude"] + pets.map(\.name))
}

/// The Stats row for a Codex session, drawn from the session files under CODEX_HOME. Called by --mascots.
func codexStatsPicture(to dir: String) {
    var s = CodexStats.Snapshot(), newest = "", last = ""
    let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let day = iso.string(from: Calendar.current.startOfDay(for: Date()))
    let walk = FileManager.default.enumerator(at: CodexPets.home.appendingPathComponent("sessions"), includingPropertiesForKeys: nil)
    while let url = walk?.nextObject() as? URL {
        guard url.pathExtension == "jsonl", let data = try? Data(contentsOf: url) else { continue }
        var r = CodexRollout()
        for line in data.split(separator: 10) { r.apply(line, dayStart: day) }
        s.sessions[url.path] = r; last = url.path
        s.today.tokens += r.tokensToday; s.today.prompts += r.promptsToday; if r.activeToday { s.today.sessions += 1 }
        if r.limitsAt > newest { newest = r.limitsAt; s.plan = r.plan; s.limits = r.limits }
    }
    s.limitsAt = iso.date(from: newest)
    let w = 700, h = 30, k = 3
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w * k, pixelsHigh: h * k, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let c = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    c.translateBy(x: 0, y: CGFloat(h * k)); c.scaleBy(x: CGFloat(k), y: -CGFloat(k))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
    let b = CGRect(x: 0, y: 0, width: w, height: h)
    c.setFillColor(.black); c.fill(b)
    var sc = Scene(mood: .idle, t: 0, title: "", subtitle: ""); sc.character = .codex; sc.night = true     // standing still
    Renderer.draw(c, bounds: CGRect(x: 0, y: 0, width: 46, height: h), scene: sc, compact: true)
    _ = StatsRenderer.drawCodex(c, bounds: b, stats: s, session: last)
    NSGraphicsContext.restoreGraphicsState()
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + "/codex-stats.png"))
    print("stats", s.plan, s.limits, s.today)
}
