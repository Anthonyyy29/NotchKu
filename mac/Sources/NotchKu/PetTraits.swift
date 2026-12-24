import Foundation

// MARK: - Sifat kucing: enam slider, dan semua angka yang turun dari situ

enum PetAxis: CaseIterable {
    case clingy, lively, greedy, neat, cheeky, forgiving

    /// Nama ujung kiri slider
    var low: String {
        switch self {
        case .clingy: return "Cuek"
        case .lively: return "Mager"
        case .greedy: return "Susah makan"
        case .neat: return "Jorok"
        case .cheeky: return "Kalem"
        case .forgiving: return "Ngambekan"
        }
    }

    /// Nama ujung kanan slider
    var high: String {
        switch self {
        case .clingy: return "Manja"
        case .lively: return "Energik"
        case .greedy: return "Rakus"
        case .neat: return "Rapi"
        case .cheeky: return "Usil"
        case .forgiving: return "Pemaaf"
        }
    }

    var value: WritableKeyPath<PetTraits, Double> {
        switch self {
        case .clingy: return \.clingy
        case .lively: return \.lively
        case .greedy: return \.greedy
        case .neat: return \.neat
        case .cheeky: return \.cheeky
        case .forgiving: return \.forgiving
        }
    }
}

/// Tiap sifat −100…100, 0 = kucing biasa
struct PetTraits: Codable, Equatable {
    var clingy = 0.0, lively = 0.0, greedy = 0.0, neat = 0.0, cheeky = 0.0, forgiving = 0.0

    init() {}
    init(_ clingy: Double, _ lively: Double, _ greedy: Double, _ neat: Double, _ cheeky: Double, _ forgiving: Double) {
        self.clingy = clingy; self.lively = lively; self.greedy = greedy
        self.neat = neat; self.cheeky = cheeky; self.forgiving = forgiving
    }

    /// −1…1
    subscript(_ a: PetAxis) -> Double { min(1, max(-1, self[keyPath: a.value] / 100)) }

    // MARK: Per jam

    var missing: Double { 10 * pow(2, self[.clingy]) }
    var charge: Double { 25 * pow(2, self[.lively]) }
    var drain: Double { 8 * pow(2, -self[.lively]) }
    var hunger: Double { 4 * pow(1.5, self[.greedy]) }
    var dirt: Double { 1.5 * pow(2, -self[.neat]) }
    var boredom: Double { 3 * pow(2, self[.cheeky]) }

    // MARK: Batas & lama (detik)

    /// Kangen segini → dia mencari kamu
    var seekAt: Double { 70 - 20 * self[.clingy] }
    /// Sabar segini lama di samping kursor
    var patience: Double { 20 * pow(2, self[.clingy]) }
    var seekAgain: Double { 600 * pow(3, -self[.clingy]) }
    /// Tepukan sebelum dia capek main
    var swats: Int { Int((6 * pow(2, self[.lively])).rounded()) }
    /// Kenyang di bawah ini → menunggu di mangkuk
    var begsAt: Double { self[.greedy] > 0 ? 30 + 40 * self[.greedy] : 0 }
    /// Jarak antara dua kali menerkam kursor. nil = nggak pernah
    var prankEvery: Double? { self[.cheeky] > 0.1 ? 300 / self[.cheeky] : nil }
    /// Kangen segini → sakit hati. Di atas 100 = nggak pernah
    var hurtAt: Double { 90 + 15 * self[.forgiving] }
    var sulk: Double { 10 * pow(2, -self[.forgiving]) }

    // MARK: Tingkah santai

    func idle(_ random: Double) -> PetPose {
        let e = self[.lively], neat = self[.neat]
        let weights: [(PetPose, Double)] = [
            (.sit, 2 - 1.5 * self[.cheeky]), (.lick, 1 + 3 * max(0, neat)), (.yawn, 1 - 0.7 * e),
            (.stretch, 1 + max(0, e)), (.scratch, 1 - 0.9 * neat), (.sleep, e < 0 ? 1 - 3 * e : 1 - e),
            (.roll, 1 + max(0, -e)),
        ]
        var left = random * weights.reduce(0) { $0 + $1.1 }
        for (pose, weight) in weights {
            if left < weight { return pose }
            left -= weight
        }
        return .sit
    }

    // MARK: Tulisan

    /// Akibatnya, pakai angka yang benar-benar jalan
    func caption(_ a: PetAxis) -> String {
        func jam(_ h: Double) -> String {
            let v = h < 10 ? (h * 2).rounded() / 2 : h.rounded()
            return (v == v.rounded() ? "\(Int(v))" : "\(v)".replacingOccurrences(of: ".", with: ",")) + " jam"
        }
        let t = self[a], strong = t > 1.0 / 3, weak = t < -1.0 / 3
        switch a {
        case .clingy:
            return "Mencari kamu setelah \(jam(seekAt / missing))"
                + (strong ? ", habis dielus ikut kursor." : weak ? ", habis dielus langsung pergi." : " ditinggal.")
        case .lively:
            return "Tidur \(jam(80 / charge)) sudah segar, capek main setelah \(swats) tepukan."
        case .greedy:
            return "Lapar lagi setelah \(jam(70 / hunger))" + (begsAt > 0 ? ", lalu menunggu di mangkuk." : ".")
        case .neat:
            return "Kelihatan kotor setelah \(jam(85 / dirt))"
                + (strong ? ", rajin menjilati badan." : weak ? ", sering garuk-garuk." : ".")
        case .cheeky:
            guard let prankEvery else { return "Tidak mengganggu kursormu." }
            return "Mengejar kursormu tiap \(Int((prankEvery / 60).rounded())) menit, kecuali kamu mengetik."
        case .forgiving:
            return (hurtAt > 100 ? "Tidak gampang sakit hati" : "Sakit hati setelah ditinggal \(jam(hurtAt / missing))")
                + ", ngambek \(Int(sulk.rounded())) detik."
        }
    }

    /// Buat model bahasa
    var personality: String {
        let words: [(PetAxis, String, String)] = [
            (.clingy, "aloof", "clingy"), (.lively, "lazy", "energetic"), (.greedy, "picky about food", "greedy for food"),
            (.neat, "messy", "obsessively clean"), (.cheeky, "calm", "mischievous"), (.forgiving, "easily offended", "forgiving"),
        ]
        let said = words.compactMap { a, low, high -> String? in
            let t = self[a]
            guard abs(t) > 1.0 / 3 else { return nil }
            return (abs(t) > 2.0 / 3 ? "very " : "") + (t < 0 ? low : high)
        }
        return said.isEmpty ? "proud, secretly clingy" : said.joined(separator: ", ")
    }
}

extension PetBreed {
    /// Sifat khas rasnya
    var traits: PetTraits {
        switch self {
        case .oren: return PetTraits(20, 50, 80, -40, 80, 50)
        case .tiga: return PetTraits(-40, 20, 0, 50, 50, -70)
        case .kampung: return PetTraits(-40, 60, 40, -30, 30, 30)
        case .siam: return PetTraits(90, 50, 0, 20, 60, -50)
        case .tuxedo: return PetTraits(20, 60, 20, 40, 60, 20)
        case .fold: return PetTraits(60, -50, 20, 10, -50, 80)
        case .persia: return PetTraits(50, -70, 10, 60, -60, -20)
        case .sphynx: return PetTraits(80, 60, 70, -50, 40, 40)
        }
    }
}

enum PetTemplate: CaseIterable {
    case breed, plain, clingy, aloof, lively, lazy, greedy, cheeky

    var label: String {
        switch self {
        case .breed: return "Khas rasnya"
        case .plain: return "Biasa"
        case .clingy: return "Manja"
        case .aloof: return "Cuek"
        case .lively: return "Energik"
        case .lazy: return "Mager"
        case .greedy: return "Rakus"
        case .cheeky: return "Usil"
        }
    }

    func traits(_ b: PetBreed) -> PetTraits {
        switch self {
        case .breed: return b.traits
        case .plain: return PetTraits()
        case .clingy: return PetTraits(90, 0, 10, 10, 10, -40)
        case .aloof: return PetTraits(-90, -10, 0, 50, -30, -30)
        case .lively: return PetTraits(10, 90, 40, -20, 40, 30)
        case .lazy: return PetTraits(20, -90, 40, 0, -60, 40)
        case .greedy: return PetTraits(30, -20, 100, -40, 10, 40)
        case .cheeky: return PetTraits(10, 60, 20, -40, 90, 20)
        }
    }

    /// nil = slidernya diatur sendiri
    static func matching(_ t: PetTraits, _ b: PetBreed) -> PetTemplate? {
        allCases.first { $0.traits(b) == t }
    }
}
