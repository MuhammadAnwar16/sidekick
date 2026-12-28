import Cocoa

// MARK: - The Claude desktop app's own files (read only)
//
// ~/Library/Application Support/Claude/claude-code-sessions/<account>/<org>/local_<id>.json
//   one record per chat in the Code tab: its title, model and the Claude Code session id it runs.
// ~/Library/Application Support/Claude/plan-usage-history.json
//   plan usage the app saw ({"samples": [{"t": ms, "u": {"fh": 5-hour %, "sd": weekly %}}]}).
// claude://code/continue?session=local_<id> opens that chat in the app.

enum DesktopApp {
    struct Chat { var localId: String; var title: String; var model: String; var archived: Bool }

    static let support = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Claude")
    private static var byCli: [String: Chat] = [:]
    private static var parsed: [String: (Date, [String], Chat)] = [:]   // file -> (mtime, cli ids, chat)
    private static var lastScan = -1e9

    /// The desktop chat running this Claude Code session, if it is one.
    static func chat(forCli id: String) -> Chat? {
        scanIfNeeded()
        return byCli[id]
    }

    private static func scanIfNeeded() {
        let now = CACurrentMediaTime()
        guard now - lastScan > 3 else { return }
        lastScan = now
        let fm = FileManager.default
        let root = support.appendingPathComponent("claude-code-sessions")
        var seen = Set<String>()
        for a in (try? fm.contentsOfDirectory(atPath: root.path)) ?? [] {
            for o in (try? fm.contentsOfDirectory(atPath: root.appendingPathComponent(a).path)) ?? [] {
                let dir = root.appendingPathComponent(a).appendingPathComponent(o)
                for f in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where f.hasPrefix("local_") && f.hasSuffix(".json") {
                    let path = dir.appendingPathComponent(f).path
                    seen.insert(path)
                    guard let m = (try? fm.attributesOfItem(atPath: path))?[.modificationDate] as? Date else { continue }
                    if let p = parsed[path], p.0 == m { continue }
                    guard let data = SK.file(path, max: 8 << 20),
                          let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                          let local = j["sessionId"] as? String else { continue }
                    let ids = ["cliSessionId", "lastAssistantCliSessionId"].compactMap { j[$0] as? String }.filter { !$0.isEmpty }
                    let chat = Chat(localId: local, title: SK.label(j["title"] as? String ?? ""),
                                    model: SK.label(j["model"] as? String ?? "", max: 60), archived: j["isArchived"] as? Bool ?? false)
                    parsed[path] = (m, ids, chat)
                }
            }
        }
        parsed = parsed.filter { seen.contains($0.key) }
        var map: [String: Chat] = [:]
        for (_, ids, chat) in parsed.values { for id in ids { map[id] = chat } }
        byCli = map
    }

    /// Opens that chat in the Claude app.
    static func open(_ chat: Chat) {
        guard chat.localId.range(of: "\\Alocal_[A-Za-z0-9-]{1,64}\\z", options: .regularExpression) != nil,
              let url = URL(string: "claude://code/continue?session=\(chat.localId)") else { return }
        NSWorkspace.shared.open(url)
    }

    /// The newest plan usage sample the Claude app saved (it saves one at most every few minutes,
    /// whenever it checks your usage). No reset times are stored there.
    static func planUsage() -> AccountUsage? {
        let url = support.appendingPathComponent("plan-usage-history.json")
        guard let data = SK.file(url.path, max: 16 << 20),
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let samples = j["samples"] as? [[String: Any]], let last = samples.last,
              let t = SK.sane((last["t"] as? NSNumber)?.doubleValue, max: 1e14), let u = last["u"] as? [String: Any] else { return nil }
        var a = AccountUsage(at: Date(timeIntervalSince1970: t / 1000))
        a.fiveHour = SK.sane((u["fh"] as? NSNumber)?.doubleValue, max: 1000)
        a.week = SK.sane((u["sd"] as? NSNumber)?.doubleValue, max: 1000)
        a.fromDesktop = true
        return (a.fiveHour == nil && a.week == nil) ? nil : a
    }

    /// Context window when no status line reported one. Override with
    /// `defaults write local.sidekick.app contextLimit -int 1000000`.
    static func defaultContextLimit(model: String, tokens: Int) -> Int {
        let set = UserDefaults.standard.integer(forKey: "contextLimit")
        if set > 0 { return max(set, tokens) }
        let base = model.lowercased()
        let guess = base.contains("haiku") && !base.contains("[1m]") ? 200_000 : 1_000_000
        return tokens > guess ? 1_000_000 : guess
    }
}

// MARK: - Buttons at the right of the status page while a request is waiting

enum AnswerButtons {
    static let width: CGFloat = 124

    /// No, and Yes, or Review when the Touch Bar can't show everything or the request looks risky.
    static func draw(_ c: CGContext, bounds: CGRect, review: Bool) {
        let w = (width - 4) / 2, h = bounds.height - 4
        let font = NSFont.systemFont(ofSize: 12, weight: .bold)
        let green = NSColor(srgbRed: 0.30, green: 0.68, blue: 0.36, alpha: 1), amber = NSColor(srgbRed: 0.80, green: 0.52, blue: 0.16, alpha: 1)
        for (i, (label, color)) in [(review ? "Review" : "✓ Yes", review ? amber : green),
                                    ("✕ No", NSColor(srgbRed: 0.80, green: 0.30, blue: 0.27, alpha: 1))].enumerated() {
            let r = CGRect(x: bounds.maxX - width + CGFloat(i) * (w + 4), y: bounds.minY + 2, width: w, height: h)
            color.setFill()
            NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6).fill()
            let s = NSAttributedString(string: label, attributes: [.font: font, .foregroundColor: NSColor.white])
            let sz = s.size()
            s.draw(at: NSPoint(x: r.midX - sz.width / 2, y: r.midY - sz.height / 2))
        }
    }
}
