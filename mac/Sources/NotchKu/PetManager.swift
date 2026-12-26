import AppKit
import SwiftUI

// MARK: - Kucing: nyambungin aturan, gerak, emosi, dan penyimpanan

@MainActor
final class PetManager: ObservableObject {
    /// nil = belum adopsi
    @Published private(set) var state: PetState? { didSet { if let state { motion?.traits = state.traits } } }
    @Published private(set) var isEnabled = false
    @Published private(set) var isOut = false
    /// Ngintip dari notch sebelum keluar sendiri
    @Published private(set) var isPeeking = false
    /// Kucing / mainan lagi diseret
    @Published private(set) var isDragging = false
    /// Kolom nama lagi diketik → notch jangan nutup
    @Published var isEditingName = false
    /// Tingkah buat kucing yang lagi di kamar; id naik tiap ada yang baru
    @Published private(set) var roomReaction: (id: Int, reaction: PetReaction) = (0, .sit)

    /// Ada selama kucing atau mainannya di luar notch
    private(set) var motion: PetMotion?
    var staysHome = false
    var usesModel = true
    let haptics: PetHaptics

    private let file: URL
    private let clock: () -> Date
    private let givenMind: PetMind?
    private let art: URL
    private lazy var mind: PetMind = givenMind ?? {
        let pressure = MemoryPressure()
        return PetMind(chooser: PetMind.systemChooser(), blocked: { [weak self] in
            self?.usesModel != true || ProcessInfo.processInfo.isLowPowerModeEnabled || pressure.isCritical
        })
    }()

    private var loaded = false
    private var wasOff = false
    private var bounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private var door = CGPoint(x: 720, y: 868)
    private var homeUntil = Date.distantPast
    private var nextApproach = Date.distantPast
    private var nextPrank = Date.distantPast
    private var peekLeft: TimeInterval = 0
    private var sleepy = false
    private var musicOn = false
    private var lastTick: Date?
    private var wasAway = false
    private enum Held { case cat, toy }
    private var held: Held?
    private var samples: [(t: TimeInterval, p: CGPoint)] = []
    private var cachedSprites: PetSprites?
    private var cachedBreed: PetBreed?

    nonisolated static var defaultFile: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NotchKu/pet.json")
    }

    init(file: URL = PetManager.defaultFile, clock: @escaping () -> Date = Date.init, mind: PetMind? = nil, haptics: PetHaptics? = nil,
         art: URL = PetSprites.bundledFolder) {
        self.haptics = haptics ?? PetHaptics()
        self.file = file
        self.clock = clock
        givenMind = mind
        self.art = art
    }

    var sprites: PetSprites? {
        guard let breed = state?.breed else { return nil }
        if cachedBreed != breed {
            cachedBreed = breed
            cachedSprites = PetSprites(breed: breed, folder: art)
        }
        return cachedSprites
    }

    private var canLeave: Bool {
        guard isEnabled, let s = state else { return false }
        return s.life == .alive && !s.caged && s.hunger != .dying
    }

    /// Di luar dan lagi santai → boleh diajak tingkah lain
    private var isFree: Bool {
        guard isOut, !isDragging, let m = motion else { return false }
        return m.goal != .home && !m.isPlaying && !m.isPetting && m.stay == nil && state?.hunger != .weak
    }

    // MARK: Nyala / mati, simpan

    func setEnabled(_ on: Bool) {
        guard on else {
            if isEnabled {
                advance()
                enterHome(keepToy: false)
                save()
            }
            isEnabled = false
            wasOff = true
            lastTick = nil
            return
        }
        guard !isEnabled else { return }
        isEnabled = true
        if !loaded {
            loaded = true
            load()
        }
        if wasOff { state?.resume(at: clock()) } // selama fitur mati dianggap beku
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            var s = try JSONDecoder().decode(PetState.self, from: Data(contentsOf: file))
            s.needs.clamp()
            state = s
        } catch {
            NSLog("NotchKu: pet.json nggak kebaca, disisihin: \(error)")
            let aside = file.deletingLastPathComponent()
                .appendingPathComponent("pet.rusak-\(Int(clock().timeIntervalSince1970)).json")
            do { try FileManager.default.moveItem(at: file, to: aside) }
            catch { NSLog("NotchKu: gagal nyisihin pet.json: \(error)") }
        }
    }

    func save() {
        guard let state else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(state).write(to: file, options: .atomic)
        } catch {
            NSLog("NotchKu: gagal nyimpen pet.json: \(error)")
        }
    }

    // MARK: Identitas

    static func validName(_ raw: String) -> String? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return (1...12).contains(name.count) ? name : nil
    }

    func adopt(name: String, breed: PetBreed) {
        guard isEnabled, state == nil, let name = Self.validName(name) else { return }
        state = PetState(name: name, breed: breed, now: clock())
        save()
    }

    func rename(_ raw: String) {
        guard let name = Self.validName(raw) else { return }
        state?.name = name
        save()
    }

    func setBreed(_ breed: PetBreed) {
        state?.breed = breed
        save()
    }

    func setTraits(_ t: PetTraits) {
        guard state != nil else { return }
        advance() // jam yang sudah lewat dihitung pakai sifat yang lama
        state?.traits = t
        save()
    }

    /// Slider digeser: loncatnya per 5
    func setTrait(_ a: PetAxis, to value: Double) {
        guard var t = state?.traits else { return }
        t[keyPath: a.value] = (value / 5).rounded() * 5
        if t != state?.traits { setTraits(t) }
    }

    /// Slider dilepas (nil = template dipilih, jadi sifatnya yang paling kuat) → dia langsung memperlihatkannya,
    /// kalau lagi bisa. Parameternya nggak diubah.
    func show(_ axis: PetAxis? = nil) {
        guard canLeave, let t = state?.traits else { return }
        let a = axis ?? PetAxis.allCases.max { abs(t[$0]) < abs(t[$1]) }!
        guard abs(t[a]) >= 0.3 else { return }
        let strong = t[a] > 0
        if !isOut, strong, [.clingy, .lively, .cheeky].contains(a), !staysHome { goOut() }
        guard isFree else { return }
        motion?.goal = .roam
        switch a {
        case .clingy: if strong { motion?.goal = .approach } else { motion?.wander() }
        case .lively: if strong { motion?.wander(running: true) } else { motion?.play(.sleep, seconds: 10) }
        case .greedy: break // baru kelihatan di mangkuknya
        case .neat: motion?.play(strong ? .lick : .scratch, seconds: 5)
        case .cheeky: if strong { prank() } else { motion?.play(.sit, seconds: 5) }
        case .forgiving: motion?.play(strong ? .roll : .sulk, seconds: 5)
        }
    }

    private func prank() {
        guard let every = state?.traits.prankEvery else { return }
        nextPrank = clock() + every
        motion?.goal = .prank
    }

    // MARK: Rawat

    func feed() { if care(.feed) { react(.fed) } }
    func bathe() { if care(.bathe) { react(.bathed) } }
    func play(with toy: PetToy.Kind) {
        guard care(.play) else { return }
        state?.remember("The owner played with him using his \(toy.story).", at: clock())
        save()
    }
    /// Menggaruk tiang atau masuk kardus di kamar
    func amuse() { if care(.amuse) { save() } }

    /// false = dia lagi terluka & membelakangi kamu
    @discardableResult
    func petted(lying: Bool) -> Bool {
        guard state?.life == .alive else { return true }
        let wasHurt = state?.hurt == .hurt
        let counted = care(.pet)
        if wasHurt {
            mind.cancel()
            motion?.turnAway(seconds: state?.traits.sulk ?? 10)
            save()
            return false
        }
        react(.petted, lying: lying, remember: counted)
        return true
    }

    private func care(_ c: PetCare) -> Bool {
        advance()
        return state?.care(c, at: clock()) ?? false
    }

    private func react(_ e: PetEvent, lying: Bool = false, remember: Bool = true) {
        guard let s = state, s.life == .alive else { return }
        if remember { state?.remember(e.story, at: clock()) }
        save()
        Task {
            guard let r = await mind.decide(e, s, lying: lying) else { return }
            apply(r, to: e, lying: lying)
        }
    }

    private func apply(_ r: PetReaction, to e: PetEvent, lying: Bool) {
        guard isOut else {
            roomReaction = (roomReaction.id + 1, r)
            return
        }
        if e == .petted {
            if motion?.isPetting == true { motion?.afterPetting(r) }
            return
        }
        switch r {
        case .approach: motion?.goal = .approach
        case .walkAway: motion?.wander()
        case .run: motion?.wander(running: true)
        default: motion?.play(r.pose(lying: lying), seconds: 5)
        }
    }

    func setCaged(_ on: Bool) {
        guard isEnabled, state?.caged != on else { return }
        advance()
        interrupt()
        if on { enterHome() }
        state?.setCaged(on)
        if on { save() } else { react(.uncaged) }
    }

    func setFrozen(_ on: Bool) {
        guard isEnabled, (state?.life == .frozen) != on else { return }
        advance()
        interrupt()
        if on { enterHome(keepToy: false) }
        state?.setFrozen(on, at: clock())
        if on { save() } else { react(.thawed) }
    }

    func revive() {
        guard isEnabled, state?.life == .dead else { return }
        state?.revive(at: clock())
        react(.revived)
    }

    // MARK: Keluar & pulang

    func setScreen(_ bounds: CGRect, door: CGPoint) {
        self.bounds = bounds
        self.door = door
        motion?.setBounds(bounds, door: door)
    }

    func goOut() {
        guard canLeave, !isOut else { return }
        isPeeking = false
        ensureMotion()
        motion?.wander()
        isOut = true
    }

    func callHome() {
        guard isOut else { return }
        mind.cancel()
        homeUntil = clock() + 30 * 60
        motion?.goal = .home
    }

    private func ensureMotion() {
        if motion == nil {
            motion = PetMotion(at: door, bounds: bounds, door: door, random: { .random(in: 0..<1) })
            motion?.traits = state?.traits ?? PetTraits()
        }
    }

    /// Mainannya tetap di layar, kecuali memang nggak bisa dimainin lagi (beku, mati, fitur dimatiin)
    private func enterHome(keepToy: Bool = true) {
        let toy = keepToy ? motion?.toy : nil
        motion = nil
        if let toy {
            ensureMotion() // mulai lagi dari pintu
            motion?.toy = toy
            if toy.held { motion?.dropToy(velocity: .zero) }
        }
        isOut = false
        isPeeking = false
        held = nil
        isDragging = false
        sleepy = false
    }

    private func interrupt() { mind.cancel() }

    /// Mainan di layar diambil lagi dari kamar
    func fetchToy() {
        objectWillChange.send()
        if isOut { motion?.toy = nil } else { motion = nil }
    }

    // MARK: Seret

    func grabCat(at p: CGPoint) {
        // yang kena dinding kardusnya → kardusnya yang keangkat, dia ikut di dalam
        if motion?.stay != nil, let box = motion?.toy, p.y < box.pos.y + 28 { return grabToy(.box, at: p) }
        guard canLeave || (isOut && state?.life == .alive) else { return }
        interrupt()
        isPeeking = false
        ensureMotion()
        isOut = true
        motion?.dragged = true
        motion?.goal = .roam // tadinya lagi pulang? batal
        held = .cat
        isDragging = true
        haptics.tap()
        drag(to: p)
    }

    func grabToy(_ kind: PetToy.Kind, at p: CGPoint) {
        guard isEnabled, let s = state, s.life == .alive, s.hunger != .dying else { return }
        ensureMotion()
        if motion?.goal == .home || motion?.goal == .prank { motion?.goal = .roam }
        if motion?.toy?.kind == kind { motion?.toy?.grab() } else { motion?.toy = PetToy(kind, at: p, held: true) }
        held = .toy
        isDragging = true
        haptics.tap()
        samples = []
        if kind == .wand { goOut() } // dimainin sambil dipegang
        drag(to: p)
    }

    func drag(to p: CGPoint) {
        switch held {
        case .cat: motion?.carry(to: CGPoint(x: p.x, y: p.y - 80)) // dipegang di tengkuk
        case .toy:
            motion?.toy?.carry(to: p)
            samples = Array((samples + [(clock().timeIntervalSinceReferenceDate, p)]).suffix(5))
        case nil: break
        }
    }

    func drop(at p: CGPoint, inNotch: Bool) {
        defer { held = nil; isDragging = false }
        if held != nil { haptics.tap() }
        switch held {
        case .cat:
            if inNotch {
                enterHome()
                homeUntil = clock() + 30 * 60
            } else {
                motion?.dragged = false
                motion?.play(.sit, seconds: 2)
            }
        case .toy:
            if inNotch {
                motion?.toy = nil
                if isOut { callHome() } else { motion = nil }
            } else {
                // jarinya berhenti dulu sebelum dilepas → ditaruh, bukan dilempar
                samples.append((clock().timeIntervalSinceReferenceDate, p))
                motion?.dropToy(velocity: PetToy.throwVelocity(samples))
                goOut()
            }
        case nil: break
        }
    }

    // MARK: Detak

    private func advance() {
        let asleep = motion?.pose == .sleep || motion?.pose == .purrlie || motion?.pose == .purrlieLeft
        state?.advance(to: clock(), resting: !isOut || asleep, music: musicOn)
        if state?.life == .dead {
            interrupt()
            enterHome(keepToy: false)
        }
    }

    /// Dipanggil tiap menit selama fitur nyala
    func minuteTick(music: Bool, idle: TimeInterval) {
        guard isEnabled, state != nil else { return }
        let musicStarted = music && !musicOn
        // Mac tidur → detaknya berhenti, jadi jeda panjang juga berarti ditinggal
        if idle > 3600 || lastTick.map({ clock().timeIntervalSince($0) > 3600 }) == true { wasAway = true }
        let returned = wasAway && idle < 60
        if returned { wasAway = false }
        musicOn = music
        lastTick = clock()
        advance()
        save()
        guard canLeave, let s = state, !isDragging else { return }
        if returned { react(.returned) } else if musicStarted { react(.music) }

        guard s.hunger != .weak, idle < 60 else { return }
        if s.needs.missing >= s.traits.seekAt, !staysHome, clock() >= homeUntil, clock() >= nextApproach {
            if isOut { if motion?.goal == .roam || motion?.goal == .prank { motion?.goal = .approach } }
            else if !isPeeking { isPeeking = true; peekLeft = 3 }
        } else if isFree, !sleepy, motion?.goal == .roam, clock() >= nextPrank {
            prank()
        }
    }

    func frame(_ dt: TimeInterval, input: PetInput) {
        guard isEnabled, let s = state else { return }
        if isPeeking {
            peekLeft -= dt
            if peekLeft <= 0 {
                goOut()
                motion?.goal = .approach
            }
            return
        }
        guard isOut else {
            motion?.moveToy(dt, chased: false)
            return
        }
        if s.needs.energy < 20 { sleepy = true } else if s.needs.energy >= 60 { sleepy = false }
        var input = input
        input.sleepy = sleepy
        input.tired = sleepy || s.needs.energy < 40
        input.limp = s.hunger == .weak || s.hunger == .dying

        for event in motion?.step(dt, input: input) ?? [] {
            switch event {
            case .petted: petted(lying: motion?.pose.isLying ?? false)
            case .swat:
                _ = state?.care(.swat, at: clock())
                if motion?.toy?.held == true { haptics.tap() }
            case .teased: _ = state?.care(.amuse, at: clock())
            case .ignored: nextApproach = clock() + s.traits.seekAgain
            case .arrivedHome: enterHome()
            }
        }
        if let m = motion, m.isPetting, m.bodyRect.contains(input.cursor) { haptics.stroke(at: input.cursor) }
    }
}

private extension PetToy.Kind {
    /// Bahasa Inggris: cuma buat ingatannya
    var story: String {
        switch self {
        case .ball: return "ball"
        case .mouse: return "wind-up mouse"
        case .wand: return "feather wand"
        case .box: return "cardboard box"
        }
    }
}

extension PetReaction {
    func pose(lying: Bool) -> PetPose {
        switch self {
        case .lick: return .lick
        case .roll: return .roll
        case .stretch: return .stretch
        case .yawn: return lying ? .purrlie : .yawn // rebahan ya tetap rebahan
        case .sleep: return .sleep
        case .sulk: return .sulk
        case .dance: return .music
        case .sit, .approach, .follow, .walkAway, .run: return .sit
        }
    }
}

/// Memori kritis → model nggak dipanggil dulu
private final class MemoryPressure {
    private(set) var isCritical = false
    private let source = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)

    init() {
        source.setEventHandler { [weak self] in
            guard let self else { return }
            self.isCritical = self.source.data.contains(.critical)
        }
        source.activate()
    }

    deinit { source.cancel() }
}
