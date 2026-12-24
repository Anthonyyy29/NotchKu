import CoreGraphics
import Foundation
import Testing
@testable import NotchKu

@MainActor
struct PetRoomTests {
    @Test(arguments: AppSettings.NotchSize.allCases) func furnitureFitsEverySize(_ n: AppSettings.NotchSize) {
        let l = PetRoomLayout(size: CGSize(width: n.size.width - 44, height: n.size.height - 38 - 8 - 16 - 32))
        #expect(l.height >= 56) // kucing tertinggi muat
        #expect(l.door + 13 <= l.width && l.tub + 20 < l.door - 13 && l.bowl + 13 < l.ball - 8)
    }

    @Test(arguments: AppSettings.NotchSize.allCases) func eightTabsFit(_ n: AppSettings.NotchSize) {
        let (w, s) = ExpandedView.tabLayout(count: 8, expandedWidth: n.size.width, notchWidth: 200)
        #expect(8 * w + 7 * s <= (n.size.width - 44 - 200) / 2)
    }

    // MARK: Kucing di kamar

    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func scene() -> PetRoomScene {
        PetRoomScene(layout: PetRoomLayout(size: CGSize(width: 656, height: 132)), random: { 0.5 })
    }
    func cat() -> PetState { PetState(name: "Mochi", breed: .tiga, now: now) }
    func run(_ s: PetRoomScene, _ seconds: Double, _ state: PetState) {
        for _ in 0..<Int(seconds * 10) { s.step(0.1, state) }
    }

    @Test func walksToFurnitureBeforeActing() {
        let s = scene(); var done = false
        s.go(to: s.layout.bowl, then: .eat, seconds: 4) { done = true }
        run(s, 0.3, cat()); #expect(!done && s.pose == .walk)
        run(s, 8, cat()); #expect(done)
    }

    @Test func rubbingInRoomPetsAndLyingStaysLying() {
        let s = scene(); s.play(.sleep, seconds: 60); run(s, 0.1, cat())
        var pets = 0
        for i in 0..<24 {
            let phase = CGFloat(i % 8), x = phase < 4 ? phase * 7 : (8 - phase) * 7
            if s.hover(CGPoint(x: s.x - 14 + x, y: 40)) { pets += 1 }
            s.step(1 / 30, cat())
        }
        #expect(pets == 1 && s.pose.isLying)
    }

    @Test func stuckCatsStayPut() {
        for change in [{ (s: inout PetState) in s.life = .dead }, { $0.life = .frozen }, { $0.needs.full = 0 }] {
            var c = cat(); change(&c)
            let s = scene(); run(s, 1, c); let x = s.x
            s.go(to: s.layout.door, then: .sit, seconds: 1) { Issue.record("harusnya nggak jalan") }
            run(s, 20, c); #expect(s.x == x)
        }
    }

    @Test func cagedCatWaitsAtDoor() {
        var c = cat(); c.setCaged(true); let s = scene(); run(s, 15, c)
        #expect(s.x == CGFloat(s.layout.door - 26))
    }

    // MARK: Rawat dihitung begitu diklik

    func manager() -> PetManager {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("pet-room-\(UUID().uuidString)/pet.json")
        let m = PetManager(file: file, clock: { [now] in now }, mind: PetMind(chooser: nil))
        m.setScreen(CGRect(x: 0, y: 0, width: 1440, height: 900), door: CGPoint(x: 720, y: 868))
        m.setEnabled(true); m.adopt(name: "Mochi", breed: .tiga)
        return m
    }

    @Test func careCountsOnClickNotOnArrival() {
        let s = scene(), m = manager(); var fed = 0
        s.serve(s.layout.bowl, .eat, seconds: 4, pet: m) { fed += 1 }
        #expect(fed == 1)
        s.serve(s.layout.bowl, .eat, seconds: 4, pet: m) { fed += 1 } // masih jalan ke sana
        run(s, 8, cat())
        #expect(fed == 1)
    }

    @Test func careWhileOutCallsHimHomeThenShowsIt() throws {
        let s = scene(), m = manager(); var fed = 0
        m.goOut()
        s.serve(s.layout.bowl, .eat, seconds: 60, pet: m) { fed += 1 }
        #expect(fed == 1 && m.motion?.goal == .home)
        s.cameIn(); run(s, 10, cat())
        #expect(s.pose == .eat)
    }

    @Test func leavingForgetsOldErrands() {
        let s = scene()
        s.go(to: s.layout.door, then: .sit, seconds: 1, leaving: true) { Issue.record("keluar lagi sendiri") }
        s.wentOut(); s.cameIn(); run(s, 10, cat())
    }

    @Test func dyingCatGoesLimpAgainAfterPetting() {
        var c = cat(); c.needs.full = 0
        let s = scene(); s.play(.roll, seconds: 2); run(s, 4, c)
        #expect(s.pose == .limp)
    }

    // MARK: Istirahat kelihatan sebagai tidur

    func opened(_ c: PetState) -> PetRoomScene {
        PetRoomScene(layout: PetRoomLayout(size: CGSize(width: 656, height: 132)), state: c, random: { 0.5 })
    }

    @Test func tiredCatIsAlreadyAsleepInBed() {
        let s = opened(cat())
        #expect(s.pose == .sleep && s.x == CGFloat(s.layout.bed))
        run(s, 120, cat()); #expect(s.pose == .sleep && s.x == CGFloat(s.layout.bed))
    }

    @Test func wakesWhenEnergyIsFull() {
        var c = cat(); let s = opened(c)
        c.needs.energy = 100; run(s, 31, c); #expect(s.pose != .sleep)
        #expect(opened(c).pose == .sit)
    }

    @Test func goesBackToBedAfterCare() {
        let s = opened(cat()), m = manager()
        s.serve(s.layout.bowl, .eat, seconds: 4, pet: m) {}
        run(s, 5, cat()); #expect(s.pose == .eat)
        run(s, 15, cat()); #expect(s.pose == .sleep && s.x == CGFloat(s.layout.bed))
    }

    @Test func stuckOrCagedCatDoesNotStartInBed() {
        for change in [{ (s: inout PetState) in s.life = .dead }, { $0.life = .frozen }, { $0.needs.full = 0 }, { $0.setCaged(true) }] {
            var c = cat(); change(&c)
            #expect(opened(c).pose == .sit)
        }
    }
}
