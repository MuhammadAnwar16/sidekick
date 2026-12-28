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
        // The installer notes a CODEX_HOME you have set: an app started from the Finder or at login never sees your shell's settings.
        for h in [ProcessInfo.processInfo.environment["CODEX_HOME"], UserDefaults.standard.string(forKey: "codexHome")] {
            if let h, h.hasPrefix("/"), h.utf8.count < 1024 { return URL(fileURLWithPath: h) }
        }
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
        // A pet pack from somewhere else is somebody else's files: each is read as an ordinary file of a sensible size,
        // never through a link, and only so many are looked at.
        let pets = home.appendingPathComponent("pets")
        for dir in ((try? fm.contentsOfDirectory(atPath: pets.path)) ?? []).sorted().prefix(64) where !dir.hasPrefix(".") && dir.count <= 80 {
            let folder = pets.appendingPathComponent(dir)
            guard let data = SK.file(folder.appendingPathComponent("pet.json").path, max: 64_000, follow: false),
                  let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { continue }
            let file = j["spritesheetPath"] as? String ?? "spritesheet.webp"
            guard !file.isEmpty, file.count <= 200, !file.hasPrefix("/"), !file.contains("..") else { continue }      // only a file inside the pet's own folder
            let given = SK.label(j["displayName"] as? String ?? "", max: 40)
            out.append(CodexPetInfo(id: "custom:" + dir, name: given.isEmpty ? SK.label(dir, max: 40) : given, sheet: folder.appendingPathComponent(file)))
        }
        return out.filter { PetSheet.path($0.sheet) != nil }
    }

    /// The pet picked in Codex with /pets, as one of our ids, or nil if none is picked (or pets are switched off there).
    /// Codex keeps it in its settings file as `pet = "dewey"` under `[tui]`. Only that one line is used.
    static func chosen() -> String? {
        // The settings file may be a link into a dotfiles folder; it is followed only to another .toml file.
        guard let real = SK.resolved(home.appendingPathComponent("config.toml").path, endings: [".toml"]),
              let text = SK.text(real, max: 1 << 20, follow: false) else { return nil }
        guard let v = CodexSettings.pet(in: text) else { return nil }
        if v.hasPrefix("custom:") || builtIn.contains(where: { $0.id == v }) { return v }
        return "custom:" + v        // Codex also takes a custom pet's folder name on its own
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
    /// The same for every single cell, so a frame that reaches higher than the pet stands can be kept inside the bar.
    private var extents: [(top: Int, bottom: Int)?] = []

    /// Where a sheet's file really is, if it is a picture file by name. A "sheet" that is a link to some other kind
    /// of file (your settings, a login) has another ending and is never opened.
    static func path(_ url: URL) -> String? { SK.resolved(url.path, endings: [".webp", ".png"]) }

    /// A sheet's picture, undecoded until its kind and size are known to be right: a WebP or PNG file of exactly a
    /// sheet's size. Anything else, however it is named, is turned away before the costly part.
    private static func picture(_ url: URL) -> CGImage? {
        let w = columns * cellWidth, h = rows * cellHeight
        guard let real = path(url), let data = SK.file(real, max: 16 << 20, follow: false), data.count > 16 else { return nil }
        let head = [UInt8](data.prefix(12))
        let webp = head[0...3] == [0x52, 0x49, 0x46, 0x46] && head[8...11] == [0x57, 0x45, 0x42, 0x50]     // "RIFF" …… "WEBP"
        let png = head[0...7] == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        guard webp || png, let source = CGImageSourceCreateWithData(data as CFData, nil),
              let about = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              (about[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue == w, (about[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue == h,
              let raw = CGImageSourceCreateImageAtIndex(source, 0, nil), raw.width == w, raw.height == h else { return nil }
        return raw
    }

    init?(_ url: URL) {
        let w = Self.columns * Self.cellWidth, h = Self.rows * Self.cellHeight
        guard let raw = Self.picture(url),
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
        for cell in 0..<(Self.columns * Self.rows) {
            let x0 = (cell % Self.columns) * Self.cellWidth, y0 = (cell / Self.columns) * Self.cellHeight
            func drawn(_ y: Int) -> Bool {
                let line = (y0 + y) * stride
                for x in x0..<(x0 + Self.cellWidth) where px[line + x * 4 + 3] > 40 { return true }
                return false
            }
            if let a = (0..<Self.cellHeight).first(where: drawn), let b = (0..<Self.cellHeight).last(where: drawn) { extents.append((a, b)) } else { extents.append(nil) }
        }
    }

    /// How far to lower a frame so it stays inside the bar, in cell rows: as far as it rises above where the pet stands,
    /// but never so far that its feet sink below the floor. A hop turns into a hop as high as the bar allows.
    func lowering(_ cell: Int) -> Int {
        guard cell >= 0, cell < extents.count, let e = extents[cell] else { return 0 }
        return max(0, min(top - e.top, bottom - e.bottom))
    }

    /// Just the first standing frame, for the picker: the sheet is decoded, one cell is kept and the rest let go.
    struct Still { let image: CGImage; let top: Int; let bottom: Int }
    static func still(_ url: URL) -> Still? {
        let w = columns * cellWidth, h = rows * cellHeight
        guard let raw = picture(url),
              let c = CGContext(data: nil, width: cellWidth, height: cellHeight, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.draw(raw, in: CGRect(x: 0, y: cellHeight - h, width: w, height: h))      // the sheet's top left cell lands in the picture
        guard let image = c.makeImage(), let data = c.data else { return nil }
        let px = data.bindMemory(to: UInt8.self, capacity: c.bytesPerRow * cellHeight), stride = c.bytesPerRow
        let used = (0..<cellHeight).filter { y in (0..<cellWidth).contains { px[y * stride + $0 * 4 + 3] > 40 } }
        guard let top = used.first, let bottom = used.last else { return nil }
        return Still(image: image, top: top, bottom: bottom)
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
    static let walkRight = row(1, frames: 8, ms: 120, last: 220)
    static let walkLeft = row(2, frames: 8, ms: 120, last: 220)
    static let waving = row(3, frames: 4, ms: 140, last: 280)
    static let failed = row(5, frames: 8, ms: 140, last: 240)
    static func length(_ frames: [Frame]) -> Double { frames.reduce(0) { $0 + $1.ms } / 1000 }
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
    private static var codexChoice: String?, lastAsked = 0.0
    /// When the pet last came onto the bar, for its entrance.
    private static var showing = false, cameOn = 0.0
    static var age: Double { CACurrentMediaTime() - cameOn }
    /// True while the pet is walking or waving: those need more frames a second than standing does.
    private static var movedAt = 0.0
    static var lively: Bool { CACurrentMediaTime() - movedAt < 0.5 }

    /// You picked a mascot, in the menu or on the Touch Bar: "auto", "claude" or a pet's id. A pet is also remembered
    /// as the one for Codex's sessions. `petOnBar`: a Codex pet is what you were looking at when you picked.
    static func pick(_ id: String, petOnBar: Bool) {
        let d = UserDefaults.standard
        if id != "auto", id != "claude" {
            guard CodexPets.found().contains(where: { $0.id == id }) else { return }
            d.set(id, forKey: "codexPet"); d.set(CodexPets.chosen() ?? "", forKey: "codexPetSeen")
        }
        d.set(MascotChoice.after(pick: id, mode: choice, petOnBar: petOnBar), forKey: "mascot")
        restore()
    }

    /// Loads what the choice needs. A pet whose sheet is missing or broken leaves the Claude mascot showing.
    static func restore() {
        lastLook = CACurrentMediaTime()
        let pets = CodexPets.found()
        let pet: CodexPetInfo?
        switch choice {
        case "claude": pet = nil
        case "auto":        // the pet you picked last, here or in Codex, or Codex's own default
            codexChoice = CodexPets.chosen(); lastAsked = lastLook
            var want = codexChoice
            let d = UserDefaults.standard
            // A pet picked here stands until you pick another one in Codex.
            if let mine = d.string(forKey: "codexPet"), d.string(forKey: "codexPetSeen") == (codexChoice ?? "") { want = mine }
            pet = pets.first { $0.id == want } ?? pets.first { $0.id == "codex" } ?? pets.first
        default: pet = pets.first { $0.id == choice }
        }
        if !use(pet) { use(nil) }
    }

    /// Whether the pet stands in for the Claude mascot right now.
    static func shows(codexSession: Bool) -> Bool {
        let wanted = choice == "auto" ? codexSession : choice != "claude"
        // Codex fetches a pet's pictures the first time it shows it, so look again now and then.
        let now = CACurrentMediaTime()
        if wanted, current == nil, now - lastLook > 15 { restore() }
        // Picked another pet in Codex? Follow it within a few seconds.
        if wanted, choice == "auto", now - lastAsked > 5 {
            lastAsked = now
            if CodexPets.chosen() != codexChoice { restore() }
        }
        let on = wanted && current != nil
        if on, !showing { cameOn = now }
        showing = on
        return on
    }

    /// Which frame to show, and how far left (negative) of its spot the pet is while it walks.
    static func pose(for sc: Scene) -> (cell: Int, dx: CGFloat) {
        switch sc.mood {
        case .idle:
            if sc.night { return (0, 0) }                              // at night it holds still
            let walk = Tracks.length(Tracks.walkRight), wave = Tracks.length(Tracks.waving)
            // Just came onto the bar: it walks in from the left, then waves.
            if sc.petAge <= sc.t + 0.05 {
                let t = sc.petAge
                if t < walk { return (Tracks.cell(in: Tracks.walkRight, at: t), -entrance * CGFloat(1 - t / walk)) }
                if t < walk + 2 * wave { return (Tracks.cell(in: Tracks.waving, at: t - walk), 0) }
                return idle(at: t - walk - 2 * wave)
            }
            // Ready again after work: a wave, then the calm loop.
            if sc.t < 2 * wave { return (Tracks.cell(in: Tracks.waving, at: sc.t), 0) }
            return idle(at: sc.t - 2 * wave)
        case .working: return (Tracks.cell(in: Tracks.running, at: sc.t), 0)
        case .waiting: return (Tracks.cell(in: sc.trouble ? Tracks.failed : Tracks.waiting, at: sc.t), 0)
        case .done: return (Tracks.cell(in: Tracks.idle, after: Tracks.done, at: sc.t), 0)
        }
    }

    private static let entrance: CGFloat = 80, stroll: CGFloat = 18
    /// The calm loop. After every sixth round the pet takes a few steps to the left and back.
    private static func idle(at t: Double) -> (cell: Int, dx: CGFloat) {
        let calm = 6 * Tracks.length(Tracks.idle), walk = Tracks.length(Tracks.walkLeft), rest = 0.6
        let at = t.truncatingRemainder(dividingBy: calm + 2 * walk + rest) - calm
        if at < 0 { return (Tracks.cell(in: Tracks.idle, at: at + calm), 0) }
        if at < walk { return (Tracks.cell(in: Tracks.walkLeft, at: at), -stroll * CGFloat(at / walk)) }
        if at < walk + rest { return (Tracks.idle[0].cell, -stroll) }
        return (Tracks.cell(in: Tracks.walkRight, at: at - walk - rest), -stroll * CGFloat(1 - (at - walk - rest) / walk))
    }

    /// Draws the pet on the mascot's stage, which is 110 units tall (y -21 ... 89) with the mascot centred on x = 53.5.
    /// The pet is as tall as the bar: its picture, standing, runs from edge to edge. A frame that reaches higher
    /// (a hop, raised arms) is lowered to fit, as far as its feet allow.
    static func draw(_ c: CGContext, _ sc: Scene) {
        let pose = pose(for: sc)
        guard let sheet = current, let image = sheet.cell(pose.cell) else { return }
        if (1...3).contains(pose.cell / PetSheet.columns) { movedAt = CACurrentMediaTime() }
        let cellH = CGFloat(PetSheet.cellHeight), stage: CGFloat = 110, edge: CGFloat = 1.5
        let scale = min(1.3, (stage - 2 * edge) / stage * cellH / CGFloat(sheet.bottom - sheet.top + 1))      // a very short pet isn't blown up further
        let h = stage * max(1, scale), w = h * CGFloat(PetSheet.cellWidth) / cellH
        let feet = -21 + stage - edge                                  // where the bottom of its picture stands
        c.saveGState()
        c.interpolationQuality = .high
        c.translateBy(x: 53.5 - w / 2 + pose.dx, y: feet + h * (cellH - CGFloat(sheet.bottom + 1) + CGFloat(sheet.lowering(pose.cell))) / cellH)
        c.scaleBy(x: 1, y: -1)                                         // the stage is flipped, the picture is not
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        c.restoreGState()
    }
}
