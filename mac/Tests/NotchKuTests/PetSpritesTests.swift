import CoreGraphics
import Foundation
import Testing
@testable import NotchKu

@MainActor
struct PetSpritesTests {
    static let folder = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Support/Pet")

    private static var loaded: [PetBreed: PetSprites] = [:]
    /// Tiap lembar cukup dimuat sekali: tes lain ikut antre di main thread
    static func sprites(_ b: PetBreed) throws -> PetSprites {
        if let s = loaded[b] { return s }
        let s = try #require(PetSprites(breed: b, folder: folder))
        loaded[b] = s
        return s
    }

    func pixels(_ image: CGImage?) -> [UInt8] {
        var buf = [UInt8](repeating: 0, count: 80 * 80 * 4)
        guard let image else { return [] }
        CGContext(data: &buf, width: 80, height: 80, bitsPerComponent: 8, bytesPerRow: 320,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            .draw(image, in: CGRect(x: 0, y: 0, width: 80, height: 80))
        return buf
    }

    @Test(arguments: PetBreed.allCases) func everyPoseHasPixels(_ b: PetBreed) throws {
        let s = try Self.sprites(b)
        for p in PetPose.allCases {
            let px = pixels(s.image(p, frame: 0, flip: false, look: .normal))
            #expect(stride(from: 3, to: px.count, by: 4).filter { px[$0] > 0 }.count > 150, "\(p)")
        }
    }

    @Test func frameWrapsAndMissingFolderIsNil() throws {
        let s = try Self.sprites(.oren)
        let one = pixels(s.image(.walk, frame: 1, flip: false, look: .normal))
        #expect(pixels(s.image(.walk, frame: 31, flip: false, look: .normal)) == one)
        #expect(pixels(s.image(.walk, frame: 5, flip: false, look: .normal)) != one)
        #expect(PetSprites(breed: .oren, folder: URL(fileURLWithPath: "/tidak/ada")) == nil)
    }

    @Test func flipMirrors() throws {
        let s = try Self.sprites(.oren)
        let a = pixels(s.image(.walk, frame: 1, flip: false, look: .normal))
        let b = pixels(s.image(.walk, frame: 1, flip: true, look: .normal))
        var mismatches = 0
        for y in 0..<80 {
            for x in 0..<80 {
                let left = a[(y * 80 + x) * 4 + 3], right = b[(y * 80 + 79 - x) * 4 + 3]
                if left != right { mismatches += 1 }
            }
        }
        #expect(mismatches == 0 && a != b)
    }

    @Test func looksChangePixels() throws {
        let s = try Self.sprites(.siam)
        let n = pixels(s.image(.sit, frame: 1, flip: false, look: .normal))
        for l in [PetLook.dirty, .dying, .frozen, .dead] {
            #expect(pixels(s.image(.sit, frame: 1, flip: false, look: l)) != n)
        }
    }

    @Test func lookFollowsState() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var s = PetState(name: "Mochi", breed: .tiga, now: now)
        #expect(s.look == .normal)
        s.needs.clean = 10; #expect(s.look == .dirty)
        s.needs.full = 0; #expect(s.look == .dying)
        s.setFrozen(true, at: now); #expect(s.look == .frozen)
        s.life = .dead; #expect(s.look == .dead)
    }

    // MARK: Kardus & mainan

    private func alpha(_ px: [UInt8], _ x: Int, _ y: Int) -> UInt8 { px[(y * 80 + x) * 4 + 3] }

    /// Alasnya baris 72, bibirnya baris 59, lipatannya melebar sampai kolom 14…65
    @Test(arguments: PetBreed.allCases) func boxHidesTheCatBelowItsRim(_ b: PetBreed) throws {
        let s = try Self.sprites(b)
        for p in [PetPose.sit, .sleep, .purrlie, .claw, .roll, .purr] {
            for flip in [false, true] {
                let px = pixels(s.boxed(p, frame: 3, flip: flip, look: .normal, duck: 0))
                let stray = (59..<80).flatMap { y in (0..<80).map { ($0, y) } }
                    .filter { x, y in (x < 14 || x > 65 || y > 71) && alpha(px, x, y) > 0 }
                #expect(stray.isEmpty, "\(b) \(p)")
                // lakban di dinding depannya nggak ketutup kucing
                #expect(Array(px[(65 * 80 + 40) * 4..<(65 * 80 + 40) * 4 + 3]) == [0xd8, 0xb0, 0x7a])
            }
        }
    }

    @Test(arguments: PetBreed.allCases) func duckingLeavesOnlyTheTopOfHisHead(_ b: PetBreed) throws {
        let s = try Self.sprites(b)
        func above(_ duck: Int) -> Int {
            let px = pixels(s.boxed(.sit, frame: 0, flip: false, look: .normal, duck: duck))
            return (0..<55).reduce(0) { n, y in n + (0..<80).filter { alpha(px, $0, y) > 0 }.count }
        }
        #expect(above(12) < above(0) * 3 / 4 && above(12) > 100)
    }

    @Test func everyToyHasAPicture() throws {
        let looks: [PetToyLook] = [.ball, .mouse(flip: false, tail: nil), .mouse(flip: true, tail: 3), .wand(dir: 1, dx: 0, dy: 24),
                                   .wand(dir: -1, dx: -30, dy: 20), .wandDown(dir: 1), .box]
        var seen = Set<Data>()
        for look in looks {
            let image = try #require(PetToyArt.image(look))
            #expect(image.width == PetToyArt.grid && image.height == PetToyArt.grid)
            let data = try #require(image.dataProvider?.data as Data?)
            #expect(stride(from: 3, to: data.count, by: 4).filter { data[$0] > 0 }.count > 40, "\(look)")
            seen.insert(data)
        }
        #expect(seen.count == looks.count)
    }

    /// Sejauh apa pun bulunya ketinggalan, gambarnya tetap muat di panelnya
    @Test func wandFitsItsPicture() throws {
        let r = PetToyArt.leash
        for (dx, dy) in [(r, 0), (-r, 0), (0, r), (0, -r)] {
            for dir in [1, -1] {
                let image = try #require(PetToyArt.image(.wand(dir: dir, dx: dx, dy: dy)))
                let data = try #require(image.dataProvider?.data as Data?), g = PetToyArt.grid
                func filled(_ x: Int, _ y: Int) -> Bool { data[(y * g + x) * 4 + 3] > 0 }
                #expect((0..<g).allSatisfy { !filled($0, 0) && !filled($0, g - 1) && !filled(0, $0) && !filled(g - 1, $0) })
            }
        }
    }
}
