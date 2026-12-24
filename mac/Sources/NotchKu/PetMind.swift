import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Emosi: aturan nyaring 3 tingkah, model bawaan macOS (kalau ada) milih satu

enum PetEvent: String {
    case returned, petted, fed, bathed, uncaged, thawed, revived, music

    /// Bahasa Inggris: cuma dibaca model & ingatan, nggak pernah tampil
    var story: String {
        switch self {
        case .returned: return "The owner came back after a long time away."
        case .petted: return "The owner petted him."
        case .fed: return "The owner gave him food."
        case .bathed: return "The owner gave him a bath."
        case .uncaged: return "The owner let him out of the cage."
        case .thawed: return "He was frozen in ice and the owner thawed him."
        case .revived: return "He had died of hunger and the owner brought him back to life."
        case .music: return "Music started playing."
        }
    }
}

enum PetReaction: String {
    case approach, follow, walkAway, sit, lick, roll, stretch, yawn, sleep, sulk, dance, run

    var meaning: String {
        switch self {
        case .approach: return "walks to the owner's cursor"
        case .follow: return "follows the owner's cursor around"
        case .walkAway: return "walks away"
        case .sit: return "sits calmly nearby"
        case .lick: return "grooms himself"
        case .roll: return "rolls over happily"
        case .stretch: return "stretches"
        case .yawn: return "yawns"
        case .sleep: return "curls up and sleeps"
        case .sulk: return "turns his back and sulks"
        case .dance: return "dances to the music"
        case .run: return "runs around"
        }
    }
}

@MainActor
final class PetMind {
    typealias Chooser = @MainActor (_ prompt: String, _ options: [PetReaction]) async throws -> PetReaction

    private let chooser: Chooser?
    private let clock: () -> Date
    private let random: () -> Double
    private let blocked: () -> Bool
    private var lastCall: Date?
    /// Naik tiap ada keputusan baru / keadaan berubah → jawaban lama dibuang
    private var generation = 0

    init(chooser: Chooser?, clock: @escaping () -> Date = Date.init,
         random: @escaping () -> Double = { .random(in: 0..<1) }, blocked: @escaping () -> Bool = { false }) {
        self.chooser = chooser
        self.clock = clock
        self.random = random
        self.blocked = blocked
    }

    static func options(_ e: PetEvent, _ s: PetState, lying: Bool) -> [PetReaction] {
        // sifat yang kuat (lewat sepertiga) menang atas keadaannya
        let strong = 1.0 / 3, clingy = s.traits[.clingy], neat = s.traits[.neat]
        switch e {
        case .returned:
            if s.needs.missing >= 70 { return [.approach, .roll, .sit] }
            return s.needs.missing < 30 ? [.sit, .yawn, .lick] : [.approach, .stretch, .sit]
        case .petted:
            if lying { return [.sleep, .roll, .yawn] }
            if clingy > strong { return [.follow, .roll, .sit] }
            if clingy < -strong { return [.walkAway, .run, .lick] }
            return s.needs.love >= 50 ? [.roll, .lick, .sit] : [.sit, .lick, .walkAway]
        case .fed:
            if s.traits[.greedy] > strong { return [.roll, .lick, .sit] }
            return s.needs.energy < 40 ? [.sleep, .lick, .sit] : [.lick, .sit, .stretch]
        case .bathed:
            if neat > strong { return [.lick, .stretch, .roll] }
            if neat < -strong { return [.sulk, .walkAway, .lick] }
            return s.needs.love >= 50 ? [.lick, .roll, .walkAway] : [.lick, .walkAway, .sulk]
        case .uncaged: return s.hurt != .none ? [.sulk, .walkAway, .sit] : [.approach, .stretch, .run]
        case .thawed: return [.stretch, .yawn, .approach]
        case .revived: return [.approach, .roll, .sit]
        case .music: return [.dance, .roll, .sit]
        }
    }

    static func prompt(_ e: PetEvent, _ s: PetState) -> String {
        let n = s.needs
        let memories = s.memories.suffix(5).map(\.text).joined(separator: " ")
        return """
        The cat's personality: \(s.traits.personality).
        Needs from 0 to 100: fullness \(Int(n.full)), energy \(Int(n.energy)), cleanliness \(Int(n.clean)), \
        happiness \(Int(n.happy)), misses the owner \(Int(n.missing)), affection for the owner \(Int(n.love)).
        Recent memories: \(memories.isEmpty ? "none." : memories)
        Now: \(e.story)
        """
    }

    func cancel() { generation += 1 }

    /// nil = keburu ada kejadian lain
    func decide(_ e: PetEvent, _ s: PetState, lying: Bool) async -> PetReaction? {
        generation += 1
        let mine = generation
        let options = Self.options(e, s, lying: lying)
        var answer: PetReaction?
        if let chooser, !blocked(), lastCall.map({ abs(clock().timeIntervalSince($0)) >= 60 }) ?? true {
            lastCall = clock()
            answer = await ask(chooser, Self.prompt(e, s), options.shuffled())
        }
        guard mine == generation else { return nil }
        if let answer, options.contains(answer) { return answer }
        let r = random() * 6 // bobot 3 : 2 : 1
        return r < 3 ? options[0] : r < 5 ? options[1] : options[2]
    }

    /// Maks 2 detik, walaupun modelnya nggak mau dibatalin
    private func ask(_ chooser: @escaping Chooser, _ prompt: String, _ options: [PetReaction]) async -> PetReaction? {
        await withCheckedContinuation { (done: CheckedContinuation<PetReaction?, Never>) in
            var finished = false
            func finish(_ r: PetReaction?) {
                guard !finished else { return }
                finished = true
                done.resume(returning: r)
            }
            let work = Task { @MainActor in finish(try? await chooser(prompt, options)) }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                work.cancel()
                finish(nil)
            }
        }
    }

    static func systemChooser() -> Chooser? {
        #if canImport(FoundationModels)
        if #available(macOS 26, *), case .available = SystemLanguageModel.default.availability {
            return { prompt, options in
                let schema = try GenerationSchema(root: DynamicGenerationSchema(name: "Mind", properties: [
                    .init(name: "innerFeeling",
                          description: "one short sentence: what the cat feels about this and why",
                          schema: .init(type: String.self)),
                    .init(name: "action", schema: .init(name: "Action", anyOf: options.map(\.meaning))),
                ]), dependencies: [])
                let session = LanguageModelSession(instructions: """
                You simulate the inner life of a pet cat with the given personality. \
                First feel, then choose the action that follows from that feeling.
                """)
                let action = try await session.respond(to: prompt, schema: schema)
                    .content.value(String.self, forProperty: "action")
                guard let pick = options.first(where: { $0.meaning == action }) else { throw CancellationError() }
                return pick
            }
        }
        #endif
        return nil
    }
}
