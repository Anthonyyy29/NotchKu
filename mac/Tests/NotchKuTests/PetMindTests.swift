import Foundation
import Testing
@testable import NotchKu

@MainActor
struct PetMindTests {
    final class Box { var now = Date(timeIntervalSince1970: 1_800_000_000); var calls = 0; var blocked = false; var seen: [PetReaction] = [] }
    struct Boom: Error {}
    let box = Box()

    func cat(love: Double = 60) -> PetState {
        var s = PetState(name: "Mochi", breed: .tiga, now: box.now)
        s.needs.love = love
        s.traits = PetTraits()
        return s
    }
    func mind(_ answer: @escaping PetMind.Chooser) -> PetMind {
        PetMind(chooser: { [box] prompt, options in
            box.calls += 1
            box.seen = options
            return try await answer(prompt, options)
        }, clock: { [box] in box.now }, random: { 0.5 }, blocked: { [box] in box.blocked })
    }

    nonisolated static let events: [PetEvent] = [.returned, .petted, .fed, .bathed, .uncaged, .thawed, .revived, .music]

    @Test(arguments: events) func alwaysThreeDistinctOptions(_ e: PetEvent) {
        let characters = PetTemplate.allCases.map { $0.traits(.oren) } + PetBreed.allCases.map(\.traits)
        for love in [0.0, 100] { for missing in [0.0, 50, 100] { for energy in [0.0, 100] { for lying in [true, false] { for t in characters {
            var s = cat(love: love); s.needs.missing = missing; s.needs.energy = energy; s.traits = t
            #expect(Set(PetMind.options(e, s, lying: lying)).count == 3)
        } } } } }
    }

    @Test func characterDecidesWhatHeLikes() {
        func first(_ e: PetEvent, _ change: (inout PetTraits) -> Void) -> PetReaction {
            var t = PetTraits(), s = cat(); change(&t); s.traits = t
            return PetMind.options(e, s, lying: false)[0]
        }
        #expect(first(.petted) { $0.clingy = 90 } == .follow)
        #expect(first(.petted) { $0.clingy = -90 } == .walkAway)
        #expect(first(.petted) { _ in } == .roll)
        #expect(first(.fed) { $0.greedy = 100 } == .roll)
        #expect(first(.bathed) { $0.neat = -50 } == .sulk)
        #expect(first(.bathed) { $0.neat = 60 } == .lick)
        // rebahan ya tetap rebahan, semanja apa pun
        var s = cat(); s.traits.clingy = 90
        #expect(PetMind.options(.petted, s, lying: true) == [.sleep, .roll, .yawn])
    }

    @Test func promptTellsHisCharacter() {
        var s = cat(); s.traits = PetTraits(90, -50, 0, 0, 0, 0)
        #expect(PetMind.prompt(.petted, s).contains("very clingy, lazy"))
        #expect(PetMind.prompt(.petted, cat()) != PetMind.prompt(.petted, s))
    }

    @Test func lyingPetOptionsNeverStandUp() {
        #expect(PetMind.options(.petted, cat(), lying: true) == [.sleep, .roll, .yawn])
    }

    @Test func usesModelAnswer() async {
        let options = PetMind.options(.fed, cat(), lying: false)
        let got = await mind { _, _ in options[2] }.decide(.fed, cat(), lying: false)
        #expect(got == options[2] && Set(box.seen) == Set(options))
    }

    @Test func secondCallWithinMinuteSkipsModel() async {
        let m = mind { _, o in o[0] }
        _ = await m.decide(.fed, cat(), lying: false)
        box.now += 59; #expect(await m.decide(.fed, cat(), lying: false) != nil); #expect(box.calls == 1)
        box.now += 2; _ = await m.decide(.fed, cat(), lying: false); #expect(box.calls == 2)
    }

    @Test func blockedSkipsModel() async {
        box.blocked = true
        #expect(await mind { _, o in o[0] }.decide(.fed, cat(), lying: false) != nil)
        #expect(box.calls == 0)
    }

    @Test func slowModelFallsBack() async {
        let start = Date()
        let got = await mind { _, o in
            // sengaja nggak peduli dibatalin, kayak model yang macet
            await withCheckedContinuation { c in DispatchQueue.global().asyncAfter(deadline: .now() + 60) { c.resume() } }
            return o[0]
        }.decide(.fed, cat(), lying: false)
        // batasnya 2 detik; longgar karena tes lain ikut antre di main actor
        #expect(got != nil && Date().timeIntervalSince(start) < 15)
    }

    @Test func failingModelFallsBack() async {
        let got = await mind { _, _ in throw Boom() }.decide(.fed, cat(), lying: false)
        #expect(got.map(PetMind.options(.fed, cat(), lying: false).contains) == true)
    }

    @Test func answerOutsideOptionsIsRejected() async {
        let got = await mind { _, _ in .sulk }.decide(.fed, cat(), lying: false)
        #expect(got.map(PetMind.options(.fed, cat(), lying: false).contains) == true)
    }

    @Test func cancelDropsAnswer() async {
        let m = mind { _, o in try? await Task.sleep(nanoseconds: 200_000_000); return o[0] }
        async let got = m.decide(.fed, cat(), lying: false)
        try? await Task.sleep(nanoseconds: 50_000_000)
        m.cancel()
        #expect(await got == nil)
    }

    @Test func promptHasOnlyLastFiveMemories() {
        var s = cat()
        for i in 1...8 { s.remember("memory-\(i)", at: box.now) }
        let p = PetMind.prompt(.petted, s)
        #expect(!p.contains("memory-3") && p.contains("memory-4") && p.contains("memory-8"))
    }
}
