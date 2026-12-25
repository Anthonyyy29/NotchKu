import Foundation

// MARK: - Kucing: kebutuhan & keadaan (murni, jamnya disuntik biar bisa dites)

enum PetBreed: String, Codable, CaseIterable {
    case oren, tiga, kampung, siam, tuxedo, fold, persia, sphynx

    var label: String {
        switch self {
        case .oren: return "Oren"
        case .tiga: return "Belang tiga"
        case .kampung: return "Kampung"
        case .siam: return "Siam"
        case .tuxedo: return "Tuxedo"
        case .fold: return "Scottish Fold"
        case .persia: return "Persia"
        case .sphynx: return "Sphynx"
        }
    }
}

/// Semua 0–100. `missing` (kangen) kebalikannya: tinggi = buruk.
struct PetNeeds: Codable, Equatable {
    var full, energy, clean, happy, missing, love: Double

    mutating func clamp() {
        func c(_ v: Double) -> Double { v.isFinite ? min(100, max(0, v)) : 50 }
        full = c(full); energy = c(energy); clean = c(clean)
        happy = c(happy); missing = c(missing); love = c(love)
    }
}

enum PetLife: String, Codable { case alive, frozen, dead }
enum PetHurt: String, Codable { case none, hurt, softening }
enum PetHunger { case fine, hungry, weak, dying }
enum PetCare: Equatable { case pet, feed, bathe, play, swat, amuse }

struct PetMemory: Codable, Equatable {
    var date: Date
    var text: String
}

struct PetState: Codable, Equatable {
    var name: String
    var breed: PetBreed
    var adopted: Date
    var needs = PetNeeds(full: 80, energy: 80, clean: 80, happy: 70, missing: 20, love: 30)
    var life = PetLife.alive
    private(set) var caged = false
    private(set) var hurt = PetHurt.none
    private(set) var memories: [PetMemory] = []

    /// nil = khas rasnya, jadi ikut berubah kalau rasnya diganti (dan pet.json lama tetap terbaca)
    private var ownTraits: PetTraits?
    private var lastUpdate: Date
    /// Detik Mac menyala dengan kenyang 0
    private var starved: TimeInterval = 0
    private var cagedFor: TimeInterval = 0
    private var lastPet: Date?
    private var swats = 0
    private var loveDay: Date?
    private var loveToday = 0.0

    init(name: String, breed: PetBreed, now: Date) {
        self.name = name
        self.breed = breed
        adopted = now
        lastUpdate = now
    }

    var traits: PetTraits {
        get { ownTraits ?? breed.traits }
        set { ownTraits = newValue == breed.traits ? nil : newValue }
    }

    var hunger: PetHunger {
        switch needs.full {
        case ...0: return .dying
        case ..<10: return .weak
        case ..<30: return .hungry
        default: return .fine
        }
    }

    mutating func advance(to now: Date, resting: Bool, music: Bool) {
        let gap = now.timeIntervalSince(lastUpdate)
        lastUpdate = now
        guard life == .alive, gap > 0 else { return }

        // Detaknya tiap menit → jeda panjang berarti Mac tidur/mati: dihitung maks 8 jam & nggak bikin mati
        let awake = gap <= 300
        let dt = min(gap, 8 * 3600)
        let h = dt / 3600
        let t = traits
        let sad = (needs.full < 30 ? 3.0 : 0) + (needs.clean < 30 ? 2.0 : 0)
        if needs.full == 0 { needs.love -= h }
        needs.full -= t.hunger * h
        needs.energy += (resting || !awake ? t.charge : -t.drain) * h
        needs.clean -= t.dirt * h
        needs.happy += (music ? 5 : 0) * h - (t.boredom + sad) * h
        needs.missing += t.missing * h
        needs.clamp()

        if awake {
            starved = needs.full == 0 ? starved + dt : 0
            if caged { cagedFor += dt }
        }
        if starved >= 48 * 3600 {
            life = .dead
            caged = false
            return
        }
        if hurt == .none, needs.missing >= t.hurtAt || cagedFor > 2 * 3600 {
            hurt = .hurt
            cagedFor = 0
        }
    }

    /// Fitur dinyalain lagi → waktu selama mati nggak dihitung
    mutating func resume(at now: Date) { lastUpdate = now }

    @discardableResult
    mutating func care(_ c: PetCare, at now: Date) -> Bool {
        guard life == .alive else { return false }
        switch c {
        case .pet:
            if hurt == .hurt { hurt = .softening; return false }
            hurt = .none
            if let last = lastPet, abs(now.timeIntervalSince(last)) < 60 { return false }
            lastPet = now
            needs.happy += 10
            needs.missing -= 30
        case .feed:
            needs.full += 40
            needs.happy += 10 * max(0, traits[.greedy])
            starved = 0
        case .bathe:
            needs.clean = 100
        case .play:
            guard hunger != .dying else { return false }
            needs.happy += 15
            needs.missing -= 20
            needs.energy -= 10
            needs.clean -= 5
        case .swat:
            guard hunger != .dying else { return false }
            needs.happy += 3
            needs.missing -= 4
            needs.energy -= 2
            swats += 1
            if swats % 6 == 0 { needs.clean -= 5 }
        case .amuse:
            guard hunger != .dying else { return false }
            needs.happy += 5
            needs.energy -= 3
        }
        if c != .swat, c != .amuse { gainLove(at: now) }
        needs.clamp()
        return true
    }

    private mutating func gainLove(at now: Date) {
        let day = Calendar.current.startOfDay(for: now)
        if loveDay != day { loveDay = day; loveToday = 0 }
        let gain = min(2, 20 - loveToday) // sisa dari versi lama bisa ganjil
        guard gain > 0 else { return }
        loveToday += gain
        needs.love += gain
    }

    mutating func setFrozen(_ on: Bool, at now: Date) {
        guard life != .dead else { return }
        life = on ? .frozen : .alive
        lastUpdate = now
    }

    mutating func setCaged(_ on: Bool) {
        guard life != .dead else { return }
        caged = on
        cagedFor = 0
    }

    mutating func revive(at now: Date) {
        guard life == .dead else { return }
        life = .alive
        hurt = .none
        starved = 0
        lastUpdate = now
        needs = PetNeeds(full: 50, energy: 50, clean: 50, happy: 50, missing: 0, love: needs.love - 40)
        needs.clamp()
    }

    mutating func remember(_ text: String, at now: Date) {
        memories = Array((memories + [PetMemory(date: now, text: text)]).suffix(20))
    }
}
