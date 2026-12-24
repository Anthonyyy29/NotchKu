import CoreGraphics
import Foundation

// MARK: - Gambar mainan, dipakai di layar dan di kamar

/// Kotak (x, y, lebar, tinggi, warna); y ke bawah
typealias PetPlot = (Int, Int, Int, Int, Int) -> Void

/// Mainan di layar seperti yang kelihatan sekarang. Masih sama → nggak usah digambar lagi
enum PetToyLook: Equatable {
    case ball
    /// `tail` = langkah goyang ekornya (10/detik), nil = diam
    case mouse(flip: Bool, tail: Int?)
    /// Dipegang; dx, dy = letak bulunya dari ujung tongkat
    case wand(dir: Int, dx: Int, dy: Int)
    case wandDown(dir: Int)
    case box
}

enum PetToyArt {
    /// Titik mainannya di tengah gambar: bola & bulu = tengahnya, tikus & kardus = alasnya, tongkat dipegang = ujungnya
    static let grid = 104
    /// Panjang tali tongkatnya, biar bulunya selalu muat di gambar
    static let leash = 44

    static func image(_ look: PetToyLook) -> CGImage? {
        var g = PixelGrid(width: grid, height: grid)
        let c = grid / 2
        let p: PetPlot = { g.fill($0, $1, $2, $3, $4) }
        switch look {
        case .ball: ball(p, c, c)
        case .mouse(let flip, let tail): mouse(p, c, c, flip: flip, tail: tail.map { Double($0) / 10 })
        case .wand(let dir, let dx, let dy): wand(p, hand: (c - 14 * dir, c + 14), tip: (c, c), feather: (c + dx, c + dy))
        case .wandDown(let dir): wand(p, hand: (c - 28 * dir, c + 3), tip: (c - 9 * dir, c), feather: (c, c + 3))
        case .box: boxBack(p, c, c); boxFront(p, c, c)
        }
        return g.cgImage
    }

    // MARK: Bagian-bagiannya

    static func ball(_ p: PetPlot, _ x: Int, _ y: Int) { stamp(p, ballArt, x - 5, y - 5) }

    static func mouse(_ p: PetPlot, _ x: Int, _ y: Int, flip: Bool, tail t: Double?) {
        for i in 0..<6 {
            let wag = t.map { round(sin($0 * 14 + Double(i) * 0.9) * 1.2) } ?? 0
            p(x + (flip ? 7 + i : -8 - i), y - 3 - wag, 1, 1, 0xd98a88)
        }
        stamp(p, mouseArt, x - 8, y - 8, flip: flip)
    }

    static func wand(_ p: PetPlot, hand: (Int, Int), tip: (Int, Int), feather f: (Int, Int)) {
        line(p, hand, tip, 2, 0x6b3f22)
        line(p, hand, tip, 1, 0xb07c50)
        var last = tip
        for i in 1...8 { // talinya melengkung sedikit
            let u = Double(i) / 8
            let next = (round(Double(tip.0) + Double(f.0 - tip.0) * u),
                        round(Double(tip.1) + Double(f.1 - 5 - tip.1) * u + sin(u * .pi) * 3))
            line(p, last, next, 1, 0x5b4a44)
            last = next
        }
        stamp(p, featherArt, f.0 - 5, f.1 - 5)
    }

    /// Dinding belakang; kucingnya digambar di antara ini dan `boxFront`
    static func boxBack(_ p: PetPlot, _ x: Int, _ y: Int) {
        p(x - 18, y - 17, 36, 8, 0x6b4a2a); p(x - 17, y - 16, 34, 7, 0x8a6238)
    }

    static func boxFront(_ p: PetPlot, _ x: Int, _ y: Int) {
        for i in 0..<7 { // lipatan kiri & kanan
            for left in [x - 20 - i, x + 19 + i] {
                p(left, y - 14 + i / 2, 1, 6, 0x6b4a2a)
                if i < 6 { p(left, y - 13 + i / 2, 1, 4, 0xdcb47e) }
            }
        }
        p(x - 19, y - 13, 38, 13, 0x6b4a2a); p(x - 18, y - 12, 36, 11, 0xc99a63); p(x - 18, y - 12, 36, 2, 0xdcb47e)
        p(x - 3, y - 12, 6, 11, 0xd8b07a); p(x - 18, y - 3, 36, 2, 0xb5854f)
        // gambar ikan
        p(x + 7, y - 8, 6, 3, 0xa0713e); p(x + 13, y - 9, 2, 1, 0xa0713e); p(x + 13, y - 5, 2, 1, 0xa0713e)
        p(x + 12, y - 7, 2, 1, 0xa0713e); p(x + 8, y - 7, 1, 1, 0xc99a63)
    }

    // MARK: Piksel

    private static func round(_ v: Double) -> Int { Int((v + 0.5).rounded(.down)) }

    private static func stamp(_ p: PetPlot, _ art: [String], _ x: Int, _ y: Int, flip: Bool = false) {
        for (j, row) in art.enumerated() {
            for (i, c) in row.enumerated() where c != "." { p(x + (flip ? row.count - 1 - i : i), y + j, 1, 1, ink[c]!) }
        }
    }

    private static func line(_ p: PetPlot, _ a: (Int, Int), _ b: (Int, Int), _ width: Int, _ rgb: Int) {
        let n = max(abs(b.0 - a.0), abs(b.1 - a.1), 1)
        for i in 0...n {
            let u = Double(i) / Double(n)
            p(round(Double(a.0) + Double(b.0 - a.0) * u), round(Double(a.1) + Double(b.1 - a.1) * u), width, width, rgb)
        }
    }

    private static let ink: [Character: Int] = [
        "o": 0x3a3c44, "b": 0x98a3b3, "l": 0xc9d1dc, "k": 0xe8c15a, "p": 0xef9a94, "e": 0x20242d, "r": 0xd9536a, "R": 0xa93349,
        "t": 0x4a8fb0, "T": 0x2c5a72, "y": 0xe8c15a, "Y": 0xa8683c, "d": 0x7c2438, "w": 0xf09aa8, "g": 0xffe27a,
    ]
    private static let ballArt = [
        "...dddd...",
        ".ddrrrrdd.",
        ".drwwrrrd.",
        "drrRRRRrrd",
        "drrrrrrrrd",
        "drrrRRRRrd",
        "drrrrrrrrd",
        ".drrrrrrd.",
        ".ddrrrrdd.",
        "...dddd...",
    ]
    private static let mouseArt = [
        "......kk........",
        ".....k..k..oo...",
        "......kk..oppo..",
        "...oooookoppooo.",
        "..obbbbbbbopbbbo",
        ".obbbbbbbbbbebbp",
        ".oblllllllbbbbo.",
        "..oooooooooooo..",
    ]
    private static let featherArt = [
        "....gg....",
        "....gg....",
        "...dTTY...",
        "..drttyY..",
        ".drrttyyY.",
        ".drrttyyY.",
        "drrdttYyyY",
        "drd.TT.YyY",
        "dd..TT..YY",
        ".....T....",
    ]
}
