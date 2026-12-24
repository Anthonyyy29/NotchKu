import CoreGraphics
import Foundation
import ImageIO

// MARK: - Gambar kucing (lembar PNG dari Support/Pet, lihat make-sprites.py)

/// Urutannya = baris di lembar PNG
enum PetPose: String, CaseIterable {
    case walk, run, sit, sleep, happy, purr, purrLeft, purrlie, purrlieLeft, sulk, drag, yawn, stretch, lick, scratch
    case roll, shock, limp, eat, bath, ball, music, peek, pounce, claw

    var isLying: Bool { [.sleep, .limp, .purrlie, .purrlieLeft, .roll].contains(self) }
}

enum PetLook { case normal, dirty, dying, frozen, dead }

extension PetState {
    var look: PetLook {
        switch life {
        case .dead: return .dead
        case .frozen: return .frozen
        case .alive: return hunger == .dying ? .dying : needs.clean < 15 ? .dirty : .normal
        }
    }
}

@MainActor
final class PetSprites {
    static let grid = 80
    static let frames = 30 // 3 detik, 10 gambar/detik
    nonisolated static var bundledFolder: URL {
        (Bundle.main.resourceURL ?? Bundle.main.bundleURL).appendingPathComponent("Pet")
    }

    /// Satu gambar duduk, buat milih ras (tanpa nyimpen seluruh lembarnya)
    static func thumbnail(_ breed: PetBreed, folder: URL = PetSprites.bundledFolder) -> CGImage? {
        let url = folder.appendingPathComponent("\(breed.rawValue).png")
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let cell = image.cropping(to: CGRect(x: 5 * grid, y: 2 * grid, width: grid, height: grid)),
              let ctx = CGContext(data: nil, width: grid, height: grid, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(cell, in: CGRect(x: 0, y: 0, width: grid, height: grid))
        return ctx.makeImage()
    }

    private let sheet: PixelGrid

    init?(breed: PetBreed, folder: URL = PetSprites.bundledFolder) {
        let url = folder.appendingPathComponent("\(breed.rawValue).png")
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              image.width == Self.grid * Self.frames,
              image.height == Self.grid * PetPose.allCases.count,
              let sheet = PixelGrid(image) else { return nil }
        self.sheet = sheet
    }

    func image(_ pose: PetPose, frame: Int, flip: Bool, look: PetLook) -> CGImage? {
        drawn(pose, frame: frame, flip: flip, look: look).cgImage
    }

    /// Dia di dalam kardus (alasnya baris 72): di bawah bibir kardus cuma kelihatan yang ada di dalamnya.
    /// `duck` = dia turun sekian piksel, minus = naik
    func boxed(_ pose: PetPose, frame: Int, flip: Bool, look: PetLook, duck: Int) -> CGImage? {
        let cat = drawn(pose, frame: frame, flip: flip, look: look), (x, y) = (40, 72)
        var out = PixelGrid(width: Self.grid, height: Self.grid)
        PetToyArt.boxBack({ out.fill($0, $1, $2, $3, $4) }, x, y)
        out.draw(cat, dy: duck) { $1 < y - 13 || ($1 < y - 1 && (x - 18..<x + 18).contains($0)) }
        PetToyArt.boxFront({ out.fill($0, $1, $2, $3, $4) }, x, y)
        return out.cgImage
    }

    private func drawn(_ pose: PetPose, frame: Int, flip: Bool, look: PetLook) -> PixelGrid {
        var pose = pose, frame = max(0, frame)
        switch look {
        case .dead: pose = .sit
        case .frozen: pose = .sit; frame = 10
        case .dying where ![.drag, .purrlie, .purrlieLeft, .eat, .bath].contains(pose): pose = .limp; frame = frame * 2 / 5
        default: break
        }
        frame %= Self.frames
        let row = PetPose.allCases.firstIndex(of: pose)!
        var cat = sheet.cut(x: frame * Self.grid, y: row * Self.grid, size: Self.grid, flip: flip)
        let turn = Double(frame) / Double(Self.frames)

        switch look {
        case .normal: break
        case .dirty:
            cat.tint { x, y, c in
                c.mix(112, 92, 70, 0.22)
                if (x * 7 + y * 13) % 19 == 0 || (x * 5 + y * 11) % 31 < 2 { c.mix(84, 62, 42, 0.85) }
            }
        case .dying:
            cat.tint { _, _, c in
                let g = c.r * 0.3 + c.g * 0.6 + c.b * 0.1
                c.mix(g, g, g + 8, 0.65)
            }
        case .frozen: cat.tint { _, _, c in c.mix(120, 190, 230, 0.5) }
        case .dead: cat.tint { _, _, c in c.mix(235, 245, 255, 0.62) }
        }

        // Alasnya baris 69, tengahnya kolom 40 — sama dengan contoh
        var out = PixelGrid(width: Self.grid, height: Self.grid)
        if look != .dead, look != .frozen, pose != .drag, pose != .peek { out.fill(26, 68, 28, 2, 0x000000, 0.2) }
        let lift = look == .dead ? 2 + Int((sin(turn * 2 * .pi) * 1.4).rounded()) : 0
        out.draw(cat, dy: -lift, alpha: look == .dead ? 0.65 : 1)

        switch look {
        case .dirty:
            for k in 0..<3 { // garis bau
                let q = (turn + Double(k) / 3).truncatingRemainder(dividingBy: 1)
                for j in 0..<4 { out.fill(26 + k * 13 + j % 2, 19 - Int((q * 8).rounded()) - j, 1, 1, 0x8a9a4a, 1 - q) }
            }
        case .dead: // halo
            let y = max(0, cat.top - 4 - lift)
            out.fill(34, y, 12, 1, 0xffe27a); out.fill(34, y + 3, 12, 1, 0xffe27a)
            out.fill(32, y + 1, 2, 2, 0xffe27a); out.fill(46, y + 1, 2, 2, 0xffe27a)
        case .frozen: // balok es
            let (x, y, w, h) = (13, 15, 62, 56)
            out.fill(x, y, w, h, 0xa9defa, 0.42)
            out.fill(x, y, w, 1, 0xe9f9ff); out.fill(x, y, 1, h, 0xe9f9ff)
            out.fill(x + 5, y + 5, 2, 12, 0xe9f9ff); out.fill(x + 9, y + 5, 2, 6, 0xe9f9ff)
            out.fill(x + w - 8, y + h - 14, 2, 8, 0xe9f9ff)
            out.fill(x + w - 1, y, 1, h, 0x6fb6dc); out.fill(x, y + h - 1, w, 1, 0x6fb6dc)
        case .normal, .dying: break
        }
        return out
    }
}

// MARK: - Piksel mentah (RGBA premultiplied, baris 0 = atas)

struct PixelColor {
    var r, g, b: Double
    mutating func mix(_ r2: Double, _ g2: Double, _ b2: Double, _ k: Double) {
        r += (r2 - r) * k; g += (g2 - g) * k; b += (b2 - b) * k
    }
}

struct PixelGrid {
    let width, height: Int
    var data: [UInt8]

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        data = [UInt8](repeating: 0, count: width * height * 4)
    }

    init?(_ image: CGImage) {
        self.init(width: image.width, height: image.height)
        let (w, h) = (width, height)
        let ok = data.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
    }

    /// Baris paling atas yang ada gambarnya
    var top: Int { (0..<height).first { y in (0..<width).contains { data[(y * width + $0) * 4 + 3] > 0 } } ?? 0 }

    func cut(x: Int, y: Int, size: Int, flip: Bool) -> PixelGrid {
        var out = PixelGrid(width: size, height: size)
        for j in 0..<size {
            for i in 0..<size {
                let from = ((y + j) * width + x + (flip ? size - 1 - i : i)) * 4, to = (j * size + i) * 4
                for k in 0..<4 { out.data[to + k] = data[from + k] }
            }
        }
        return out
    }

    /// Cuma piksel yang terisi (di lembar aslinya alpha selalu 0 atau 255)
    mutating func tint(_ change: (Int, Int, inout PixelColor) -> Void) {
        for i in stride(from: 0, to: data.count, by: 4) where data[i + 3] > 0 {
            var c = PixelColor(r: Double(data[i]), g: Double(data[i + 1]), b: Double(data[i + 2]))
            change(i / 4 % width, i / 4 / width, &c)
            data[i] = UInt8(min(255, max(0, c.r)))
            data[i + 1] = UInt8(min(255, max(0, c.g)))
            data[i + 2] = UInt8(min(255, max(0, c.b)))
        }
    }

    private mutating func blend(_ i: Int, _ src: (Double, Double, Double), _ a: Double) {
        data[i] = UInt8(src.0 * a + Double(data[i]) * (1 - a))
        data[i + 1] = UInt8(src.1 * a + Double(data[i + 1]) * (1 - a))
        data[i + 2] = UInt8(src.2 * a + Double(data[i + 2]) * (1 - a))
        data[i + 3] = UInt8(255 * a + Double(data[i + 3]) * (1 - a))
    }

    mutating func fill(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ rgb: Int, _ alpha: Double = 1) {
        let c = (Double(rgb >> 16 & 255), Double(rgb >> 8 & 255), Double(rgb & 255))
        for j in max(0, y)..<max(0, y, min(height, y + h)) {
            for i in max(0, x)..<max(0, x, min(width, x + w)) { blend((j * width + i) * 4, c, alpha) }
        }
    }

    mutating func draw(_ other: PixelGrid, dy: Int, alpha: Double = 1, where shown: (Int, Int) -> Bool = { _, _ in true }) {
        for y in 0..<height where (0..<other.height).contains(y - dy) {
            for x in 0..<width where shown(x, y) {
                let s = ((y - dy) * width + x) * 4, d = (y * width + x) * 4
                let a = Double(other.data[s + 3]) / 255 * alpha
                guard a > 0 else { continue }
                for k in 0..<3 { data[d + k] = UInt8(Double(other.data[s + k]) * alpha + Double(data[d + k]) * (1 - a)) }
                data[d + 3] = UInt8(255 * a + Double(data[d + 3]) * (1 - a))
            }
        }
    }

    var cgImage: CGImage? {
        guard let provider = CGDataProvider(data: Data(data) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
