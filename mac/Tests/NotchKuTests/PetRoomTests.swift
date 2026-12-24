import CoreGraphics
import Foundation
import Testing
@testable import NotchKu

@MainActor
struct PetRoomTests {
    @Test(arguments: AppSettings.NotchSize.allCases) func furnitureFitsEverySize(_ n: AppSettings.NotchSize) {
        let l = PetRoomLayout(size: CGSize(width: n.size.width - 44, height: n.size.height - 38 - 8 - 16 - 32))
        #expect(l.height >= 56) // kucing tertinggi muat
        let toys = PetToy.Kind.allCases.map { (l.place($0).x, l.place($0).half) }
        let all = ([(l.bed, 23), (l.post, 10), (l.bowl, 13), (l.tub, 20), (l.door, 13)] + toys).sorted { $0.0 < $1.0 }
        for (a, b) in zip(all, all.dropFirst()) { #expect(a.0 + a.1 <= b.0 - b.1) } // nggak saling nutup
        #expect(all[0].0 >= all[0].1 && l.door + 13 <= l.width)
    }

    /// Perabot yang sudah disetujui nggak boleh ikut geser gara-gara mainan baru
    @Test func approvedFurnitureStaysPut() {
        let l = PetRoomLayout(size: CGSize(width: 656, height: 132))
        let old: [Int] = [l.bed, l.post, l.bowl, l.ball, l.tub, l.door, l.window, l.shelf, l.picture], new: [Int] = [l.mouse, l.wand, l.box]
        #expect(old == [32, 78, 128, 168, 222, 300, 112, 178, 252])
        #expect(new == [150, 190, 264])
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
    func cat(_ change: (inout PetState) -> Void = { _ in }) -> PetState {
        var c = PetState(name: "Mochi", breed: .tiga, now: now)
        c.traits = PetTraits()
        change(&c)
        return c
    }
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

    // MARK: Tiang garuk, mangkuk, mainan

    let rested: (inout PetState) -> Void = { $0.needs.energy = 100 }

    @Test func scratchesThePostAfterWakingUp() {
        let s = opened(cat()), awake = cat(rested)
        run(s, 34, awake)
        #expect(s.pose == .claw && s.x == CGFloat(s.layout.post + 17) && s.flip) // menghadap tiangnya
    }

    @Test func greedyHungryCatWaitsAtTheBowl() {
        let hungry = cat { $0.traits.greedy = 100; $0.needs.full = 60; $0.needs.energy = 50 }
        let s = opened(hungry); #expect(s.pose == .sit && s.x == CGFloat(s.layout.bowl + 22))
        run(s, 60, hungry); #expect(s.pose == .sit && s.x == CGFloat(s.layout.bowl + 22))
        run(s, 30, cat { $0.traits.greedy = 100; $0.needs.full = 100; $0.needs.energy = 50 })
        #expect(s.pose == .sleep && s.x == CGFloat(s.layout.bed)) // kenyang → tidur
    }

    /// Menggaruk tiang & menepuk bulu posenya sama, jadi tempatnya ikut dibandingkan
    @Test func wandCountsEvenRightAfterThePost() {
        let s = scene(), m = manager(); var n = 0
        s.serve(s.layout.post + 17, .claw, seconds: 60, flip: true, pet: m) { n += 1 }
        run(s, 8, cat()); #expect(s.pose == .claw && s.flip)
        s.serve(s.layout.post + 17, .claw, seconds: 60, flip: true, pet: m) { n += 1 }; #expect(n == 1)
        s.serve(s.layout.wand - 13, .claw, seconds: 60, pet: m) { n += 1 }; #expect(n == 2)
        run(s, 8, cat()); #expect(s.pose == .claw && !s.flip && s.x == CGFloat(s.layout.wand - 13))
    }

    func boxed(_ c: PetState) -> PetRoomScene {
        let s = scene(); s.climbIn(pet: manager())
        for _ in 0..<100 where s.stay == nil { s.step(0.1, c) }
        return s
    }

    @Test func hopsIntoTheBoxAndComesOutAgain() {
        let c = cat(rested), s = boxed(c)
        #expect(s.stay != nil && s.x == CGFloat(s.layout.box) && s.lift == 0)
        run(s, 40, c); #expect(s.stay != nil)
        run(s, 20, c); #expect(s.stay == nil && s.x != CGFloat(s.layout.box))
    }

    @Test func clickingTheBoxCountsOnce() {
        let s = scene(), m = manager(), c = cat(rested), happy = m.state!.needs.happy
        s.climbIn(pet: m); s.climbIn(pet: m); #expect(m.state?.needs.happy == happy + 5)
        run(s, 6, c); s.climbIn(pet: m); #expect(s.stay != nil && m.state?.needs.happy == happy + 5)
    }

    @Test func takingTheBoxOutLeavesHimSitting() {
        let c = cat(rested), s = boxed(c)
        s.step(0.1, c, boxHere: false)
        #expect(s.stay == nil && s.pose == .sit)
        // kardusnya diambil waktu dia masih jalan ke sana
        let late = scene(); late.climbIn(pet: manager())
        for _ in 0..<80 { late.step(0.1, c, boxHere: false); #expect(late.stay == nil && late.lift == 0) }
    }

    @Test func hiddenCatPopsUpWhenTheCursorComesNear() {
        for (cheeky, pose) in [(0.0, PetPose.sit), (90, .claw)] {
            let c = cat { $0.needs.energy = 100; $0.traits.cheeky = cheeky }, s = boxed(c)
            for _ in 0..<200 where s.stay?.duck != 12 { s.step(0.1, c) }
            #expect(s.stay?.duck == 12)
            _ = s.hover(CGPoint(x: s.x - 10, y: CGFloat(s.layout.base - 20))); s.step(0.1, c)
            #expect(s.stay?.duck == 0 && s.pose == pose && s.flip == (pose == .claw))
        }
    }

    @Test func tiredCatSleepsInTheBoxAndStaysLyingWhenPetted() {
        let c = cat { $0.needs.energy = 20 }, s = boxed(c)
        run(s, 3, c); #expect(s.pose == .sleep && s.stay?.duck == -8)
        var pets = 0
        for i in 0..<24 {
            let phase = CGFloat(i % 8), x = phase < 4 ? phase * 7 : (8 - phase) * 7
            if s.hover(CGPoint(x: s.x - 14 + x, y: 40)) { pets += 1 }
            s.step(1 / 30, c)
        }
        #expect(pets == 1 && s.pose.isLying && s.stay?.duck == -8)
        s.follow(.roll); run(s, 4, c)
        #expect(s.pose == .sleep && s.stay != nil)
    }

    /// Beku, sekarat, atau pergi ke perabot lain → dia nggak ketinggalan di dalam kardus
    @Test func leavesTheBoxForEverythingElse() {
        for change in [{ (s: inout PetState) in s.life = .dead }, { $0.life = .frozen }, { $0.needs.full = 0 }] {
            let s = boxed(cat(rested)); s.step(0.1, cat(change)); #expect(s.stay == nil)
        }
        let c = cat(rested), s = boxed(c)
        s.serve(s.layout.bowl, .eat, seconds: 4, pet: manager()) {}; #expect(s.stay == nil)
        let t = boxed(c); t.wentOut(); #expect(t.stay == nil)
        t.cameIn(); #expect(t.stay == nil && t.lift == 0)
    }

    /// Diseret: bagian bawah = mainannya, badannya = dia, walau dia lagi berdiri di depannya
    @Test func draggingPicksWhatIsUnderTheCursor() {
        let s = scene(), l = s.layout, b = CGFloat(l.base)
        for k in PetToy.Kind.allCases { #expect(s.toy(at: CGPoint(x: CGFloat(l.place(k).x), y: b - 5), catHome: true) == k) }
        s.cameIn(); run(s, 0.1, cat())
        let wandTop = CGPoint(x: CGFloat(l.wand), y: b - 30)
        #expect(s.toy(at: wandTop, catHome: true) == .wand)
        s.go(to: l.wand, then: .sit, seconds: 60); run(s, 9, cat())
        #expect(s.x == CGFloat(l.wand) && s.toy(at: wandTop, catHome: true) == nil && s.toy(at: wandTop, catHome: false) == .wand)
        let c = cat(rested), inBox = boxed(c), x = CGFloat(l.box)
        #expect(inBox.toy(at: CGPoint(x: x, y: b - 8), catHome: true) == .box)
        #expect(inBox.toy(at: CGPoint(x: x, y: b - 18), catHome: true) == nil)
        #expect(s.toy(at: CGPoint(x: CGFloat(l.tub), y: b - 5), catHome: true) == nil)
    }

    /// Sepuluh menit untuk tiap sifat: nggak pernah keluar kamar, dan di kardus selalu pas di kardusnya
    @Test func neverLosesHisPlace() {
        let m = manager()
        for (seed, template) in PetTemplate.allCases.enumerated() {
            var poses = Set<PetPose>()
            let s = PetRoomScene(layout: PetRoomLayout(size: CGSize(width: 516, height: 86)), random: dice(UInt64(seed + 1)))
            var c = cat(rested); c.traits = template.traits(.oren)
            for i in 0..<6_000 {
                if i % 1_500 == 0 { s.climbIn(pet: m) }
                s.step(0.1, c, boxHere: i % 4_000 < 3_000)
                poses.insert(s.pose)
                guard s.x >= 0, s.x <= CGFloat(s.layout.width), s.stay == nil || s.x == CGFloat(s.layout.box) else {
                    Issue.record("\(template) langkah \(i): x \(s.x)"); return
                }
            }
            #expect(poses.isSuperset(of: [.walk, .claw, .run, .sit]), "\(template) \(poses)")
        }
    }
}
