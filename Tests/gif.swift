import Foundation
import ImageIO
import CoreGraphics

// Puts pictures together into an animated GIF: gif OUT.gif LIST
// LIST is a text file with one frame per line: the picture's path, a tab, and how long it shows in hundredths of a second.
// Only what changed since the frame before is stored, so a Touch Bar where little moves makes a small file.
// Written here because macOS has no tool for it, and Sidekick uses nothing that isn't on every Mac.

struct Picture { let width: Int, height: Int; var pixels: [UInt32] }     // one pixel: red, green and blue in the low 24 bits

func load(_ path: String) -> Picture? {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
    let w = image.width, h = image.height
    var bytes = [UInt8](repeating: 0, count: w * h * 4)
    let drawn = bytes.withUnsafeMutableBytes { raw -> Bool in
        guard let c = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return true
    }
    guard drawn else { return nil }
    var pixels = [UInt32](repeating: 0, count: w * h)
    for i in 0..<(w * h) { pixels[i] = UInt32(bytes[i * 4]) << 16 | UInt32(bytes[i * 4 + 1]) << 8 | UInt32(bytes[i * 4 + 2]) }
    return Picture(width: w, height: h, pixels: pixels)
}

/// GIF's own way of packing a row of colour numbers (LZW, codes of growing width, least significant bit first).
func packed(_ indexes: [UInt8]) -> [UInt8] {
    let clear = 256, end = 257
    var out: [UInt8] = [], bits: UInt32 = 0, count = 0, size = 9, next = end + 1
    var table: [UInt32: Int] = [:]
    func emit(_ code: Int) {
        bits |= UInt32(code) << UInt32(count); count += size
        while count >= 8 { out.append(UInt8(bits & 0xFF)); bits >>= 8; count -= 8 }
    }
    emit(clear)
    guard var current = indexes.first.map(Int.init) else { emit(end); if count > 0 { out.append(UInt8(bits & 0xFF)) }; return out }
    for byte in indexes.dropFirst() {
        let key = UInt32(current) << 8 | UInt32(byte)
        if let known = table[key] { current = known; continue }
        emit(current)
        if next == 4096 {
            emit(clear); next = end + 1; size = 9; table.removeAll(keepingCapacity: true)
        } else {
            if next >= 1 << size { size += 1 }
            table[key] = next; next += 1
        }
        current = Int(byte)
    }
    emit(current); emit(end)
    if count > 0 { out.append(UInt8(bits & 0xFF)) }
    return out
}

/// Up to 255 colours for these pixels, and each pixel's place among them. With more colours than that, the most
/// used ones are kept and the rest take the nearest of those.
func colours(_ pixels: [UInt32]) -> (table: [UInt32], indexes: [UInt32: UInt8]) {
    var uses: [UInt32: Int] = [:]
    for p in pixels { uses[p, default: 0] += 1 }
    if uses.count <= 255 {
        let table = Array(uses.keys)
        return (table, Dictionary(uniqueKeysWithValues: table.enumerated().map { ($1, UInt8($0)) }))
    }
    // Colours that differ only a little share a bin (5 bits of red, 6 of green, 5 of blue).
    func bin(_ p: UInt32) -> UInt32 { (p >> 19 & 31) << 11 | (p >> 10 & 63) << 5 | (p >> 3 & 31) }
    var bins: [UInt32: (n: Int, r: Int, g: Int, b: Int)] = [:]
    for (p, n) in uses {
        var s = bins[bin(p)] ?? (0, 0, 0, 0)
        s.n += n; s.r += Int(p >> 16 & 255) * n; s.g += Int(p >> 8 & 255) * n; s.b += Int(p & 255) * n
        bins[bin(p)] = s
    }
    let kept = bins.values.sorted { $0.n > $1.n }.prefix(255)
    let table = kept.map { UInt32($0.r / $0.n) << 16 | UInt32($0.g / $0.n) << 8 | UInt32($0.b / $0.n) }
    var indexes: [UInt32: UInt8] = [:]
    for p in uses.keys {
        let r = Int(p >> 16 & 255), g = Int(p >> 8 & 255), b = Int(p & 255)
        var best = 0, least = Int.max
        for (i, c) in table.enumerated() {
            let dr = r - Int(c >> 16 & 255), dg = g - Int(c >> 8 & 255), db = b - Int(c & 255)
            let d = 2 * dr * dr + 4 * dg * dg + 3 * db * db     // the eye is keenest on green
            if d < least { least = d; best = i }
        }
        indexes[p] = UInt8(best)
    }
    return (table, indexes)
}

let args = CommandLine.arguments
guard args.count == 3, let list = try? String(contentsOfFile: args[2], encoding: .utf8) else { print("usage: gif OUT.gif LIST"); exit(1) }
var file: [UInt8] = []
func word(_ n: Int) { file.append(UInt8(n & 0xFF)); file.append(UInt8(n >> 8 & 0xFF)) }
var shown: Picture?            // what is on the screen after the frames so far
var waitAt = -1, wait = 0      // where the last frame's time is written, to add to it when nothing changes
var frames = 0

for line in list.split(separator: "\n") {
    let parts = line.split(separator: "\t")
    guard parts.count == 2, let time = Int(parts[1]), let new = load(String(parts[0])) else { print("can't read frame: \(line)"); exit(1) }
    var x0 = 0, y0 = 0, x1 = new.width - 1, y1 = new.height - 1
    if let old = shown {
        guard old.width == new.width, old.height == new.height else { print("frames differ in size"); exit(1) }
        x0 = new.width; y0 = new.height; x1 = -1; y1 = -1
        for y in 0..<new.height { for x in 0..<new.width where old.pixels[y * new.width + x] != new.pixels[y * new.width + x] {
            x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
        } }
        if x1 < 0 {             // nothing moved: the frame before simply stays longer
            wait = min(65535, wait + time); file[waitAt] = UInt8(wait & 0xFF); file[waitAt + 1] = UInt8(wait >> 8)
            continue
        }
    } else {
        file += Array("GIF89a".utf8); word(new.width); word(new.height); file += [0, 0, 0]              // no colours shared by all frames
        file += [0x21, 0xFF, 11] + Array("NETSCAPE2.0".utf8) + [3, 1, 0, 0, 0]                          // plays round and round
    }
    let w = x1 - x0 + 1, h = y1 - y0 + 1
    var changed: [UInt32] = [], same = [Bool](repeating: false, count: w * h)
    for y in 0..<h { for x in 0..<w {
        let i = (y0 + y) * new.width + x0 + x
        if let old = shown, old.pixels[i] == new.pixels[i] { same[y * w + x] = true } else { changed.append(new.pixels[i]) }
    } }
    let (table, indexes) = colours(changed)
    var data = [UInt8](repeating: 255, count: w * h)      // 255: leave what was there
    for y in 0..<h { for x in 0..<w where !same[y * w + x] { data[y * w + x] = indexes[new.pixels[(y0 + y) * new.width + x0 + x]]! } }
    file += [0x21, 0xF9, 4, 0b0000_0101]; waitAt = file.count; wait = time; word(time); file += [255, 0]     // keep the picture, colour 255 is see-through
    file.append(0x2C); word(x0); word(y0); word(w); word(h); file.append(0b1000_0111)                       // this frame's own 256 colours
    for i in 0..<256 { let c = i < table.count ? table[i] : 0; file += [UInt8(c >> 16 & 255), UInt8(c >> 8 & 255), UInt8(c & 255)] }
    file.append(8)
    let bytes = packed(data)
    var at = 0
    while at < bytes.count { let n = min(255, bytes.count - at); file.append(UInt8(n)); file += bytes[at..<(at + n)]; at += n }
    file.append(0)
    shown = new; frames += 1
}
file.append(0x3B)
guard frames > 0, FileManager.default.createFile(atPath: args[1], contents: Data(file)) else { print("nothing written"); exit(1) }
print("\(frames) frames, \(file.count / 1024) KB")
