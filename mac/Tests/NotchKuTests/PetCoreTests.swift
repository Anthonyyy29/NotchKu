import Foundation
import Testing
@testable import NotchKu

struct PetCoreTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    /// Kucing biasa (semua sifat 0)
    func cat() -> PetState {
        var s = PetState(name: "Mochi", breed: .tiga, now: t0)
        s.traits = PetTraits()
        return s
    }
    /// Mac menyala: maju per menit
    func awake(_ s: inout PetState, from: Date, hours: Double, resting: Bool = false) -> Date {
        var t = from
        for _ in 0..<Int(hours * 60) { t += 60; s.advance(to: t, resting: resting, music: false) }
        return t
    }

    @Test func needsDropPerHour() {
        var s = cat(); _ = awake(&s, from: t0, hours: 1)
        #expect(abs(s.needs.full - 76) < 0.01 && abs(s.needs.energy - 72) < 0.01)
        #expect(abs(s.needs.clean - 78.5) < 0.01 && abs(s.needs.happy - 67) < 0.01)
        #expect(abs(s.needs.missing - 30) < 0.01 && s.needs.love == 30)
    }
    @Test func longGapCountsEightHoursAndNeverKills() {
        var s = cat(); s.needs.full = 0
        s.advance(to: t0 + 30 * 86_400, resting: false, music: false)
        #expect(s.life == .alive && s.hunger == .dying && s.needs.missing == 100)
        var f = cat(); f.advance(to: t0 + 30 * 86_400, resting: false, music: false)
        #expect(abs(f.needs.full - 48) < 0.01)
    }
    @Test func clockMovedBackIsHarmless() {
        var s = cat(); s.advance(to: t0 - 86_400, resting: false, music: false)
        #expect(s.needs == cat().needs)
        s.advance(to: t0 - 86_400 + 60, resting: false, music: false)
        #expect(s.needs.full < 80 && s.needs.full > 79)
    }
    @Test func starvesAfter48AwakeHoursAndFoodCancels() {
        var s = cat(); s.needs.full = 0
        var t = awake(&s, from: t0, hours: 47); #expect(s.life == .alive)
        let fed = s.care(.feed, at: t); #expect(fed && s.needs.full == 40 && s.hunger == .fine)
        s.needs.full = 0
        t = awake(&s, from: t, hours: 47); #expect(s.life == .alive)
        _ = awake(&s, from: t, hours: 1.1); #expect(s.life == .dead)
        let late = s.care(.feed, at: t); #expect(!late)
    }
    @Test func frozenStopsEverything() {
        var s = cat(); s.setFrozen(true, at: t0); let before = s.needs
        let t = awake(&s, from: t0, hours: 100); let fed = s.care(.feed, at: t); #expect(s.needs == before && !fed)
        s.setFrozen(false, at: t); _ = awake(&s, from: t, hours: 1)
        #expect(abs(s.needs.full - 76) < 0.01)
    }
    @Test func reviveKeepsIdentity() {
        var s = cat(); s.remember("diberi makan", at: t0); s.needs.love = 46; s.life = .dead
        s.revive(at: t0)
        #expect(s.life == .alive && s.needs == PetNeeds(full: 50, energy: 50, clean: 50, happy: 50, missing: 0, love: 6))
        #expect(s.name == "Mochi" && s.adopted == t0 && s.memories.count == 1)
    }
    @Test func hurtNeedsTwoStrokes() {
        var s = cat(); s.setCaged(true); let t = awake(&s, from: t0, hours: 2.1)
        #expect(s.hurt == .hurt)
        let m = s.needs.missing
        let first = s.care(.pet, at: t)
        #expect(!first && s.hurt == .softening && s.needs.missing == m)
        let second = s.care(.pet, at: t + 11)
        #expect(second && s.hurt == .none && s.needs.missing == max(0, m - 30))
    }
    @Test func petEffectOncePerMinuteAndLoveCappedPerDay() {
        var s = cat(); let a = s.care(.pet, at: t0), b = s.care(.pet, at: t0 + 30); #expect(a && !b)
        #expect(s.needs.love == 32)
        for i in 1...15 { s.care(.pet, at: t0 + Double(i) * 61) }
        #expect(s.needs.love == 50) // mentok +20 sehari
        s.care(.pet, at: t0 + 90_000)
        #expect(s.needs.love == 52)
    }
    /// Versi lama menghitungnya satu-satu, jadi sisa jatah hari itu bisa ganjil
    @Test func oldSaveStaysWithinTheDailyCap() throws {
        var s = cat(); s.care(.feed, at: t0)
        var json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(s)) as? [String: Any])
        json["loveToday"] = 5
        s = try JSONDecoder().decode(PetState.self, from: JSONSerialization.data(withJSONObject: json))
        s.needs.love = 35
        for _ in 0..<12 { s.care(.feed, at: t0) }
        #expect(s.needs.love == 50)
    }
    @Test func sixSwatsMakeDirty() {
        var s = cat(); for _ in 0..<6 { s.care(.swat, at: t0) }
        #expect(s.needs.clean == 75 && s.needs.happy == 88 && s.needs.energy == 68 && s.needs.missing == 0)
    }
    @Test func keepsTwentyMemories() {
        var s = cat(); for i in 0..<30 { s.remember("\(i)", at: t0) }
        #expect(s.memories.count == 20 && s.memories.last?.text == "29")
    }
}
