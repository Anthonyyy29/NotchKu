import AppKit
import Testing
@testable import NotchKu

@MainActor
struct PetHapticsTests {
    final class Log {
        var all: [NSHapticFeedbackManager.FeedbackPattern] = []
        var purrs: Int { all.filter { $0 == .alignment }.count }
        var taps: Int { all.filter { $0 == .levelChange }.count }
    }
    final class Clock { var now = Date(timeIntervalSince1970: 1_800_000_000) }
    let log = Log(), clock = Clock()
    let desk = CGPoint(x: 400, y: 300), away = PetInput(cursor: CGPoint(x: -500, y: -500))

    func haptics(on: Bool = true) -> PetHaptics {
        let h = PetHaptics(perform: { [log] in log.all.append($0) })
        h.isOn = on
        return h
    }
    func manager(on: Bool = true) -> PetManager {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("pet-getar-\(UUID().uuidString)/pet.json")
        let m = PetManager(file: file, clock: { [clock] in clock.now }, mind: PetMind(chooser: nil), haptics: haptics(on: on))
        m.setScreen(CGRect(x: 0, y: 0, width: 1440, height: 900), door: CGPoint(x: 720, y: 868))
        m.setEnabled(true); m.adopt(name: "Mochi", breed: .tiga); m.setTraits(PetTraits())
        return m
    }
    /// Kucingnya duduk di meja
    func seat(_ m: PetManager) { m.grabCat(at: desk); m.drop(at: desk, inNotch: false); log.all = [] }
    /// Gosok bolak-balik di badannya
    func rub(_ m: PetManager, _ seconds: Double) async throws {
        for i in 0..<Int(seconds * 30) {
            let p = m.motion?.pos ?? desk
            m.frame(1 / 30, input: PetInput(cursor: CGPoint(x: p.x + 34 * sin(Double(i) / 30 * 2.5 * 2 * .pi), y: p.y + 50)))
            try await Task.sleep(for: .milliseconds(12))
        }
    }

    /// Tiap tepukan makan 2 energi, dan jamnya berhenti
    func swats(_ m: PetManager) -> Int { Int(((80 - (m.state?.needs.energy ?? 80)) / 2).rounded()) }

    // MARK: Dengkuran

    @Test func purrBreathesInAndOut() {
        let out = PetHaptics.beat(at: 0.5), hold = PetHaptics.beat(at: 1.05), into = PetHaptics.beat(at: 1.5)
        #expect(out.taps && abs(out.wait - 1 / 28) < 0.0001)
        #expect(!hold.taps && abs(hold.wait - 0.07) < 0.0001)
        #expect(into.taps && into.wait > out.wait)
        #expect(!PetHaptics.beat(at: 1.9).taps && PetHaptics.beat(at: 2.5).taps)
    }

    @Test func purrStopsWithTheHand() async throws {
        let h = haptics()
        for i in 0..<20 { h.stroke(at: CGPoint(x: i, y: 0)); try await Task.sleep(for: .milliseconds(30)) }
        #expect(log.purrs > 8 && log.taps == 0)
        try await Task.sleep(for: .milliseconds(400))
        let stopped = log.purrs
        try await Task.sleep(for: .milliseconds(300))
        #expect(log.purrs == stopped)
        h.stroke(at: .zero); try await Task.sleep(for: .milliseconds(100)) // dielus lagi
        #expect(log.purrs > stopped)
    }

    /// Utas utamanya sempat tersendat → lanjut biasa, bukan diberondong
    @Test func purrDoesNotCatchUpAfterAStall() async throws {
        var times: [ContinuousClock.Instant] = []
        let h = PetHaptics(perform: { _ in times.append(.now) }); h.isOn = true
        for i in 0..<20 {
            h.stroke(at: CGPoint(x: i, y: 0))
            if i == 8 { usleep(120_000) }
            try await Task.sleep(for: .milliseconds(30))
        }
        let gaps = zip(times.dropFirst(), times).map { $0 - $1 }
        #expect(gaps.count > 8 && gaps.allSatisfy { $0 > .milliseconds(15) }, "terpendek \(gaps.min() ?? .zero)")
    }

    @Test func restingHandGoesQuiet() async throws {
        let h = haptics()
        for _ in 0..<40 { h.stroke(at: desk); try await Task.sleep(for: .milliseconds(20)) }
        #expect((1...10).contains(log.purrs))
    }

    @Test func switchedOffIsSilent() async throws {
        let h = haptics(on: false)
        h.tap(); h.stroke(at: desk); try await Task.sleep(for: .milliseconds(100))
        #expect(log.all.isEmpty)
        let m = manager(on: false)
        m.grabCat(at: desk); m.drop(at: desk, inNotch: true)
        #expect(log.all.isEmpty)
    }

    @Test func rubbingHimOnScreenPurrs() async throws {
        let m = manager(); seat(m)
        for x in stride(from: 300.0, to: 500, by: 12) { // cuma lewat
            m.frame(1 / 30, input: PetInput(cursor: CGPoint(x: x, y: 270))); try await Task.sleep(for: .milliseconds(5))
        }
        #expect(log.all.isEmpty)
        try await rub(m, 1.5)
        #expect(m.motion?.isPetting == true && log.purrs > 5 && log.taps == 0)
    }

    @Test func sulkingCatDoesNotPurr() async throws {
        let m = manager()
        m.setCaged(true)
        for _ in 0..<130 { clock.now += 60; m.minuteTick(music: false, idle: 0) }
        m.setCaged(false)
        #expect(m.state?.hurt == .hurt)
        seat(m); try await rub(m, 1)
        #expect(m.motion?.pose == .sulk && log.purrs == 0)
    }

    @Test func rubbingHimInHisRoomPurrs() {
        let s = PetRoomScene(layout: PetRoomLayout(size: CGSize(width: 656, height: 132)), random: { 0.5 })
        var c = PetState(name: "Mochi", breed: .tiga, now: clock.now); c.needs.energy = 100
        let y = CGFloat(s.layout.base - 20), start = s.x
        func at(_ dx: CGFloat) { _ = s.hover(CGPoint(x: start + dx, y: y)); s.step(0.05, c) }
        at(-12); #expect(!s.isPetted)
        for i in 0..<8 { at(i % 2 == 0 ? 12 : -12) }
        #expect(s.isPetted)
        s.cursor = nil; #expect(!s.isPetted) // kursornya pergi
        for i in 0..<8 { at(i % 2 == 0 ? 12 : -12) }
        s.turnAway(seconds: 5); #expect(!s.isPetted)
    }

    // MARK: Ketukan

    @Test(arguments: [true, false]) func carryingHimTapsTwice(home: Bool) {
        let m = manager()
        m.grabCat(at: desk); #expect(log.taps == 1)
        m.drag(to: CGPoint(x: 500, y: 300)); #expect(log.taps == 1)
        m.drop(at: desk, inNotch: home); #expect(log.taps == 2 && log.purrs == 0)
        m.drop(at: desk, inNotch: home); #expect(log.taps == 2) // sudah nggak megang apa-apa
    }

    @Test(arguments: PetToy.Kind.allCases) func carryingAToyTapsTwice(_ kind: PetToy.Kind) {
        let m = manager()
        m.grabToy(kind, at: desk); #expect(log.taps == 1)
        m.drop(at: desk, inNotch: false); #expect(log.taps == 2)
    }

    @Test func refusedGrabIsSilent() {
        let m = manager(); m.setFrozen(true)
        m.grabCat(at: desk); m.grabToy(.ball, at: desk)
        #expect(log.all.isEmpty)
    }

    @Test func pawsAreOnlyFeltOnTheToyInYourHand() {
        let m = manager()
        m.grabToy(.wand, at: desk)
        for _ in 0..<(30 * 12) { m.frame(1 / 30, input: away) }
        let held = swats(m)
        #expect(held > 0 && log.taps == 1 + held)
        m.drop(at: desk, inNotch: false)
        m.grabToy(.ball, at: CGPoint(x: 700, y: 400)); m.drop(at: CGPoint(x: 700, y: 400), inNotch: false)
        let before = log.taps
        for _ in 0..<(30 * 12) { m.frame(1 / 30, input: away) }
        #expect(swats(m) > held && log.taps == before)
    }
}
