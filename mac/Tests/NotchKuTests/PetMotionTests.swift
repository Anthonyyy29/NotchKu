import CoreGraphics
import Foundation
import Testing
@testable import NotchKu

struct PetMotionTests {
    static let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let far = PetInput(cursor: CGPoint(x: -500, y: -500))

    func cat(_ x: CGFloat = 700, _ y: CGFloat = 300) -> PetMotion {
        PetMotion(at: CGPoint(x: x, y: y), bounds: Self.screen, door: CGPoint(x: 720, y: 900), random: { 0.5 })
    }

    /// Jalanin sekian detik, 30 langkah/detik. `each` dipanggil sebelum tiap langkah.
    @discardableResult
    func run(_ m: inout PetMotion, _ seconds: Double, _ input: PetInput? = nil,
             each: (inout PetMotion, Int) -> PetInput? = { _, _ in nil }) -> [PetMotionEvent] {
        var events: [PetMotionEvent] = []
        for i in 0..<Int(seconds * 30) {
            let now = each(&m, i) ?? input ?? far
            events += m.step(1 / 30, input: now)
        }
        return events
    }

    /// Kursor bolak-balik 30 pt di badan, 3 ayunan dalam 0,8 detik
    func rub(_ m: inout PetMotion, seconds: Double = 0.8) -> [PetMotionEvent] {
        let at = m.pos
        return run(&m, seconds) { _, i in
            let phase = Double(i).truncatingRemainder(dividingBy: 16) / 8
            let x = phase < 1 ? phase : 2 - phase
            return PetInput(cursor: CGPoint(x: at.x - 15 + 30 * x, y: at.y + 40))
        }
    }

    // MARK: Elus

    @Test func passingOnceIsNotPetting() {
        var m = cat(); m.play(.sit, seconds: 60)
        let at = m.pos
        let events = run(&m, 1) { _, i in PetInput(cursor: CGPoint(x: at.x - 60 + CGFloat(i) * 4, y: at.y + 40)) }
        #expect(!events.contains(.petted) && m.pose == .sit)
    }

    @Test func rubbingPets() {
        var m = cat(); m.play(.sit, seconds: 60)
        #expect(rub(&m) == [.petted])
        #expect([.purr, .purrLeft].contains(m.pose))
    }

    @Test func rubbingWithButtonDownIsNotPetting() {
        var m = cat(); m.play(.sit, seconds: 60)
        let at = m.pos
        let events = run(&m, 1) { _, i in
            PetInput(cursor: CGPoint(x: at.x + (i / 4 % 2 == 0 ? -15 : 15), y: at.y + 40), buttonDown: true)
        }
        #expect(events.isEmpty)
    }

    @Test(arguments: [PetPose.sleep, .limp, .roll]) func pettingWhileLyingStaysLying(_ pose: PetPose) {
        var m = cat(); m.play(pose, seconds: 60)
        let y = m.pos.y
        #expect(rub(&m).contains(.petted))
        #expect(m.pose.isLying && m.pos.y == y)
        run(&m, 3)
        #expect(m.pose.isLying)
    }

    @Test func afterPettingUsesFollowUp() {
        var m = cat(); m.play(.sit, seconds: 60)
        _ = rub(&m); m.afterPetting(.lick)
        run(&m, 1); #expect([.purr, .purrLeft].contains(m.pose))
        run(&m, 1.5); #expect(m.pose == .lick)
    }

    @Test func turnedAwayIgnoresPetting() {
        var m = cat(); m.turnAway(seconds: 10)
        #expect(rub(&m).isEmpty && m.pose == .sulk)
    }

    // MARK: Bola

    @Test func chasesSwatsSixTimesThenRolls() {
        var m = cat(); m.toy = PetToy(.ball, at: CGPoint(x: 1100, y: 300))
        var before: [PetPose] = []
        var events: [PetMotionEvent] = []
        for _ in 0..<(60 * 30) {
            let pose = m.pose
            let e = m.step(1 / 30, input: far)
            if e.contains(.swat) { before.append(pose) }
            events += e
            if before.count == 6 { break }
        }
        #expect(before == Array(repeating: .pounce, count: 6)) // berburu dulu, baru nepuk
        #expect(m.pose == .roll)
        #expect(!run(&m, 20).contains(.swat))
    }

    @Test func heldBallIsFollowedNotSwatted() {
        var m = cat(); m.toy = PetToy(.ball, at: CGPoint(x: 1100, y: 300), held: true)
        let events = run(&m, 5)
        #expect(events.isEmpty && m.pose == .sit)
        #expect(hypot(m.pos.x - 1100, m.pos.y - 300) < 80)
    }

    @Test func ballStaysInsideAndSlows() {
        var m = cat(); m.play(.sit, seconds: 60); m.turnAway(seconds: 60)
        m.toy = PetToy(.ball, at: CGPoint(x: 1300, y: 800)); m.toy?.vel = CGVector(dx: 640, dy: 630)
        run(&m, 6) { m, _ in
            #expect(Self.screen.contains(m.toy!.pos))
            return nil
        }
        #expect(hypot(m.toy!.vel.dx, m.toy!.vel.dy) < 5)
    }

    @Test func throwVelocityIsFiniteAndCapped() {
        let p = CGPoint(x: 0, y: 0), q = CGPoint(x: 500, y: 500)
        #expect(PetToy.throwVelocity([]) == .zero)
        #expect(PetToy.throwVelocity([(1, p)]) == .zero)
        #expect(PetToy.throwVelocity([(1, p), (1.1, p)]) == .zero)
        let v = PetToy.throwVelocity([(1, p), (1, q)])
        #expect(v.dx.isFinite && v.dx > 0 && hypot(v.dx, v.dy) <= 900.01)
    }

    // MARK: Kangen, pulang, layar

    @Test func approachStopsBesideCursorThenSulks() {
        var m = cat(200, 100); m.goal = .approach
        let input = PetInput(cursor: CGPoint(x: 700, y: 400))
        run(&m, 10, input)
        #expect((50...75).contains(hypot(m.pos.x - 700, m.pos.y - 400)))
        #expect(!m.bodyRect.contains(input.cursor)) // di samping, bukan di bawah kursor
        var events: [PetMotionEvent] = []
        for _ in 0..<(25 * 30) where !events.contains(.ignored) { events += m.step(1 / 30, input: input) }
        #expect(events == [.ignored] && m.pose == .sulk && m.goal == .roam)
    }

    @Test func typingBlocksApproach() {
        var m = cat(200, 100); m.goal = .approach; m.play(.sit, seconds: 60)
        run(&m, 5, PetInput(cursor: CGPoint(x: 700, y: 400), typing: true))
        #expect(m.pos == CGPoint(x: 200, y: 100))
    }

    @Test func homeGoalArrivesOnce() {
        var m = cat(200, 100); m.goal = .home
        #expect(run(&m, 10).filter { $0 == .arrivedHome }.count == 1)
    }

    @Test func roamingMovesAndStaysOnScreen() {
        var m = cat(); let start = m.pos
        run(&m, 60) { m, _ in
            #expect(Self.screen.contains(m.pos))
            return nil
        }
        #expect(m.pos != start)
    }

    @Test func sleepyCatSleepsInPlace() {
        var m = cat(); run(&m, 3, PetInput(cursor: far.cursor, sleepy: true))
        #expect(m.pose == .sleep && m.pos == CGPoint(x: 700, y: 300))
    }

    @Test func shrinkingScreenPullsCatAndBallInside() {
        var m = cat(1400, 700); m.toy = PetToy(.ball, at: CGPoint(x: 1430, y: 880))
        let small = CGRect(x: 0, y: 0, width: 800, height: 600)
        m.setBounds(small, door: CGPoint(x: 400, y: 600))
        #expect(small.contains(m.pos) && small.contains(m.toy!.pos))
    }

    @Test(arguments: [PetPose.roll, .purrlie]) func weakCatGoesLimpAgainAfterPetting(_ after: PetPose) {
        var m = cat(); m.play(after, seconds: 5)
        var weak = far; weak.limp = true
        run(&m, 8, weak)
        #expect(m.pose == .limp)
    }

    @Test func neverRunsOnTheSpotWhenYouStartTyping() {
        var m = cat(); m.play(.sleep, seconds: 30); m.goal = .approach
        run(&m, 0.5, PetInput(cursor: CGPoint(x: 100, y: 300)))
        #expect(m.pose == .run)
        var still = 0
        let typing = PetInput(cursor: CGPoint(x: 100, y: 300), typing: true)
        for _ in 0..<90 {
            let was = m.pos
            _ = m.step(1 / 30, input: typing)
            if m.pos == was, [.run, .walk].contains(m.pose) { still += 1 }
        }
        #expect(still <= 1)
    }
}
