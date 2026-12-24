import CoreGraphics
import Foundation
import Testing
@testable import NotchKu

@MainActor
struct PetSpritesTests {
    static let folder = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Support/Pet")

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
        let s = try #require(PetSprites(breed: b, folder: Self.folder))
        for p in PetPose.allCases {
            let px = pixels(s.image(p, frame: 0, flip: false, look: .normal))
            #expect(stride(from: 3, to: px.count, by: 4).filter { px[$0] > 0 }.count > 150, "\(p)")
        }
    }

    @Test func frameWrapsAndMissingFolderIsNil() throws {
        let s = try #require(PetSprites(breed: .oren, folder: Self.folder))
        let one = pixels(s.image(.walk, frame: 1, flip: false, look: .normal))
        #expect(pixels(s.image(.walk, frame: 31, flip: false, look: .normal)) == one)
        #expect(pixels(s.image(.walk, frame: 5, flip: false, look: .normal)) != one)
        #expect(PetSprites(breed: .oren, folder: URL(fileURLWithPath: "/tidak/ada")) == nil)
    }

    @Test func flipMirrors() throws {
        let s = try #require(PetSprites(breed: .oren, folder: Self.folder))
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
        let s = try #require(PetSprites(breed: .siam, folder: Self.folder))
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
}
