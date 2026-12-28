import Cocoa

/// One button per session, the one that needs you first. Tap: jump to it. Hold: its details. Swipe, or tap the +N button: see the rest.
final class SessionsPage: NSView, NSGestureRecognizerDelegate {
    let model: StatusModel
    var onTap: ((String) -> Void)?
    private var hits: [(CGRect, String)] = []
    private var scroll: CGFloat = 0, overflow: CGFloat = 0, dragStart: CGFloat = 0
    private var pressed: String?, pressedUntil = 0.0
    private var held: String?, heldUntil = 0.0
    private var ignoreTap = false

    init(model: StatusModel) {
        self.model = model
        super.init(frame: .zero)
        wantsLayer = true
        let tap = NSClickGestureRecognizer(target: self, action: #selector(tapped(_:)))
        let hold = NSPressGestureRecognizer(target: self, action: #selector(holding(_:)))
        hold.minimumPressDuration = 0.45
        let drag = NSPanGestureRecognizer(target: self, action: #selector(dragged(_:)))
        for g in [tap, hold, drag] as [NSGestureRecognizer] { g.allowedTouchTypes = .direct; g.delegate = self; addGestureRecognizer(g) }
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Otherwise the first of tap, hold and swipe to notice a finger can shut the others out.
    func gestureRecognizer(_ a: NSGestureRecognizer, shouldRecognizeSimultaneouslyWith b: NSGestureRecognizer) -> Bool {
        a is NSPanGestureRecognizer || b is NSPanGestureRecognizer
    }

    // The button after the row when not everything fits: "+4 ›", and "‹ Start" once you've reached the end.
    private static let moreWidth: CGFloat = 52
    private var more: CGRect?, moreAt: CGFloat = 0

    /// Back to the sessions that need you first.
    func toStart() { scroll = 0; held = nil }

    private func session(at p: NSPoint) -> String? { hits.last { $0.0.insetBy(dx: -3, dy: -3).contains(p) }?.1 }
    #if SK_TESTING
    func place(of sid: String) -> CGRect? { hits.first { $0.1 == sid }?.0 }
    #endif
    #if SK_TESTING
    /// Sessions you can see in full and tap right now.
    var shown: [String] {
        let end = more?.minX ?? bounds.maxX
        return hits.filter { $0.0.minX >= 54 && $0.0.maxX < end && $0.0.width > 30 && session(at: NSPoint(x: $0.0.midX, y: $0.0.midY)) == $0.1 }.map(\.1)
    }
    var moreButton: CGRect? { more }
    func sampleHold(_ sid: String) { held = sid; heldUntil = CACurrentMediaTime() + 15 }
    #endif
    private var showingDetails: Bool { held != nil && CACurrentMediaTime() < heldUntil }

    @objc private func tapped(_ g: NSClickGestureRecognizer) {
        if ignoreTap { return }
        if !showingDetails, let m = more, g.location(in: self).x >= m.minX - 3 {
            scroll = moreAt
            display()
            return
        }
        guard let sid = showingDetails ? held : session(at: g.location(in: self)) else { return }
        pressed = sid
        pressedUntil = CACurrentMediaTime() + 0.4
        display()
        onTap?(sid)
    }

    @objc private func holding(_ g: NSPressGestureRecognizer) {
        guard g.state == .began else { return }
        ignoreTap = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.ignoreTap = false }
        if showingDetails { held = nil; return }
        held = session(at: g.location(in: self))
        heldUntil = CACurrentMediaTime() + 15
    }

    @objc private func dragged(_ g: NSPanGestureRecognizer) {
        if g.state == .began { dragStart = scroll; held = nil; ignoreTap = true }   // lifting the finger isn't a tap
        if g.state == .ended || g.state == .cancelled {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.ignoreTap = false }
        }
        scroll = min(max(0, dragStart - g.translation(in: self).x), overflow)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        Renderer.draw(c, bounds: NSRect(x: 0, y: 0, width: 46, height: bounds.height), scene: model.scene(), compact: true)
        let chips = model.chips(), x0 = bounds.minX + 54
        if showingDetails, let sid = held, let chip = chips.first(where: { $0.sessionId == sid }) {
            hits = ChipsRenderer.draw(c, from: x0, to: x0 + 130, bounds: bounds, chips: [chip]).hits
            var b = bounds
            b.origin.x = (hits.first?.0.maxX ?? x0) + 12 - 54
            b.size.width = bounds.maxX - b.minX
            let (d, l) = model.detailInfo(for: sid)
            DetailsRenderer.draw(c, bounds: b, details: d, limits: l)
            return
        }
        guard !chips.isEmpty else {
            hits = []
            DetailsRenderer.text("No sessions yet. Start Claude Code or Codex, or send one a prompt", .systemFont(ofSize: 12), NSColor(white: 1, alpha: 0.6),
                                 at: NSPoint(x: x0, y: bounds.midY - 8))
            return
        }
        let level = min(1, max(0, (pressedUntil - CACurrentMediaTime()) / 0.25))
        var end = bounds.maxX - 4
        if ChipsRenderer.layout(chips, room: end - x0).overflow > 0 { end -= Self.moreWidth + 6 } else { more = nil }
        if end < bounds.maxX - 4 { drawMore(c, chips, from: x0, to: end) }
        let row = ChipsRenderer.draw(c, from: x0, to: end, bounds: bounds, chips: chips,
                                     pressed: pressed, pressLevel: level, scroll: scroll, slide: true)
        hits = row.hits
        overflow = row.overflow
        scroll = min(scroll, overflow)
    }

    private func drawMore(_ c: CGContext, _ chips: [Chip], from x0: CGFloat, to end: CGFloat) {
        let room = end - x0, (widths, over) = ChipsRenderer.layout(chips, room: room), at = min(scroll, over)
        var x: CGFloat = 0, hidden = 0, next: CGFloat?
        for w in widths {
            if x + w - at > room + 0.5 { hidden += 1; if next == nil { next = x } }
            x += w + ChipsRenderer.between
        }
        moreAt = next.map { min(max($0, at + 1), over) } ?? 0   // the first one cut off comes first; after the last, the start
        let r = CGRect(x: end + 6, y: ChipsRenderer.top(bounds), width: Self.moreWidth, height: 22)
        more = r
        c.setFillColor(CGColor(gray: 1, alpha: 0.28))
        c.addPath(CGPath(roundedRect: r, cornerWidth: 6, cornerHeight: 6, transform: nil))
        c.fillPath()
        let label = hidden > 0 ? "+\(hidden) ›" : "‹ Start", f = NSFont.systemFont(ofSize: 12, weight: .semibold)
        DetailsRenderer.text(label, f, .white, at: NSPoint(x: r.midX - DetailsRenderer.width(label, f) / 2, y: r.midY - 8))
    }
}
