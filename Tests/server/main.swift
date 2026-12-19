import Foundation
// The real approval channel without a window. Prints the pending list; reads "allow ID", "deny ID [reason]", "off" and "quit".
setvbuf(stdout, nil, _IOLBF, 0)
let center = ApprovalCenter()
guard center.start() else { print("BUSY"); exit(3) }
center.onChange = {
    let l = center.pending.map { ["id": $0.id, "sid": $0.sid, "line": $0.text.line, "risks": $0.risks.count] as [String: Any] }
    print(String(decoding: try! JSONSerialization.data(withJSONObject: l), as: UTF8.self))
}
print("READY")
Thread.detachNewThread {
    while let l = readLine() {
        let p = l.split(separator: " ", maxSplits: 2).map(String.init)
        DispatchQueue.main.sync {
            switch p[0] {
            case "allow", "deny": center.answer(p[1], allow: p[0] == "allow", reason: p.count > 2 ? p[2].replacingOccurrences(of: "\\n", with: "\n") : "")
            case "off": center.enabled = false
            default: center.stop(); exit(0)
            }
        }
    }
    exit(0)
}
dispatchMain()
