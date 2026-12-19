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
}
