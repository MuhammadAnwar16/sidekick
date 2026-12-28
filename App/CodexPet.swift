import Cocoa
import ImageIO

// Sidekick can show a Codex pet in place of the Claude mascot. It has no pet pictures of its own: it plays
// the sprite sheets Codex keeps on this Mac (the built-in pets Codex has downloaded, and your custom pets),
// with the frames and timings Codex itself uses. Nothing is downloaded here.
//
// A sheet is 1536 x 1872: 8 columns and 9 rows of 192 x 208 cells, one row per animation.

struct CodexPetInfo: Equatable { let id: String; let name: String; let sheet: URL }

enum CodexPets {
    /// Codex's built-in pets, in the order Codex lists them.
    static let builtIn: [(id: String, name: String)] = [
        ("codex", "Codex"), ("dewey", "Dewey"), ("fireball", "Fireball"), ("rocky", "Rocky"),
        ("seedy", "Seedy"), ("stacky", "Stacky"), ("bsod", "BSOD"), ("null-signal", "Null Signal"),
    ]

    static var home: URL {
        if let h = ProcessInfo.processInfo.environment["CODEX_HOME"], !h.isEmpty { return URL(fileURLWithPath: h) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
    }

    /// The pets whose sheets are on this Mac: built-in ones first, then custom ones by folder name.
    static func found() -> [CodexPetInfo] {
        let fm = FileManager.default
        var out: [CodexPetInfo] = []
        // Built-in: cache/tui-pets/v1/assets/<id>-spritesheet-v4.webp. A redrawn pet gets a new file name, so take the newest.
        let assets = home.appendingPathComponent("cache/tui-pets/v1/assets")
        let files = (try? fm.contentsOfDirectory(atPath: assets.path)) ?? []
        func version(_ file: String, _ id: String) -> Int? {
            guard file.hasPrefix(id + "-spritesheet-v"), file.hasSuffix(".webp") else { return nil }
            return Int(file.dropFirst(id.count + 14).dropLast(5))
        }
        for (id, name) in builtIn {
            if let file = files.filter({ version($0, id) != nil }).max(by: { version($0, id)! < version($1, id)! }) {
                out.append(CodexPetInfo(id: id, name: name, sheet: assets.appendingPathComponent(file)))
            }
        }
        // Custom: pets/<folder>/pet.json names the sheet beside it.
        let pets = home.appendingPathComponent("pets")
        for dir in ((try? fm.contentsOfDirectory(atPath: pets.path)) ?? []).sorted() where !dir.hasPrefix(".") {
            let folder = pets.appendingPathComponent(dir)
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("pet.json")), data.count < 64_000,
                  let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { continue }
            let file = j["spritesheetPath"] as? String ?? "spritesheet.webp"
            guard !file.isEmpty, !file.hasPrefix("/"), !file.contains("..") else { continue }      // only a file inside the pet's own folder
            let given = (j["displayName"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            out.append(CodexPetInfo(id: "custom:" + dir, name: given.isEmpty ? dir : String(given.prefix(40)), sheet: folder.appendingPathComponent(file)))
        }
        return out.filter { fm.fileExists(atPath: $0.sheet.path) }
    }
}

/// One pet's sheet, decoded once, handing out single cells.
final class PetSheet {
    static let columns = 8, rows = 9, cellWidth = 192, cellHeight = 208
    private let image: CGImage
    private var cells: [Int: CGImage] = [:]
    /// Where the pet's picture starts and ends inside a cell (rows from the top) while it stands, waits or works.
    /// Pets leave different amounts of empty room around themselves, so each is sized by its own picture.
    let top: Int, bottom: Int

    init?(_ url: URL) {
        let w = Self.columns * Self.cellWidth, h = Self.rows * Self.cellHeight
        guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size < 16 << 20,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let raw = CGImageSourceCreateImageAtIndex(source, 0, nil), raw.width == w, raw.height == h,
              let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.draw(raw, in: CGRect(x: 0, y: 0, width: w, height: h))       // decode now, not on every frame
        guard let decoded = c.makeImage(), let data = c.data else { return nil }
        image = decoded
        // The calm loops: idle (row 0), waiting (6) and working (7), six frames each.
        let px = data.bindMemory(to: UInt8.self, capacity: c.bytesPerRow * h), stride = c.bytesPerRow
        func used(_ y: Int) -> Bool {
            for r in [0, 6, 7] {
                let line = (r * Self.cellHeight + y) * stride
                for x in 0..<(6 * Self.cellWidth) where px[line + x * 4 + 3] > 40 { return true }
            }
            return false
        }
        let rows = (0..<Self.cellHeight).filter(used)
        top = rows.first ?? 0; bottom = rows.last ?? Self.cellHeight - 1
    }

    /// Cells count along the rows: cell 0 is the top left one, cell 8 starts the second row.
    func cell(_ index: Int) -> CGImage? {
        if let c = cells[index] { return c }
        guard index >= 0, index < Self.columns * Self.rows else { return nil }
        let r = CGRect(x: (index % Self.columns) * Self.cellWidth, y: (index / Self.columns) * Self.cellHeight, width: Self.cellWidth, height: Self.cellHeight)
        let c = image.cropping(to: r)
        cells[index] = c
        return c
    }
}

// MARK: - What plays when

private typealias Frame = (cell: Int, ms: Double)

/// A row of the sheet: every frame the same length, the last one held longer. These are Codex's own numbers.
private func row(_ r: Int, frames: Int, ms: Double, last: Double) -> [Frame] {
    (0..<frames).map { (r * PetSheet.columns + $0, $0 == frames - 1 ? last : ms) }
}

private enum Tracks {
    static let idle: [Frame] = [(0, 1680), (1, 660), (2, 660), (3, 840), (4, 840), (5, 1920)]     // the calm loop
    static let jumping = row(4, frames: 5, ms: 140, last: 280)
    static let waiting = row(6, frames: 6, ms: 150, last: 260)
    static let running = row(7, frames: 6, ms: 120, last: 220)        // working on a task, not running on foot
    static let review = row(8, frames: 6, ms: 150, last: 280)
    /// Finished: one jump, then "ready for review" three times, as Codex plays it, before settling into the calm loop.
    static let done = jumping + review + review + review

    static func cell(in loop: [Frame], after intro: [Frame] = [], at seconds: Double) -> Int {
        var ms = max(0, seconds * 1000)
        for f in intro { if ms < f.ms { return f.cell }; ms -= f.ms }
        ms = ms.truncatingRemainder(dividingBy: loop.reduce(0) { $0 + $1.ms })
        for f in loop { if ms < f.ms { return f.cell }; ms -= f.ms }
        return loop[0].cell
    }
}

enum CodexPet {
    private(set) static var current: PetSheet?
    private(set) static var currentId: String?

    /// Shows this pet from now on; nil goes back to the Claude mascot. False if its sheet can't be read.
    @discardableResult static func use(_ pet: CodexPetInfo?) -> Bool {
        guard let pet else { current = nil; currentId = nil; return true }
        guard let sheet = PetSheet(pet.sheet) else { return false }
        current = sheet; currentId = pet.id
        return true
    }

    /// The menu's choice, kept between launches: "auto" (each session shows its own tool's mascot), "claude", or a pet's id.
    static var choice: String { UserDefaults.standard.string(forKey: "mascot") ?? "auto" }
    private static var lastLook = 0.0

    /// Loads what the choice needs. A pet whose sheet is missing or broken leaves the Claude mascot showing.
    static func restore() {
        lastLook = CACurrentMediaTime()
        let pets = CodexPets.found()
        let pet: CodexPetInfo?
        switch choice {
        case "claude": pet = nil
        case "auto": pet = pets.first { $0.id == "codex" } ?? pets.first
        default: pet = pets.first { $0.id == choice }
        }
        if !use(pet) { use(nil) }
    }

    /// Whether the pet stands in for the Claude mascot right now.
    static func shows(codexSession: Bool) -> Bool {
        let wanted = choice == "auto" ? codexSession : choice != "claude"
        // Codex fetches a pet's pictures the first time it shows it, so look again now and then.
        if wanted, current == nil, CACurrentMediaTime() - lastLook > 15 { restore() }
        return wanted && current != nil
    }

    static func cell(for sc: Scene) -> Int {
        switch sc.mood {
        case .idle: return sc.night ? 0 : Tracks.cell(in: Tracks.idle, at: sc.t)       // at night it holds still
        case .working: return Tracks.cell(in: Tracks.running, at: sc.t)
        case .waiting: return Tracks.cell(in: Tracks.waiting, at: sc.t)
        case .done: return Tracks.cell(in: Tracks.idle, after: Tracks.done, at: sc.t)
        }
    }

    /// Draws the pet on the mascot's stage, which is 110 units tall (y -21 ... 89) with the mascot centred on x = 53.5.
    /// The pet is as tall as the bar: its picture, standing, runs from edge to edge. When it hops, its head goes past the top.
    static func draw(_ c: CGContext, _ sc: Scene) {
        guard let sheet = current, let image = sheet.cell(cell(for: sc)) else { return }
        let cellH = CGFloat(PetSheet.cellHeight), stage: CGFloat = 110, edge: CGFloat = 1.5
        let scale = min(1.3, (stage - 2 * edge) / stage * cellH / CGFloat(sheet.bottom - sheet.top + 1))      // a very short pet isn't blown up further
        let h = stage * max(1, scale), w = h * CGFloat(PetSheet.cellWidth) / cellH
        let feet = -21 + stage - edge                                  // where the bottom of its picture stands
        c.saveGState()
        c.interpolationQuality = .high
        c.translateBy(x: 53.5 - w / 2, y: feet + h * (cellH - CGFloat(sheet.bottom + 1)) / cellH)
        c.scaleBy(x: 1, y: -1)                                         // the stage is flipped, the picture is not
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        c.restoreGState()
    }
}
