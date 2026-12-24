import CoreGraphics
import Testing
@testable import NotchKu

@MainActor
struct PetWindowTests {
    @Test func notchOpensLikeADoor() {
        #expect(NotchViewModel.insetsWithDoor((0, 0), open: true) == (34, 34))
        #expect(NotchViewModel.insetsWithDoor((42, 42), open: true) == (42, 42))
        #expect(NotchViewModel.insetsWithDoor((0, 0), open: false) == (0, 0))
    }

    @Test func onlyDrawnPixelsAreGrabbable() throws {
        let sprites = try #require(PetSprites(breed: .tiga, folder: PetSpritesTests.folder))
        let image = try #require(sprites.image(.sit, frame: 5, flip: false, look: .normal))
        let size: CGFloat = 160
        // titik dari kiri-bawah panel 160 pt
        #expect(PetWindow.isDrawn(image, at: CGPoint(x: 80, y: 50), panel: size)) // badan
        #expect(!PetWindow.isDrawn(image, at: CGPoint(x: 10, y: 150), panel: size)) // pojok kosong
        #expect(!PetWindow.isDrawn(image, at: CGPoint(x: 30, y: 60), panel: size)) // samping badan
        #expect(!PetWindow.isDrawn(image, at: CGPoint(x: -5, y: 500), panel: size))
    }

    @Test func timerOnlyRunsWhenNeeded() {
        #expect(PetWindow.rate(visible: false, busy: false, asleep: false) == 0)
        #expect(PetWindow.rate(visible: true, busy: false, asleep: true) == 4)
        #expect(PetWindow.rate(visible: true, busy: false, asleep: false) == 10)
        #expect(PetWindow.rate(visible: true, busy: true, asleep: true) == 30)
    }

    @Test func everyPoseStartsFromItsFirstFrame() {
        var c = PetFrameClock()
        #expect(c.frame(.walk, at: 7.05) == 0)
        #expect(c.frame(.walk, at: 7.55) == 5)
        #expect(c.frame(.peek, at: 9.2) == 0) // ngintip harus mulai dari kepala muncul
        #expect(c.frame(.peek, at: 10.25) == 10)
    }

    @Test func doorShowsOnMacsWithoutNotch() {
        #expect(NotchViewModel.hidesIsland(idle: true, dragging: false))
        #expect(!NotchViewModel.hidesIsland(idle: true, dragging: true))
        #expect(!NotchViewModel.hidesIsland(idle: false, dragging: false))
    }
}
