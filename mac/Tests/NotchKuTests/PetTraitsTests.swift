import Foundation
import Testing
@testable import NotchKu

struct PetTraitsTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    func cat(_ t: PetTraits) -> PetState {
        var s = PetState(name: "Mochi", breed: .tiga, now: t0)
        s.traits = t
        return s
    }
    /// Maju per menit sampai syaratnya kena, hasilnya jam. `fed` = disuapin terus, biar nggak keburu mati
    func hours(_ s: PetState, resting: Bool = false, fed: Bool = false, until done: (PetState) -> Bool) -> Double {
        var s = s, n = 0
        while !done(s), n < 200 * 60 {
            n += 1
            s.advance(to: t0 + Double(n) * 60, resting: resting, music: false)
            if fed { s.needs.full = 100 }
        }
        return Double(n) / 60
    }

    // MARK: Angka

    @Test func plainCatKeepsTheOldNumbers() {
        let t = PetTraits()
        #expect(t.missing == 10 && t.charge == 25 && t.drain == 8 && t.hunger == 4 && t.dirt == 1.5 && t.boredom == 3)
        #expect(t.seekAt == 70 && t.patience == 20 && t.seekAgain == 600 && t.swats == 6 && t.begsAt == 0)
        #expect(t.prankEvery == nil && t.hurtAt == 90 && t.sulk == 10)
    }

    @Test func clingyCatMissesYouSooner() {
        func wait(_ t: PetTraits) -> Double { hours(cat(t)) { $0.needs.missing >= $0.traits.seekAt } }
        let clingy = wait(PetTemplate.clingy.traits(.tiga)), plain = wait(PetTraits()), aloof = wait(PetTemplate.aloof.traits(.tiga))
        #expect(clingy < plain / 2 && aloof > plain * 2)
    }

    @Test func livelyCatRechargesFaster() {
        func rest(_ t: PetTraits) -> Double {
            var s = cat(t); s.needs.energy = 20
            return hours(s, resting: true) { $0.needs.energy >= 100 }
        }
        #expect(rest(PetTemplate.lively.traits(.tiga)) < rest(PetTraits()))
        #expect(rest(PetTemplate.lazy.traits(.tiga)) > rest(PetTraits()))
    }

    @Test func forgivingCatIsNeverHurtByWaiting() {
        var t = PetTraits(); t.forgiving = 100
        #expect(hours(cat(t), fed: true) { $0.hurt == .hurt } == 200)
        t.forgiving = -100
        #expect(hours(cat(t)) { $0.hurt == .hurt } < hours(cat(PetTraits())) { $0.hurt == .hurt })
    }

    @Test func greedyCatEnjoysFoodAndScratchingIsSmallFun() {
        var t = PetTraits(); t.greedy = 100
        var s = cat(t); s.care(.feed, at: t0); #expect(s.needs.happy == 80)
        s = cat(PetTraits()); s.care(.feed, at: t0); #expect(s.needs.happy == 70)
        s.needs.love = 30; s.care(.amuse, at: t0)
        #expect(s.needs.happy == 75 && s.needs.energy == 77 && s.needs.love == 30)
    }

    // MARK: Tulisan di bawah slider = yang benar-benar terjadi

    @Test(arguments: PetTemplate.allCases) func captionsMatchTheSimulation(_ template: PetTemplate) throws {
        let t = template.traits(.oren)
        func number(_ text: String, after: String) throws -> Double {
            let rest = try #require(text.range(of: after)).upperBound
            let digits = text[rest...].prefix { $0.isNumber || $0 == "," }
            return try #require(Double(digits.replacingOccurrences(of: ",", with: ".")))
        }
        func fresh() -> PetState { var s = cat(t); s.needs = PetNeeds(full: 100, energy: 20, clean: 100, happy: 50, missing: 0, love: 30); return s }
        let seek = hours(fresh()) { $0.needs.missing >= $0.traits.seekAt }
        #expect(abs(try number(t.caption(.clingy), after: "Mencari kamu setelah ") - seek) <= 0.6)
        let nap = hours(fresh(), resting: true) { $0.needs.energy >= 100 }
        #expect(abs(try number(t.caption(.lively), after: "Tidur ") - nap) <= 0.6)
        #expect(t.caption(.lively).contains("\(t.swats) tepukan"))
        let hungry = hours(fresh()) { $0.needs.full <= 30 }
        #expect(abs(try number(t.caption(.greedy), after: "Lapar lagi setelah ") - hungry) <= 0.6)
        let dirty = hours(fresh(), fed: true) { $0.needs.clean <= 15 }
        #expect(abs(try number(t.caption(.neat), after: "Kelihatan kotor setelah ") - dirty) <= 0.6)
    }

    // MARK: Template & ras

    @Test func templatesAreTellable() {
        for b in PetBreed.allCases {
            for t in PetTemplate.allCases { #expect(PetTemplate.matching(t.traits(b), b) == t) }
        }
        var custom = PetTraits(); custom.cheeky = 35
        #expect(PetTemplate.matching(custom, .oren) == nil)
    }

    @Test func typicalTraitsFollowTheBreedButOwnTraitsStay() {
        var s = PetState(name: "Mochi", breed: .oren, now: t0)
        #expect(s.traits == PetBreed.oren.traits)
        s.breed = .persia; #expect(s.traits == PetBreed.persia.traits)
        s.traits = PetTraits(); s.breed = .siam; #expect(s.traits == PetTraits())
        s.traits = PetBreed.siam.traits; s.breed = .fold; #expect(s.traits == PetBreed.fold.traits)
    }

    // MARK: File

    /// Bentuk pet.json sebelum ada sifat
    static let old = """
    {"adopted":757382400,"breed":"oren","caged":false,"cagedFor":0,"hurt":"none","lastPet":757382400,"lastUpdate":757382400,
    "life":"alive","loveDay":757382400,"loveToday":1,"memories":[{"date":757382400,"text":"The owner petted him."}],"name":"Mochi",
    "needs":{"clean":70,"energy":60,"full":50,"happy":40,"love":35,"missing":20},"starved":0,"swats":3}
    """

    @Test func oldFileStillOpensWithTypicalTraits() throws {
        let s = try JSONDecoder().decode(PetState.self, from: Data(Self.old.utf8))
        #expect(s.name == "Mochi" && s.needs.love == 35 && s.memories.count == 1)
        #expect(s.traits == PetBreed.oren.traits)
    }

    @Test func traitsSurviveSaving() throws {
        var t = PetTraits(); t.clingy = 45
        let s = cat(t)
        #expect(try JSONDecoder().decode(PetState.self, from: JSONEncoder().encode(s)) == s)
    }

    @Test func absurdTraitsStayHarmless() {
        for v in [1e9, -1e9] {
            var s = cat(PetTraits(v, v, v, v, v, v))
            #expect((3...12).contains(s.traits.swats) && s.traits.patience.isFinite)
            s.advance(to: t0 + 60, resting: false, music: false)
            #expect((0...100).contains(s.needs.energy) && s.needs.energy > 70)
        }
    }

    // MARK: Tingkah santai

    @Test func idleFollowsTraits() {
        let steps = stride(from: 0.0, to: 1, by: 0.001)
        func share(_ p: PetPose, _ t: PetTraits) -> Double { Double(steps.filter { t.idle($0) == p }.count) / 1000 }
        // Biasa: duduk 2 dari 8, sisanya 1 dari 8 — sama dengan daftar yang lama
        #expect(abs(share(.sit, PetTraits()) - 0.25) < 0.01)
        for p in [PetPose.lick, .yawn, .stretch, .scratch, .sleep, .roll] { #expect(abs(share(p, PetTraits()) - 0.125) < 0.01) }
        #expect(share(.sleep, PetTemplate.lazy.traits(.oren)) > 0.25)
        #expect(share(.sleep, PetTemplate.lively.traits(.oren)) < 0.05)
        var neat = PetTraits(); neat.neat = 100
        #expect(share(.lick, neat) > 0.35 && share(.scratch, neat) < 0.03)
        #expect(PetTraits().idle(0.5) == .stretch && PetTraits().idle(1) == .sit)
    }

    @Test func personalityIsReadableForTheModel() {
        #expect(PetTraits().personality == "proud, secretly clingy")
        #expect(PetTraits(90, -50, 0, 10, 0, 0).personality == "very clingy, lazy")
    }
}
