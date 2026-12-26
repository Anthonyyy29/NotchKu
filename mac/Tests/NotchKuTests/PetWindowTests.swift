import AppKit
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
        let sprites = try PetSpritesTests.sprites(.tiga)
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

/// Begitu layar fullscreen ditutup, macOS mencabut jendela yang lagi sembunyi dari semua desktop, dan habis itu
/// jendelanya nggak bisa kelihatan lagi. Jadi nggak boleh ada jendela kucing/mainan yang sembunyi.
@MainActor
@Suite(.serialized)
struct PetPanelTests {
    /// Jauh di luar layar, biar kucingnya nggak nongol di layar yang menjalankan tes
    private static let bounds = CGRect(x: -20_000, y: -20_000, width: 800, height: 600)
    private let pet: PetManager
    private let window: PetWindow

    init() {
        _ = NSApplication.shared
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("pet-jendela-\(UUID().uuidString)/pet.json")
        let pet = PetManager(file: file, mind: PetMind(chooser: nil), art: PetSpritesTests.folder)
        pet.setScreen(Self.bounds, door: CGPoint(x: Self.bounds.midX, y: Self.bounds.maxY))
        pet.setEnabled(true)
        pet.adopt(name: "Mochi", breed: .oren)
        self.pet = pet
        window = PetWindow(pet: pet, notchFrame: { Self.bounds.offsetBy(dx: -5000, dy: 0) }, music: { false })
    }

    /// Semua jendela kucing & mainan yang ada: nomor → kelihatan. (Pool-nya biar tes ini nggak ikut menahan jendelanya.)
    private var panels: [Int: Bool] {
        autoreleasepool {
            Dictionary(uniqueKeysWithValues: NSApplication.shared.windows.filter { $0 is PetPanel }.map { ($0.windowNumber, $0.isVisible) })
        }
    }
    private var visible: Int { panels.values.filter { $0 }.count }

    /// Jendelanya digerakkan timer di RunLoop utama, jadi itu yang diputar
    private func until(seconds: Double = 2, _ done: () -> Bool = { false }) {
        let end = Date() + seconds
        while !done(), Date() < end { RunLoop.main.run(until: Date() + 0.02) }
    }

    /// Fitur dimatikan → semuanya hilang, jadi tes berikutnya mulai bersih
    private func close() {
        pet.setEnabled(false)
        until { panels.isEmpty }
        #expect(panels.isEmpty)
    }

    @Test func catAtHomeHasNoWindow() {
        pet.goOut()
        until { visible == 1 }
        #expect(Array(panels.values) == [true])

        pet.callHome()
        until { !pet.isOut && panels.isEmpty }
        #expect(!pet.isOut && panels.isEmpty)

        pet.goOut()
        until { visible == 1 }
        #expect(Array(panels.values) == [true])
        close()
    }

    @Test func fetchedToyHasNoWindow() {
        pet.grabToy(.ball, at: CGPoint(x: Self.bounds.midX, y: Self.bounds.midY))
        until { visible == 2 }
        #expect(Array(panels.values) == [true, true]) // kucing & bola

        pet.fetchToy()
        until { panels.count == 1 }
        #expect(Array(panels.values) == [true])
        close()
    }

    @Test func screenSleepLeavesHisWindowAlone() {
        pet.goOut()
        until { visible == 1 }
        let before = panels
        #expect(Array(before.values) == [true])
        let center = NSWorkspace.shared.notificationCenter

        center.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        until(seconds: 0.2)
        #expect(panels == before)

        center.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        until(seconds: 0.2)
        #expect(panels == before)
        close()
    }
}
