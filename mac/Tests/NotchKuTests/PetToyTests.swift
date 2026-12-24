import CoreGraphics
import Foundation
import Testing
@testable import NotchKu

/// Acak, tapi selalu sama tiap dites
func dice(_ seed: UInt64) -> () -> Double {
    var s = seed &* 0x9E3779B97F4A7C15
    return { s = s &* 6364136223846793005 &+ 1442695040888963407; return Double(s >> 33) / Double(1 << 31) }
}

struct PetToyTests {
    static let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let far = PetInput(cursor: CGPoint(x: -500, y: -500))

    func cat(_ traits: PetTraits = PetTraits(), seed: UInt64 = 1) -> PetMotion {
        var m = PetMotion(at: CGPoint(x: 700, y: 300), bounds: Self.screen, door: CGPoint(x: 720, y: 900), random: dice(seed))
        m.traits = traits
        return m
    }

    @discardableResult
    func run(_ m: inout PetMotion, _ seconds: Double, _ input: PetInput? = nil,
             each: (PetMotion) -> Void = { _ in }) -> [PetMotionEvent] {
        var events: [PetMotionEvent] = []
        for _ in 0..<Int(seconds * 30) {
            events += m.step(1 / 30, input: input ?? far)
            each(m)
        }
        return events
    }

    /// Jalan sampai syaratnya kena, maks 3 menit
    func run(_ m: inout PetMotion, _ input: PetInput? = nil, until done: (PetMotion) -> Bool) {
        for _ in 0..<5400 where !done(m) { _ = m.step(1 / 30, input: input ?? far) }
    }

    /// Gosok bolak-balik di badannya
    func rub(_ m: inout PetMotion, tired: Bool = false) -> [PetMotionEvent] {
        let at = m.pos
        var events: [PetMotionEvent] = []
        for i in 0..<26 {
            let phase = Double(i).truncatingRemainder(dividingBy: 16) / 8, x = phase < 1 ? phase : 2 - phase
            var input = PetInput(cursor: CGPoint(x: at.x - 15 + 30 * x, y: at.y + 40))
            input.tired = tired
            events += m.step(1 / 30, input: input)
        }
        return events
    }

    // MARK: Tikus, bola, tongkat

    @Test(arguments: [PetToy.Kind.ball, .mouse, .wand]) func playsUntilHeIsTiredAndTheToyStays(_ kind: PetToy.Kind) {
        for (t, hits) in [(PetTraits(), 6), (PetTemplate.lively.traits(.oren), 11), (PetTemplate.lazy.traits(.oren), 3)] {
            for seed in 1...5 {
                var m = cat(t, seed: UInt64(seed))
                m.toy = PetToy(kind, at: CGPoint(x: 1000, y: 400), held: kind == .wand)
                let swats = run(&m, 120).filter { $0 == .swat }.count
                #expect(swats == hits, "\(kind) \(seed)")
                #expect(m.toy?.kind == kind && m.toy?.done == true)
            }
        }
    }

    @Test func mouseIsPinnedThenGetsAway() {
        var m = cat(); m.toy = PetToy(.mouse, at: CGPoint(x: 1000, y: 300))
        var pinned = 0
        run(&m) { m in
            if m.pose == .pounce, m.toy!.vel == .zero { pinned += 1 }
            return m.toy!.hits == 1
        }
        #expect(m.toy!.hits == 1 && pinned > 18) // ditahan 0,8 detik
        let from = m.toy!.pos
        run(&m, 0.5)
        #expect(hypot(m.toy!.pos.x - from.x, m.toy!.pos.y - from.y) > 120)
    }

    @Test func mouseRestsWhenNobodyChasesIt() {
        var m = cat(); m.toy = PetToy(.mouse, at: CGPoint(x: 1000, y: 300))
        for _ in 0..<60 { m.moveToy(1 / 30, chased: false) }
        #expect(m.toy!.pos == CGPoint(x: 1000, y: 300))
    }

    @Test func batsTheFeatherStandingAndPouncesOnTheFloor() {
        for (y, wanted, never) in [(400.0, PetPose.claw, PetPose.pounce), (30, .pounce, .claw)] {
            var m = cat(); m.toy = PetToy(.wand, at: CGPoint(x: 900, y: y), held: true)
            var seen = Set<PetPose>()
            run(&m, 20) { seen.insert($0.pose) }
            #expect(seen.contains(wanted) && !seen.contains(never), "\(y)")
        }
    }

    @Test func releasedWandLiesStill() {
        var m = cat(); m.toy = PetToy(.wand, at: CGPoint(x: 900, y: 880), held: true)
        run(&m, 1); m.dropToy(velocity: CGVector(dx: 800, dy: 800)); run(&m, 0.1)
        let at = m.toy!.pos
        #expect(!run(&m, 20).contains(.swat))
        #expect(m.toy!.pos == at && Self.screen.contains(m.toy!.grip))
    }

    /// Selang gambar 0,3 detik dan tangannya loncat-loncat
    @Test func stalledMacKeepsTheFeatherOnItsString() {
        var t = PetToy(.wand, at: CGPoint(x: 200, y: 300), held: true)
        for i in 0..<60 {
            t.carry(to: CGPoint(x: i % 2 == 0 ? 1300 : 100, y: i % 3 == 0 ? 850 : 60))
            t.move(0.3, in: Self.screen, chased: true, random: { 0.5 })
            guard case .wand(_, let dx, let dy) = t.look(at: 0) else { Issue.record("bukan tongkat"); return }
            #expect(hypot(Double(dx), Double(dy)) <= Double(PetToyArt.leash) + 1)
        }
        for _ in 0..<20 { t.move(0.3, in: Self.screen, chased: true, random: { 0.5 }) }
        #expect(hypot(t.vel.dx, t.vel.dy) < 20)
    }

    // MARK: Kardus

    static let spot = CGPoint(x: 1000, y: 200)
    /// Sudah di dalam kardus
    func boxed(_ traits: PetTraits = PetTraits(), seed: UInt64 = 1) -> PetMotion {
        var m = cat(traits, seed: seed); m.toy = PetToy(.box, at: Self.spot)
        run(&m) { $0.stay != nil }
        return m
    }

    @Test func hopsInHidesAndLeaves() {
        var ducks = Set<Int>()
        for seed in 1...6 {
            var m = boxed(seed: UInt64(seed))
            #expect(m.stay != nil && abs(m.pos.x - Self.spot.x) < 1)
            var inside = 0
            run(&m) { m in
                if let s = m.stay { ducks.insert(s.duck); inside += 1 }
                return m.stay == nil
            }
            #expect(inside > 30 * 30 && m.stay == nil && m.toy?.pos == Self.spot, "\(seed)")
            run(&m, 0.6)
            #expect(abs(m.pos.x - Self.spot.x) > 60, "\(seed)") // loncat ke sampingnya
        }
        #expect(ducks == [0, 12, -8])
    }

    @Test func peeksOutWhileTheCursorIsClose() {
        let near = PetInput(cursor: CGPoint(x: Self.spot.x + 30, y: Self.spot.y + 60))
        var m = boxed(); run(&m) { $0.stay?.duck == 12 }
        _ = m.step(1 / 30, input: near)
        #expect(m.stay?.duck == 0 && m.pose == .sit)
        run(&m, 10, near) { #expect($0.stay?.duck != 12) }
        var t = PetTraits(); t.cheeky = 80
        m = boxed(t); run(&m) { $0.stay?.duck == 12 }
        _ = m.step(1 / 30, input: near)
        #expect(m.pose == .claw && !m.flip) // yang usil sekalian mencakar
    }

    @Test func pettingInTheBoxKeepsHimInside() {
        var m = boxed()
        #expect(rub(&m) == [.petted] && [.purr, .purrLeft].contains(m.pose) && m.stay?.duck == 0)
        run(&m, 3); #expect(m.stay != nil)
        // tidur di kardus → dielus tetap rebahan
        var tired = far; tired.tired = true
        m = boxed(); run(&m, tired) { $0.pose == .sleep }
        #expect(rub(&m, tired: true).contains(.petted) && m.pose.isLying && m.stay?.duck == -8)
        run(&m, 60, tired) { #expect($0.pose.isLying && $0.stay != nil) }
    }

    @Test func carriedInsideHisBox() {
        var m = boxed()
        m.toy?.grab()
        for i in 0..<60 { m.toy?.carry(to: CGPoint(x: 600 + CGFloat(i) * 5, y: 500)); _ = m.step(1 / 30, input: far) }
        #expect(m.stay != nil && abs(m.pos.x - m.toy!.pos.x) < 1 && m.pos.x > 800)
        m.dropToy(velocity: .zero); run(&m, 1)
        #expect(m.stay != nil)
    }

    @Test(arguments: ["loncat", "di dalam"], ["diambil", "ganti bola", "dipanggil", "diseret"])
    func neverStuckWhenTheBoxGoesAway(_ moment: String, _ how: String) {
        var m = cat(); m.toy = PetToy(.box, at: Self.spot)
        run(&m) { m in moment == "loncat" ? m.pose == .run && abs(m.pos.x - Self.spot.x) < 60 : m.stay != nil }
        #expect((m.stay == nil) == (moment == "loncat"))
        switch how {
        case "diambil": m.toy = nil
        case "ganti bola": m.toy = PetToy(.ball, at: CGPoint(x: 500, y: 300))
        case "dipanggil": m.goal = .home
        default:
            m.dragged = true; m.carry(to: CGPoint(x: 400, y: 500)); run(&m, 0.2)
            #expect(m.pose == .drag)
            m.dragged = false; m.play(.sit, seconds: 2)
        }
        let events = run(&m, 1)
        #expect(m.stay == nil)
        let later = events + run(&m, 40)
        if how == "ganti bola" { #expect(later.contains(.swat)) }
        if how == "dipanggil" { #expect(later.filter { $0 == .arrivedHome }.count == 1) }
    }

    @Test func boxDroppedTooHighFallsWithinReach() {
        var t = PetToy(.box, at: CGPoint(x: 1435, y: 895)), last = t.pos.y
        for _ in 0..<30 {
            t.move(1 / 30, in: Self.screen, chased: false, random: { 0.5 })
            #expect(t.pos.y <= last); last = t.pos.y
        }
        #expect(t.pos == CGPoint(x: 1384, y: 782))
    }

    // MARK: Sifat

    @Test func clingyCatFollowsAfterPetting() {
        var m = cat(PetTemplate.clingy.traits(.oren)); m.play(.sit, seconds: 60)
        _ = rub(&m); m.afterPetting(.follow); run(&m, 3)
        #expect(m.goal == .follow)
        let cursor = PetInput(cursor: CGPoint(x: 1200, y: 600))
        run(&m, 6, cursor); #expect(hypot(m.pos.x - 1200, m.pos.y - 600) < 80)
        #expect(!run(&m, 20, cursor).contains(.ignored) && m.goal == .roam)
    }

    @Test func aloofCatLeavesAfterPetting() {
        var m = cat(PetTemplate.aloof.traits(.oren)); m.play(.sit, seconds: 60)
        _ = rub(&m); m.afterPetting(.walkAway); let at = m.pos
        var ran = false
        run(&m, 6) { if $0.pose == .run { ran = true } }
        #expect(ran && hypot(m.pos.x - at.x, m.pos.y - at.y) > 60)
    }

    @Test(arguments: [PetReaction.follow, .walkAway]) func lyingCatStaysLyingWhateverHeFeels(_ r: PetReaction) {
        var m = cat(); m.play(.sleep, seconds: 60); let at = m.pos
        _ = rub(&m); m.afterPetting(r); run(&m, 5)
        #expect(m.pose.isLying && m.pos == at)
    }

    @Test func cheekyCatPouncesOnTheCursorAFewTimes() {
        for (cheeky, times) in [(20.0, 1), (100, 3)] {
            var t = PetTraits(); t.cheeky = cheeky
            var m = cat(t); m.play(.sleep, seconds: 30); m.goal = .prank
            var pounces = 0, last = PetPose.sit
            let events = run(&m, 15, PetInput(cursor: CGPoint(x: 1000, y: 500))) {
                if $0.pose == .pounce, last != .pounce { pounces += 1 }
                last = $0.pose
            }
            #expect(pounces == times && events == [.teased] && m.goal != .prank)
        }
    }

    /// Dia menerkam kursor → klikmu harus tetap sampai ke app di bawahnya
    @Test func clicksPassThroughWhileHePouncesOnTheCursor() {
        var t = PetTraits(); t.cheeky = 100
        var m = cat(t); #expect(!m.passesClicks)
        m.goal = .prank; #expect(m.passesClicks)
        run(&m, 20, PetInput(cursor: CGPoint(x: 1000, y: 500)))
        #expect(!m.passesClicks)
    }

    /// Lagi dielus lalu dipanggil pulang → senangnya diselesaikan, habis itu pulang
    @Test func calledHomeWhileBeingPettedStillGoesHome() {
        var m = cat(); m.play(.sit, seconds: 60)
        #expect(rub(&m) == [.petted])
        m.afterPetting(.follow)
        m.goal = .home
        #expect(run(&m, 20, PetInput(cursor: CGPoint(x: 300, y: 200))).contains(.arrivedHome))
    }

    /// Jendelanya cuma menggambar halus kalau mainannya bilang lagi bergerak
    @Test func aFallingBoxCountsAsMoving() {
        var box = PetToy(.box, at: CGPoint(x: 700, y: 890))
        box.move(1 / 30, in: Self.screen, chased: false, random: { 0.5 })
        #expect(box.vel.dy < 0)
        for _ in 0..<60 { box.move(1 / 30, in: Self.screen, chased: false, random: { 0.5 }) }
        #expect(box.vel == .zero && box.pos.y == 782)
    }

    @Test func neverPouncesWhileYouType() {
        var t = PetTraits(); t.cheeky = 100
        var m = cat(t); m.goal = .prank
        var input = PetInput(cursor: CGPoint(x: 1000, y: 500)); input.typing = true
        let events = run(&m, 60, input) { #expect($0.pose != .pounce) }
        #expect(events.isEmpty)
        input.typing = false
        #expect(run(&m, 20, input) == [.teased])
    }

    @Test func livelyCatRunsLaps() {
        func share(_ t: PetTraits) -> Double {
            var m = cat(t), running = 0
            run(&m, 900) { if $0.pose == .run { running += 1 } }
            return Double(running) / (900 * 30)
        }
        #expect(share(PetTemplate.lively.traits(.oren)) > 0.05 && share(PetTraits()) == 0)
    }

    // MARK: Apa pun yang terjadi

    @Test(arguments: PetToy.Kind.allCases) func toysNeverVanishOrLeaveTheScreen(_ kind: PetToy.Kind) {
        for seed in 1...6 {
            let r = dice(UInt64(seed) + 100)
            var m = cat(PetTraits(r() * 200 - 100, r() * 200 - 100, 0, 0, r() * 200 - 100, 0), seed: UInt64(seed))
            m.toy = PetToy(kind, at: CGPoint(x: r() * 1440, y: r() * 900), held: true)
            for _ in 0..<150 {
                switch Int(r() * 6) {
                case 0: m.toy?.grab()
                case 1: m.goal = r() < 0.5 ? .approach : .prank
                case 2: m.dropToy(velocity: CGVector(dx: r() * 1800 - 900, dy: r() * 1800 - 900))
                case 3: m.dragged = true; m.carry(to: CGPoint(x: r() * 1440, y: r() * 900)); _ = m.step(0.1, input: far); m.dragged = false
                case 4: m.play(.sit, seconds: 2)
                default: break
                }
                for _ in 0..<20 {
                    if m.toy?.held == true { m.toy?.carry(to: CGPoint(x: r() * 1600 - 80, y: r() * 1000 - 50)) }
                    _ = m.step(r() * 0.3, input: PetInput(cursor: CGPoint(x: r() * 1440, y: r() * 900)))
                }
                if m.toy?.held == false {
                    run(&m, 1)
                    #expect(Self.screen.contains(m.toy!.pos) && Self.screen.contains(m.pos), "\(kind) \(seed)")
                }
            }
            #expect(m.toy?.kind == kind)
        }
    }
}
