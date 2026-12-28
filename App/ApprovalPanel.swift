import Cocoa

// The approval window: shows exactly what Claude wants to do, in full, with Allow once and Deny.
// It doesn't take the keyboard, so something you are typing can't answer it by accident. The one
// exception is after you click "Deny with reason…", and then typing can only ever deny.
// Speaking fills in the reason box and does nothing else: you still send it yourself.

final class ApprovalPanel: NSObject, NSTextFieldDelegate {
    private let panel: ApprovalWindow
    private let title = NSTextField(labelWithString: ""), folder = NSTextField(labelWithString: "")
    private let warning = NSTextField(wrappingLabelWithString: "")
    private let text = NSTextView()
    private let scroll = NSScrollView()
    private let allow = PanelButton(title: "", target: nil, action: nil)
    private let deny = PanelButton(title: "Deny", target: nil, action: nil)
    private let open = PanelButton(title: "Open session", target: nil, action: nil)
    private let why = PanelButton(title: "Deny with reason…", target: nil, action: nil)
    private let back = PanelButton(title: "Back", target: nil, action: nil)
    private let reason = NSTextField(string: "")
    private let speak = PanelButton(title: "Speak", target: nil, action: nil)
    private let hint = NSTextField(labelWithString: "")
    private let dictation: Dictation
    private var typed = ""   // what was in the box before you spoke
    private(set) var writing = false   // the reason box is open
    private(set) var current: Approval?
    private var armed = false        // a risky request needs a second click
    private var long = false         // more text than the box shows at once: also a second click
    private var readyAt = 0.0
    /// The request, yes or no, and your reason for a no (empty without one).
    var onAnswer: ((Approval, Bool, String) -> Void)?
    var onOpen: ((Approval) -> Void)?

    init(dictation: Dictation = Dictation()) {
        self.dictation = dictation
        panel = ApprovalWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 300),
                            styleMask: [.titled, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
        super.init()
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.appearance = NSAppearance(named: .darkAqua)
        title.font = .systemFont(ofSize: 14, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail
        folder.font = .systemFont(ofSize: 11)
        folder.textColor = .secondaryLabelColor
        folder.lineBreakMode = .byTruncatingMiddle
        warning.font = .systemFont(ofSize: 12, weight: .semibold)
        warning.textColor = NSColor(srgbRed: 1, green: 0.62, blue: 0.35, alpha: 1)
        text.isEditable = false
        text.isSelectable = false
        text.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        text.textContainerInset = NSSize(width: 6, height: 8)
        text.backgroundColor = NSColor(white: 0, alpha: 0.35)
        text.autoresizingMask = [.width]
        text.isVerticallyResizable = true
        text.baseWritingDirection = .leftToRight     // a command reads from the left, whatever letters it holds
        text.textContainer?.widthTracksTextView = true
        scroll.documentView = text
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = false
        for (b, s) in [(allow, #selector(tapAllow)), (deny, #selector(tapDeny)), (open, #selector(tapOpen)),
                       (why, #selector(tapWhy)), (back, #selector(tapBack)), (speak, #selector(tapSpeak))] {
            b.target = self; b.action = s; b.bezelStyle = .rounded; b.controlSize = .large
        }
        reason.placeholderString = "What should Claude do instead?"
        reason.font = .systemFont(ofSize: 13)
        reason.delegate = self
        reason.usesSingleLineMode = false
        reason.cell?.wraps = true
        reason.cell?.isScrollable = false
        reason.isHidden = true
        back.isHidden = true
        speak.isHidden = true
        speak.imagePosition = .imageLeading
        hint.font = .systemFont(ofSize: 11)
        hint.lineBreakMode = .byTruncatingTail
        hint.isHidden = true
        dictation.onText = { [weak self] in self?.heard($0) }
        dictation.onState = { [weak self] _ in self?.showDictation() }
        showDictation()
        let buttons = NSStackView(views: [open, back, speak, NSView(), why, deny, allow])
        let stack = NSStackView(views: [title, folder, warning, scroll, reason, hint, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 18, left: 18, bottom: 16, right: 18)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let root = NSView()
        root.addSubview(stack)
        panel.contentView = root
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor), stack.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor), stack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            root.widthAnchor.constraint(equalToConstant: 520), scroll.heightAnchor.constraint(equalToConstant: 170),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -36),
            buttons.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -36),
            reason.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -36), reason.heightAnchor.constraint(equalToConstant: 72),
            hint.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -36),
            title.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor, constant: -36),
            folder.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor, constant: -36),
            warning.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor, constant: -36),
        ])
    }

    var view: NSView { panel.contentView! }

    func fill(_ a: Approval, session: String, count: Int) {
        let isNew = a.id != current?.id
        current = a
        // The count comes first: a long session name is cut off at the end, and must not take it along.
        title.stringValue = (count > 1 ? "(1 of \(count))  " : "") + "\(Self.ask(a.tool)) · \(Request.visible(String(session.prefix(60)), keepLines: false))"
        folder.stringValue = Request.visible(a.cwd, keepLines: false)
        reason.placeholderString = "What should \(a.who) do instead?"
        guard isNew else { return }
        stopWriting()   // a reason written for one request is never sent with another
        armed = false
        show(a.text)
        // Text that runs below the box could keep its worst part out of sight. It gets a warning, and a second click.
        view.layoutSubtreeIfNeeded()
        if let lm = text.layoutManager, let tc = text.textContainer {
            lm.ensureLayout(for: tc)
            long = lm.usedRect(for: tc).height + 2 * text.textContainerInset.height > scroll.contentSize.height + 1
        } else { long = true }
        let warnings = a.risks + (long ? ["Longer than this box: scroll to read all of it"] : [])
        warning.stringValue = "⚠ " + warnings.joined(separator: " · ")
        warning.isHidden = warnings.isEmpty
        text.scrollToBeginningOfDocument(nil)
        allow.title = "Allow once"
        // A moment before the buttons work, so a click meant for something else doesn't land on a new request.
        readyAt = CACurrentMediaTime() + 0.7
        for b in [allow, deny, why] { b.isEnabled = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            guard let self, self.current?.id == a.id else { return }
            for b in [self.allow, self.deny, self.why] { b.isEnabled = true }
        }
    }

    /// The request's own text in plain type, Sidekick's headings in another face and colour.
    private func show(_ t: RequestText) {
        let fromLeft = NSMutableParagraphStyle()
        fromLeft.baseWritingDirection = .leftToRight        // every line starts at the left, whatever letters it begins with
        fromLeft.alignment = .left
        let s = NSMutableAttributedString(string: t.full, attributes: [.font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
                                                                      .foregroundColor: NSColor.labelColor, .paragraphStyle: fromLeft])
        let length = (t.full as NSString).length
        for h in t.headings where h.lowerBound >= 0 && h.upperBound <= length && h.lowerBound < h.upperBound {
            s.addAttributes([.font: NSFont.systemFont(ofSize: 11, weight: .bold), .foregroundColor: NSColor.systemTeal],
                            range: NSRange(location: h.lowerBound, length: h.count))
        }
        text.textStorage?.setAttributedString(s)
    }

    func show() {
        guard current != nil else { return }
        panel.layoutIfNeeded()
        panel.setContentSize(view.fittingSize)
        if !panel.isVisible, let s = NSScreen.main {
            panel.setFrameOrigin(NSPoint(x: s.visibleFrame.midX - panel.frame.width / 2, y: s.visibleFrame.maxY - panel.frame.height - 60))
        }
        panel.orderFrontRegardless()
    }

    /// You tapped Review on the Touch Bar. The window is usually open already, so make it obvious: a pulsing
    /// orange edge and a small hop.
    private(set) var flashes = 0
    func flash() {
        guard panel.isVisible else { return }
        flashes += 1
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        layer.borderColor = NSColor.systemOrange.cgColor
        layer.cornerRadius = 10
        let edge = CABasicAnimation(keyPath: "borderWidth")
        edge.fromValue = 0; edge.toValue = 5
        edge.duration = 0.22; edge.autoreverses = true; edge.repeatCount = 4
        layer.add(edge, forKey: "edge")
        let hop = CAKeyframeAnimation(keyPath: "transform.translation.y")
        hop.values = [0, 10, 0, 5, 0]; hop.duration = 0.45
        layer.add(hop, forKey: "hop")
    }

    func hide() { current = nil; stopWriting(); panel.orderOut(nil) }

    // MARK: Deny with a reason

    @objc private func tapWhy() {
        guard current != nil, CACurrentMediaTime() >= readyAt else { return }
        writing = true
        showButtons()
        panel.takesKeys = true
        if panel.isVisible { panel.makeKeyAndOrderFront(nil) }
        panel.makeFirstResponder(reason)
    }

    @objc private func tapBack() { stopWriting() }

    private func stopWriting() {
        dictation.cancel()   // first, so nothing said can arrive later
        guard writing else { return }
        writing = false
        setReason("")
        panel.makeFirstResponder(nil)
        panel.takesKeys = false
        showButtons()
        // Hands the keyboard back to the app you were in.
        if panel.isKeyWindow { panel.orderOut(nil); if current != nil { panel.orderFrontRegardless() } }
    }

    private func showButtons() {
        reason.isHidden = !writing
        for v in [back, speak, hint] { v.isHidden = !writing }
        for b in [open, why, allow] { b.isHidden = writing }
        deny.title = writing ? "Deny and send" : "Deny"
        armed = false
        allow.title = "Allow once"
        guard panel.isVisible else { return }
        let top = panel.frame.maxY
        panel.layoutIfNeeded()
        panel.setContentSize(view.fittingSize)
        panel.setFrameOrigin(NSPoint(x: panel.frame.minX, y: top - panel.frame.height))   // grows downwards
    }

    // MARK: Speaking the reason

    @objc private func tapSpeak() {
        guard writing else { return }
        if dictation.isOn { dictation.finish(); return }
        dictation.cancel()
        typed = reason.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        dictation.start()
    }

    private func heard(_ s: String) {
        guard writing else { return }
        setReason(typed.isEmpty ? s : typed + " " + s)
    }

    private func setReason(_ s: String) {
        guard let e = reason.currentEditor() else { reason.stringValue = s; return }
        e.string = s
        e.selectedRange = NSRange(location: (s as NSString).length, length: 0)
        e.scrollRangeToVisible(e.selectedRange)
    }

    /// Typing takes over from speaking, so the two never fight over the box.
    func controlTextDidChange(_ n: Notification) { dictation.cancel() }

    private func showDictation() {
        let on = dictation.isOn
        speak.title = on ? "Stop" : "Speak"
        speak.image = NSImage(systemSymbolName: on ? "stop.fill" : "mic.fill", accessibilityDescription: nil)
        speak.contentTintColor = on ? .systemRed : nil
        switch dictation.state {
        case .off: hint.stringValue = "Return sends · Esc goes back"
        case .starting: hint.stringValue = "Starting…"
        case .listening: hint.stringValue = "● Listening, on this Mac only. Check the words before you send"
        case .problem(let why): hint.stringValue = why
        }
        hint.toolTip = hint.stringValue
        if case .problem = dictation.state { hint.textColor = warning.textColor } else { hint.textColor = on ? .systemRed : .secondaryLabelColor }
    }

    /// In the reason box: Return sends the no, Esc goes back. Option-Return starts a new line.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)): tapDeny(); return true
        case #selector(NSResponder.cancelOperation(_:)): tapBack(); return true
        default: return false
        }
    }

    static func ask(_ tool: String) -> String {
        switch tool {
        case "Bash": return "Run this command?"
        case "Write": return "Write this file?"
        case "Edit", "MultiEdit", "NotebookEdit": return "Edit this file?"
        case "apply_patch": return "Change these files?"
        case "Read": return "Read this file?"
        case "WebFetch": return "Open this page?"
        case "WebSearch": return "Search the web?"
        default: return "Use \(Request.visible(tool, keepLines: false))?"
        }
    }

    @objc private func tapAllow() {
        guard !writing, let a = current, CACurrentMediaTime() >= readyAt else { return }
        if !a.risks.isEmpty || long, !armed {
            armed = true
            allow.title = "Yes, allow it"
            readyAt = CACurrentMediaTime() + 0.5   // a double-click isn't two decisions
            return
        }
        onAnswer?(a, true, "")
    }
    @objc private func tapDeny() {
        guard let a = current, CACurrentMediaTime() >= readyAt else { return }
        let why = writing ? reason.stringValue : ""
        dictation.cancel()
        onAnswer?(a, false, why)
    }
    @objc private func tapOpen() { if let a = current { onOpen?(a) } }
}

final class ApprovalWindow: NSPanel {
    var takesKeys = false
    override var canBecomeKey: Bool { takesKeys }
    override var canBecomeMain: Bool { false }

    /// The app has no Edit menu, so the usual shortcuts are passed on here.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let keys = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if takesKeys, keys == .command, let c = event.charactersIgnoringModifiers,
           let s = ["x": "cut:", "c": "copy:", "v": "paste:", "a": "selectAll:", "z": "undo:"][c],
           NSApp.sendAction(Selector((s)), to: nil, from: self) { return true }
        return super.performKeyEquivalent(with: event)
    }
}

#if SK_TESTING
extension ApprovalPanel {
    /// Opens the reason box with some text in it, for a picture.
    func sampleReason(_ s: String) { tapWhy(); dictation.set(.listening); setReason(s) }

    /// Presses the real buttons, with nothing on screen. Returns what went wrong.
    static func selfTest() -> [String] {
        var bad: [String] = [], got: [(String, Bool, String)] = []
        func check(_ ok: Bool, _ what: String) { if !ok { bad.append(what) } }
        final class Fake: Dictation {
            override func start() { set(.listening) }
            override func finish() { set(.off) }
            override func cancel() { set(.off) }
        }
        let mic = Fake(), p = ApprovalPanel(dictation: mic)
        /// Waits out the moment in which the buttons don't work yet. On a busy Mac that moment can end late, so it waits for the buttons themselves.
        func ready() {
            let giveUp = Date().addingTimeInterval(10)
            RunLoop.main.run(until: Date().addingTimeInterval(0.75))
            while !p.why.isEnabled, Date() < giveUp { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        }
        p.onAnswer = { got.append(($0.id, $1, $2)) }
        let a = Approval.sample(tool: "Bash", input: ["command": "ls"], sid: "a"), b = Approval.sample(tool: "Bash", input: ["command": "rm -rf x"], sid: "b")
        p.fill(a, session: "a", count: 1)
        p.tapWhy(); p.tapDeny(); p.tapAllow()
        check(got.isEmpty && !p.writing, "nothing works in the first moment")
        ready()
        check(!p.panel.canBecomeKey, "doesn't take the keyboard by itself")
        p.why.performClick(nil)
        check(p.writing && p.panel.canBecomeKey && !p.reason.isHidden && p.allow.isHidden, "reason box opens, Allow is gone")
        p.tapAllow(); check(got.isEmpty, "can't allow while writing")
        p.reason.stringValue = "half a thought"
        p.fill(a, session: "a", count: 2)
        check(p.writing && p.reason.stringValue == "half a thought", "another request arriving doesn't disturb your typing")
        p.fill(b, session: "b", count: 1)
        check(!p.writing && !p.panel.canBecomeKey && p.reason.stringValue.isEmpty, "the request ended: text and keyboard are let go")
        ready()
        _ = p.control(p.reason, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:)))
        check(got.count == 1 && got[0].0 == b.id && !got[0].1 && got[0].2.isEmpty, "Return never allows, and old text isn't sent")
        got = []
        p.why.performClick(nil); p.reason.stringValue = "use trash"
        _ = p.control(p.reason, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:)))
        check(got.count == 1 && got[0] == (b.id, false, "use trash"), "the reason is sent with its own request")
        p.back.performClick(nil)
        check(!p.writing && !p.panel.canBecomeKey && !p.allow.isHidden, "Back returns to the buttons")
        got = []
        p.allow.performClick(nil); check(got.isEmpty, "risky: first click only asks again")
        ready(); p.why.performClick(nil); check(p.writing, "can still give a reason after the first click"); p.back.performClick(nil)
        p.allow.performClick(nil); check(got.isEmpty, "going back starts the two clicks over")
        // speaking
        got = []; ready()
        p.tapSpeak(); check(!mic.isOn, "the microphone can't start outside the reason box")
        p.why.performClick(nil); check(!mic.isOn, "opening the box doesn't start the microphone")
        p.setReason("Please"); p.speak.performClick(nil); check(mic.isOn && p.speak.title == "Stop", "Speak starts listening")
        mic.onText?("use"); mic.onText?("use the trash"); check(p.reason.stringValue == "Please use the trash", "speech is added to what you typed: " + p.reason.stringValue)
        mic.onText?("yes allow it send"); check(got.isEmpty && p.writing, "spoken words never answer anything")
        p.speak.performClick(nil); check(!mic.isOn && p.writing, "Stop only stops listening")
        mic.onText?("use the trash."); check(p.reason.stringValue == "Please use the trash.", "last words still arrive after Stop")
        p.speak.performClick(nil); mic.onText?("now"); check(p.reason.stringValue == "Please use the trash. now", "speaking again adds more")
        p.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification)); check(!mic.isOn, "typing stops the microphone")
        p.speak.performClick(nil); p.tapBack(); check(!mic.isOn, "Back stops the microphone")
        mic.onText?("late"); check(p.reason.stringValue.isEmpty, "nothing is written after the box closes")
        p.why.performClick(nil); p.speak.performClick(nil); p.fill(a, session: "a", count: 1); check(!mic.isOn && !p.writing, "the request ended: microphone off")
        ready(); p.why.performClick(nil); p.speak.performClick(nil); p.hide(); check(!mic.isOn, "window closed: microphone off")
        p.fill(b, session: "b", count: 1); ready(); p.why.performClick(nil); p.speak.performClick(nil); mic.onText?("stop"); p.deny.performClick(nil)
        check(!mic.isOn && got.count == 1 && got[0] == (b.id, false, "stop"), "sending stops the microphone and sends what you saw")
        // text that doesn't fit in the box
        let tall = Approval.sample(tool: "Write", input: ["file_path": "/a", "content": String(repeating: "line\n", count: 60) + "rm -rf ~"], sid: "c")
        got = []; p.fill(tall, session: "c", count: 1); ready()
        p.allow.performClick(nil); check(got.isEmpty && !p.warning.isHidden && p.warning.stringValue.contains("scroll"), "longer than the box: a warning, and the first click only asks again")
        ready(); p.allow.performClick(nil); check(got.count == 1 && got[0].1, "longer than the box: the second click allows")
        got = []; p.fill(a, session: "a", count: 1); ready(); p.allow.performClick(nil)
        check(got.count == 1 && got[0].1 && p.warning.isHidden, "a short safe request takes one click, with no warning")
        p.fill(a, session: String(repeating: "long name ", count: 30), count: 3)
        check(p.title.stringValue.hasPrefix("(1 of 3)") && p.title.stringValue.count < 120, "the count of waiting requests comes before a long session name")
        return bad
    }
}
#endif

final class PanelButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
