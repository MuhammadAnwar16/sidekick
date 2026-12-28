import Cocoa

// Codex's numbers for the Stats page: plan, limits, and today's tokens, prompts and sessions.
// They come from the session files Codex writes under ~/.codex/sessions, which hold its plan limits
// with every reply. Nothing is asked of OpenAI, and the file with your login is never opened.

final class CodexStats {
    static let shared = CodexStats()

    struct Snapshot {
        var plan = ""
        var limits: [CodexRollout.Limit] = []
        var limitsAt: Date?
        var today = TodayStats.Totals()
        var sessions: [String: CodexRollout] = [:]      // by session file
    }

    private(set) var snapshot = Snapshot()
    private var lastRun = -1e9
    private var busy = false
    private let queue = DispatchQueue(label: "sidekick.codexstats", qos: .utility)

    // Only touched on `queue`.
    private var dayStart = Date.distantPast
    private var startISO = ""
    private var files: [String: (offset: UInt64, tail: Data, roll: CodexRollout)] = [:]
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
            let s = self.scan()
            DispatchQueue.main.async { self.snapshot = s; self.busy = false }
        }
    }

    private func scan() -> Snapshot {
        let start = Calendar.current.startOfDay(for: Date())
        if start != dayStart {      // a new day: start over
            dayStart = start
            startISO = iso.string(from: start)
            files = [:]
        }
        let root = CodexPets.home.appendingPathComponent("sessions")
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        if let walk = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) {
            for case let url as URL in walk where url.pathExtension == "jsonl" {
                guard let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true,
                      let m = v.contentModificationDate, m >= start else { continue }
                read(url)
            }
        }
        var s = Snapshot(), newest = ""
        for (path, f) in files {
            let r = f.roll
            s.sessions[path] = r
            s.today.tokens += r.tokensToday
            s.today.prompts += r.promptsToday
            if r.activeToday { s.today.sessions += 1 }
            if !r.limitsAt.isEmpty, r.limitsAt > newest { newest = r.limitsAt; s.plan = r.plan; s.limits = r.limits }
        }
        s.limitsAt = iso.date(from: newest)
        return s
    }

    /// Reads what was added to the file since last time, whole lines only.
    private func read(_ url: URL) {
        var f = files[url.path] ?? (0, Data(), CodexRollout())
        guard let h = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? h.close() }
        guard (try? h.seek(toOffset: f.offset)) != nil, let new = try? h.readToEnd(), !new.isEmpty else { return }
        f.offset += UInt64(new.count)
        var data = f.tail + new
        while let nl = data.firstIndex(of: 10) {
            f.roll.apply(data[data.startIndex..<nl], dayStart: startISO)
            data = data[(nl + 1)...]
        }
        f.tail = Data(data)
        files[url.path] = f
    }
}

extension StatsRenderer {
    /// The Stats row for a Codex session: the same places as Claude's, filled with Codex's numbers.
    static func drawCodex(_ c: CGContext, bounds: CGRect, stats s: CodexStats.Snapshot, session path: String) -> ChipRow {
        var row = ChipRow(c, bounds: bounds, x: bounds.minX + 54)
        let w = DetailsRenderer.width
        row.chip("CODEX PLAN", s.plan.isEmpty ? "not known yet" : s.plan.prefix(1).uppercased() + s.plan.dropFirst(), dim: s.plan.isEmpty)
        if s.limits.isEmpty {
            row.chip("PLAN USAGE", "not known yet", dim: true)
        } else {
            for (i, l) in s.limits.enumerated() {
                let name = CodexRollout.name(minutes: l.minutes)
                let label = l.reset.map { "\(name) ↻\(DetailsRenderer.resetIn($0))" } ?? name, value = "\(Int(l.used.rounded()))%"
                let bar = max(40, ceil(w(label, ChipRow.labelFont) - w(value, ChipRow.valueFont)) - 6)
                row.chip(label, value, gauge: l.used / 100, gaugeWidth: bar, joined: i > 0)
            }
            if let at = s.limitsAt, Date().timeIntervalSince(at) > Limits.freshFor { row.chip("AS OF", ago(Date().timeIntervalSince(at)), joined: true, dim: true) }
        }
        if let r = s.sessions[path], r.contextTokens > 0 {
            if r.contextLimit > 0 {
                row.chip("CONTEXT", "\(compactTokens(r.contextTokens))/\(compactTokens(r.contextLimit))", gauge: Double(r.contextTokens) / Double(r.contextLimit))
            } else {
                row.chip("CONTEXT", compactTokens(r.contextTokens))
            }
        }
        row.chip("TOKENS TODAY", compactTokens(s.today.tokens))
        row.chip("PROMPTS", "\(s.today.prompts)", joined: true)
        row.chip("SESSIONS", "\(s.today.sessions)", joined: true)
        return row
    }
}
