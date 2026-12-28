import Foundation

// The app's end of the approval socket. Requests arrive from sidekick-hook; the connection stays open
// until you answer, the request is settled in Claude itself, or either side goes away.

struct Approval {
    let id: String, sid: String, tool: String, cwd: String, digest: String
    var agent = "claude"      // the tool that is asking: "claude" or "codex"
    var who: String { agent == "codex" ? "Codex" : "Claude" }
    let text: RequestText
    let risks: [String]
    let at: Date
    fileprivate let fd: Int32
}

final class ApprovalCenter {
    /// Main thread only, oldest first.
    private(set) var pending: [Approval] = []
    var onChange: (() -> Void)?
    /// Off: requests are turned away at once, so only Claude's own prompt is used.
    var enabled = true { didSet { if !enabled { dismiss { _ in true } } } }

    private var listener: Int32 = -1
    private var source: DispatchSourceRead?
    private let slots = DispatchSemaphore(value: 32)

    /// False when another copy is already running.
    func start() -> Bool {
        if let other = SK.connectToApp() { close(other); return false }
        let old = umask(0o077)
        defer { umask(old) }
        guard SK.privateDir(SK.dir("run")), var a = SK.address(SK.socket) else { return true }
        unlink(SK.socket)
        let fd = SK.newSocket()
        let ok = withUnsafePointer(to: &a) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard fd >= 0, ok == 0, listen(fd, 32) == 0 else { if fd >= 0 { close(fd) }; return true }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        listener = fd
        let s = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .global(qos: .userInitiated))
        s.setEventHandler { [weak self] in self?.accept(fd) }
        s.setCancelHandler { close(fd) }
        s.resume()
        source = s
        return true
    }

    func stop() {
        guard source != nil else { return }
        source?.cancel(); source = nil; listener = -1
        unlink(SK.socket)
        dismiss { _ in true }
    }

    private func accept(_ listener: Int32) {
        let fd = Darwin.accept(listener, nil, nil)
        guard fd >= 0 else { return }
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        _ = fcntl(fd, F_SETFL, 0)
        guard SK.peerIsMe(fd), slots.wait(timeout: .now()) == .success else { close(fd); return }
        Thread.detachNewThread { [weak self] in
            self?.serve(fd)
            close(fd)
            self?.slots.signal()
        }
    }

    private func timeout(_ fd: Int32, seconds: Int) {
        var t = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &t, socklen_t(MemoryLayout<timeval>.size))
    }

    private func serve(_ fd: Int32) {
        timeout(fd, seconds: 5)
        var data = Data(), buf = [UInt8](repeating: 0, count: 65536)
        while data.last != 10 {
            let n = read(fd, &buf, buf.count)
            guard n > 0, data.count + n <= SK.maxMessage else { return }
            data.append(contentsOf: buf[0..<n])
        }
        // A session's id becomes a file name, so only a plain one is taken. The helper sends nothing else.
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let sid = o["sid"] as? String,
              !sid.isEmpty, sid == SK.clean(sid) else { return }
        if o["kind"] as? String == "clear" {
            let digest = o["digest"] as? String
            DispatchQueue.main.async { self.dismiss { $0.sid == sid && (digest == nil || $0.digest == digest) } }
            return
        }
        guard o["kind"] as? String == "ask", let id = o["id"] as? String, !id.isEmpty, id.utf8.count <= 128, let tool = o["tool"] as? String,
              !tool.isEmpty, tool == SK.clean(tool, extra: "."),
              let input = o["input"] as? [String: Any], !Request.needsSession.contains(tool) else { return }
        let agent = o["agent"] as? String == "codex" ? "codex" : "claude"
        let a = Approval(id: id, sid: sid, tool: tool, cwd: String((o["cwd"] as? String ?? "").prefix(1024)), digest: String((o["digest"] as? String ?? "").prefix(64)), agent: agent,
                         text: Request.text(tool: tool, input: input, who: agent == "codex" ? "Codex" : "Claude"),
                         risks: Request.risks(tool: tool, input: input), at: Date(), fd: fd)
        let added = DispatchQueue.main.sync { () -> Bool in
            guard enabled, !pending.contains(where: { $0.id == id }) else { return false }
            pending.append(a); onChange?()
            return true
        }
        guard added else { return }
        timeout(fd, seconds: 0)
        _ = read(fd, &buf, 1)   // returns when the helper goes away, or when we shut the connection down
        // Off the list before the descriptor is closed, so an answer can never reach a reused one.
        DispatchQueue.main.sync {
            // Claude stopped the helper because you answered there. (After 590 s the helper gives up by itself,
            // and then Claude's prompt is still open.)
            if pending.contains(where: { $0.id == id }), Date().timeIntervalSince(a.at) < 585 { noteAnswered(sid) }
            dismiss { $0.id == id }
        }
    }

    /// When each session's latest request was answered, here or in Claude. Claude Code reports nothing until
    /// the command has finished, so without this a long command would look like it still needs you.
    private(set) var answeredAt: [String: Double] = [:]
    private func noteAnswered(_ sid: String) { answeredAt[sid] = Date().timeIntervalSince1970 }

    private func dismiss(_ match: (Approval) -> Bool) {
        let gone = pending.filter(match)
        guard !gone.isEmpty else { return }
        pending.removeAll(where: match)
        gone.forEach { shutdown($0.fd, SHUT_RDWR) }
        onChange?()
    }

    /// Settled in Claude itself: takes the session's requests off the screen without answering them.
    func settled(session sid: String) { dismiss { $0.sid == sid } }

    /// Answers one exact request. Does nothing if it was already settled.
    func answer(_ id: String, allow: Bool, reason: String = "") {
        var reply = ["id": id, "decision": allow ? "allow" : "deny"]
        let why = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        if !allow, !why.isEmpty { reply["reason"] = String(why.prefix(SK.maxReason)) }
        guard let a = pending.first(where: { $0.id == id }), let d = try? JSONSerialization.data(withJSONObject: reply) else { return }
        _ = SK.sendAll(a.fd, d + Data([10]))
        noteAnswered(a.sid)
        dismiss { $0.id == id }
    }
}

#if SK_TESTING
extension Approval {
    static func sample(tool: String, input: [String: Any], sid: String, agent: String = "claude") -> Approval {
        Approval(id: UUID().uuidString, sid: sid, tool: tool, cwd: "/Users/me/projects/shop", digest: "", agent: agent,
                 text: Request.text(tool: tool, input: input, who: agent == "codex" ? "Codex" : "Claude"),
                 risks: Request.risks(tool: tool, input: input), at: Date(), fd: -1)
    }
}
#endif
