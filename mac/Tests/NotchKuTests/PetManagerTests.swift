import CoreGraphics
import Foundation
import Testing
@testable import NotchKu

@MainActor
struct PetManagerTests {
    final class Clock { var now = Date(timeIntervalSince1970: 1_800_000_000) }
    let clock = Clock()
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pet-test-\(UUID().uuidString)")
    var file: URL { dir.appendingPathComponent("pet.json") }
    let away = PetInput(cursor: CGPoint(x: -500, y: -500))
    let desk = CGPoint(x: 400, y: 300)

    func manager(adopted: Bool = true) -> PetManager {
        let m = PetManager(file: file, clock: { [clock] in clock.now }, mind: PetMind(chooser: nil))
        m.setScreen(CGRect(x: 0, y: 0, width: 1440, height: 900), door: CGPoint(x: 720, y: 868))
        m.setEnabled(true)
        if adopted { m.adopt(name: "Mochi", breed: .tiga); m.setTraits(PetTraits()) }
        return m
    }
    func minutes(_ m: PetManager, _ n: Int) {
        for _ in 0..<n { clock.now += 60; m.minuteTick(music: false, idle: 0) }
    }
    func frames(_ m: PetManager, _ seconds: Double) {
        for _ in 0..<Int(seconds * 30) { m.frame(1 / 30, input: away) }
    }

    // MARK: Simpan

    @Test func savesAndReloads() {
        let a = manager(); a.feed(); a.setFrozen(true)
        let b = manager(adopted: false)
        #expect(b.state != nil && b.state == a.state)
    }

    @Test func corruptFileIsSetAside() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try "rusak".write(to: file, atomically: true, encoding: .utf8)
        #expect(manager(adopted: false).state == nil)
        let kept = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("pet.rusak-") }
        #expect(try kept.map { try String(contentsOf: $0, encoding: .utf8) } == ["rusak"])
    }

    @Test func outOfRangeNumbersAreClamped() throws {
        _ = manager()
        var json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        var needs = try #require(json["needs"] as? [String: Any])
        needs["full"] = 900; needs["missing"] = -5
        json["needs"] = needs
        try JSONSerialization.data(withJSONObject: json).write(to: file)
        let m = manager(adopted: false)
        #expect(m.state?.needs.full == 100 && m.state?.needs.missing == 0)
    }

    @Test(arguments: ["", "   ", "tigabelashuru"]) func badNamesRejected(_ name: String) {
        let m = manager(adopted: false); m.adopt(name: name, breed: .oren)
        #expect(m.state == nil)
    }

    @Test func offMeansNoFileTouched() {
        let m = PetManager(file: file, clock: { [clock] in clock.now }, mind: PetMind(chooser: nil))
        m.setEnabled(false); m.save()
        #expect(!FileManager.default.fileExists(atPath: dir.path))
    }

    @Test func disabledTimeDoesNotCount() {
        let m = manager(); let before = m.state?.needs
        m.setEnabled(false); clock.now += 7 * 86_400; m.setEnabled(true)
        m.minuteTick(music: false, idle: 0)
        #expect(m.state?.needs == before)
    }

    // MARK: Keluar & pulang

    @Test func missesYouComesOut() {
        let m = manager(); minutes(m, 290); #expect(!m.isPeeking)
        minutes(m, 15); #expect(m.isPeeking && !m.isOut)
        frames(m, 4); #expect(m.isOut && m.motion?.goal == .approach)
    }

    @Test func staysHomeNeverLeaves() {
        let m = manager(); m.staysHome = true; minutes(m, 400); frames(m, 4)
        #expect(!m.isOut)
    }

    @Test func cagedNeverLeaves() {
        let m = manager(); m.setCaged(true); minutes(m, 400); frames(m, 4); m.goOut(); m.grabCat(at: desk)
        #expect(!m.isOut)
    }

    @Test func draggedHomeStaysThirtyMinutes() {
        let m = manager(); minutes(m, 305); frames(m, 4); #expect(m.isOut)
        m.grabCat(at: desk); #expect(m.isDragging)
        m.drag(to: CGPoint(x: 720, y: 880)); m.drop(at: CGPoint(x: 720, y: 880), inNotch: true)
        #expect(!m.isOut && !m.isDragging)
        minutes(m, 29); frames(m, 4); #expect(!m.isOut)
        minutes(m, 2); frames(m, 4); #expect(m.isOut)
    }

    @Test func droppedOutsideKeepsRoaming() {
        let m = manager(); m.grabCat(at: desk); m.drag(to: desk); m.drop(at: desk, inNotch: false); frames(m, 1)
        #expect(m.isOut && !m.isDragging && m.motion?.pose != .drag)
    }

    @Test func ignoredCatWaitsTenMinutes() {
        let m = manager(); minutes(m, 305); frames(m, 4)
        for _ in 0..<(60 * 30) where m.motion?.goal == .approach {
            m.frame(1 / 30, input: PetInput(cursor: CGPoint(x: 700, y: 400)))
        }
        #expect(m.motion?.goal == .roam)
        minutes(m, 9); #expect(m.motion?.goal == .roam)
        minutes(m, 2); #expect(m.motion?.goal == .approach)
    }

    @Test func freezeWhileOutGoesHome() {
        let m = manager(); m.goOut(); #expect(m.isOut); m.setFrozen(true)
        #expect(!m.isOut && m.motion == nil)
        m.goOut(); #expect(!m.isOut)
    }

    @Test func diesAtHomeEvenIfItWasOut() {
        let m = manager(); m.goOut(); minutes(m, 75 * 60)
        #expect(m.state?.life == .dead && !m.isOut)
        m.revive(); #expect(m.state?.life == .alive)
    }

    // MARK: Bola

    func throwBall(_ m: PetManager) {
        m.grabToy(.ball, at: CGPoint(x: 720, y: 800)); m.drag(to: desk); m.drop(at: desk, inNotch: false)
    }

    @Test func ballLuresCatOut() {
        let m = manager(); throwBall(m); #expect(m.isOut)
        let happy = m.state!.needs.happy
        frames(m, 10); #expect(m.state!.needs.happy > happy)
    }

    @Test func ballInNotchBringsCatHome() {
        let m = manager(); throwBall(m); frames(m, 1)
        m.grabToy(.ball, at: desk); m.drop(at: CGPoint(x: 720, y: 880), inNotch: true)
        #expect(m.motion?.toy == nil && m.motion?.goal == .home)
        frames(m, 10); #expect(!m.isOut)
    }

    @Test func cagedCatIgnoresBall() {
        let m = manager(); m.setCaged(true); throwBall(m); frames(m, 5)
        #expect(m.motion?.toy != nil && m.motion?.toy?.hits == 0 && !m.isOut)
    }

    @Test func frozenBallCannotBeTaken() {
        let m = manager(); m.setFrozen(true); m.grabToy(.ball, at: desk)
        #expect(m.motion?.toy == nil && !m.isDragging)
    }

    // MARK: Elus

    @Test func hurtCatTurnsAwayOnce() {
        let m = manager(); m.setCaged(true); minutes(m, 125); m.setCaged(false)
        #expect(m.state?.hurt == .hurt)
        #expect(!m.petted(lying: false)); #expect(m.petted(lying: false))
        #expect(m.state?.hurt == PetHurt.none)
    }

    // MARK: Temuan pemeriksaan akhir

    @Test func calledHomeStaysThirtyMinutes() {
        let m = manager(); minutes(m, 305); frames(m, 4); #expect(m.isOut)
        m.callHome(); frames(m, 10); #expect(!m.isOut)
        minutes(m, 29); frames(m, 4); #expect(!m.isOut)
        minutes(m, 2); frames(m, 4); #expect(m.isOut)
    }

    @Test func weakCatDoesNotLeaveByItself() throws {
        _ = manager()
        var json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        var needs = try #require(json["needs"] as? [String: Any])
        needs["full"] = 8; needs["missing"] = 90
        json["needs"] = needs
        try JSONSerialization.data(withJSONObject: json).write(to: file)
        let m = manager(adopted: false); minutes(m, 1)
        #expect(m.state?.hunger == .weak && !m.isPeeking)
    }

    @Test func returningAfterMacSleepIsNoticed() {
        let m = manager(); minutes(m, 2)
        clock.now += 5 * 3600
        m.minuteTick(music: false, idle: 300) // layar baru nyala, belum disentuh
        m.minuteTick(music: false, idle: 5)
        #expect(m.state?.memories.last?.text == PetEvent.returned.story)
    }

    @Test func featureOffIsNotAnAbsence() {
        let m = manager(); minutes(m, 2)
        m.setEnabled(false); clock.now += 5 * 3600; m.setEnabled(true)
        m.minuteTick(music: false, idle: 5)
        #expect(m.state?.memories.isEmpty == true)
    }

    @Test func grabbedOnTheWayHomeStaysOut() {
        let m = manager(); m.goOut(); frames(m, 3); m.callHome()
        m.grabCat(at: desk); m.drop(at: desk, inNotch: false); frames(m, 10)
        #expect(m.isOut)
    }

    @Test func ballGrabbedOnTheWayHomeIsKept() {
        let m = manager(); m.goOut(); frames(m, 3); m.callHome()
        m.grabToy(.ball, at: desk); frames(m, 10)
        #expect(m.isDragging && m.motion?.toy != nil)
    }

    // MARK: Bola nggak ikut hilang waktu kucingnya pulang

    @Test(arguments: ["dipanggil", "dikurung", "diseret"]) func ballStaysOutWhenCatGoesHome(_ how: String) {
        let m = manager(); throwBall(m); frames(m, 2)
        switch how {
        case "dipanggil": m.callHome(); frames(m, 10)
        case "dikurung": m.setCaged(true)
        default: m.grabCat(at: desk); m.drop(at: CGPoint(x: 720, y: 880), inNotch: true)
        }
        #expect(!m.isOut && m.motion?.toy != nil && m.motion?.toy?.held == false)
        m.setCaged(false); m.goOut()
        #expect(abs((m.motion?.pos.x ?? 0) - 720) < 1) // keluarnya tetap dari pintu
    }

    @Test func ballGoesAwayWhenItCannotBePlayedWith() {
        let a = manager(); throwBall(a); a.setFrozen(true); #expect(a.motion == nil)
        let b = manager(); throwBall(b); b.setEnabled(false); #expect(b.motion == nil)
    }

    @Test func ballCanBeFetchedFromTheRoom() {
        let m = manager(); throwBall(m); m.fetchToy()
        #expect(m.motion?.toy == nil && m.isOut)
        m.setCaged(true); throwBall(m); m.fetchToy()
        #expect(m.motion == nil)
    }

    // MARK: Sifat

    /// Kucing baru dengan sifat tertentu
    func manager(_ change: (inout PetTraits) -> Void) -> PetManager {
        try? FileManager.default.removeItem(at: file)
        let m = manager(); var t = PetTraits(); change(&t); m.setTraits(t)
        return m
    }

    @Test func traitsAreSaved() {
        _ = manager { $0.clingy = 45 }
        #expect(manager(adopted: false).state?.traits.clingy == 45)
    }

    @Test func sliderMovesOneTraitInStepsOfFive() {
        let m = manager { $0.lively = 20 }
        m.setTrait(.clingy, to: 43); #expect(m.state?.traits == PetTraits(45, 20, 0, 0, 0, 0))
        m.setTrait(.clingy, to: -100); #expect(m.state?.traits.clingy == -100)
        for a in PetAxis.allCases { m.setTrait(a, to: 50); #expect(m.state?.traits[a] == 0.5) }
        #expect(m.state?.traits == PetTraits(50, 50, 50, 50, 50, 50))
    }

    @Test func oldCatComesBackWithTypicalTraits() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try PetTraitsTests.old.write(to: file, atomically: true, encoding: .utf8)
        let m = manager(adopted: false)
        #expect(m.state?.name == "Mochi" && m.state?.traits == PetBreed.oren.traits)
        m.setBreed(.persia); #expect(m.state?.traits == PetBreed.persia.traits)
    }

    @Test func clingyCatComesLookingSooner() {
        let m = manager { $0.clingy = 100 } // 20/jam, mencari di kangen 50
        minutes(m, 85); #expect(!m.isPeeking)
        minutes(m, 10); #expect(m.isPeeking)
    }

    @Test func clingyCatTriesAgainSooner() {
        let m = manager { $0.clingy = 100 }; minutes(m, 95); frames(m, 4)
        for _ in 0..<(90 * 30) where m.motion?.goal == .approach {
            m.frame(1 / 30, input: PetInput(cursor: CGPoint(x: 700, y: 400)))
        }
        #expect(m.motion?.goal == .roam)
        minutes(m, 3); #expect(m.motion?.goal == .roam)
        minutes(m, 1); #expect(m.motion?.goal == .approach)
    }

    @Test func forgivingCatSulksShorter() {
        func sulk(_ forgiving: Double) -> Int {
            let m = manager { $0.forgiving = forgiving }
            m.setCaged(true); minutes(m, 125); m.setCaged(false); m.goOut()
            #expect(!m.petted(lying: false))
            var n = 0
            while m.motion?.pose == .sulk, n < 3000 { m.frame(1 / 30, input: away); n += 1 }
            return n / 30
        }
        #expect(sulk(100) == 5 && sulk(-100) == 20)
    }

    @Test func pranksOnlyWhileOutAndNotWhenAway() {
        let m = manager { $0.cheeky = 100 } // tiap 5 menit
        minutes(m, 20); #expect(m.motion == nil && !m.isOut)
        m.goOut(); minutes(m, 1); #expect(m.motion?.goal == .prank)
        let happy = m.state!.needs.happy
        for _ in 0..<(20 * 30) { m.frame(1 / 30, input: PetInput(cursor: desk)) }
        #expect(m.motion?.goal == .roam && m.state!.needs.happy > happy)
        minutes(m, 3); #expect(m.motion?.goal == .roam)
        minutes(m, 2); #expect(m.motion?.goal == .prank)
        let b = manager { $0.cheeky = 100 }; b.goOut(); clock.now += 60; b.minuteTick(music: false, idle: 120)
        #expect(b.motion?.goal == .roam) // kamu lagi nggak di depan Mac
        let calm = manager(); calm.goOut(); minutes(calm, 30)
        #expect(calm.motion?.goal == .roam)
    }

    /// Slider dilepas → sifatnya diperlihatkan, tapi parameternya nggak diutak-atik
    @Test func showingATraitChangesNothingElse() {
        let m = manager { $0.cheeky = 90; $0.clingy = -90 }; let needs = m.state?.needs
        m.show(.cheeky); #expect(m.isOut && m.motion?.goal == .prank)
        m.show(.clingy); #expect(m.motion?.goal == .roam)
        m.show(); #expect(m.isOut)
        #expect(m.state?.needs == needs)
    }

    @Test func showingATraitRespectsHisLimits() {
        let caged = manager { $0.cheeky = 90 }; caged.setCaged(true); caged.show(.cheeky); #expect(!caged.isOut)
        let home = manager { $0.lively = 90 }; home.staysHome = true; home.show(.lively); #expect(!home.isOut)
        let lazy = manager { $0.lively = -90 }; lazy.show(.lively); #expect(!lazy.isOut) // buat apa keluar cuma buat tidur
        let plain = manager(); plain.show(); #expect(!plain.isOut)
        let busy = manager { $0.cheeky = 90 }; throwBall(busy); frames(busy, 1); busy.show(.cheeky)
        #expect(busy.motion?.goal != .prank)
    }

    // MARK: Semua mainan

    func putOut(_ m: PetManager, _ kind: PetToy.Kind) {
        m.grabToy(kind, at: CGPoint(x: 720, y: 800)); m.drag(to: desk); m.drop(at: desk, inNotch: false)
    }

    @Test(arguments: PetToy.Kind.allCases, ["dipanggil", "dikurung", "diseret", "dirawat"])
    func toyStaysOutHoweverHeGoesHome(_ kind: PetToy.Kind, _ how: String) {
        let m = manager(); putOut(m, kind); #expect(m.isOut)
        frames(m, 6) // yang kardus sudah di dalam
        if kind == .box { #expect(m.motion?.stay != nil) }
        switch how {
        case "dikurung": m.setCaged(true)
        case "diseret":
            m.grabCat(at: CGPoint(x: m.motion!.pos.x, y: m.motion!.pos.y + 50)) // badannya, bukan dinding kardusnya
            m.drop(at: CGPoint(x: 720, y: 880), inNotch: true)
        default: m.callHome(); frames(m, 15)
        }
        #expect(!m.isOut && m.motion?.toy?.kind == kind && m.motion?.toy?.held == false)
        frames(m, 5); #expect(m.motion?.toy?.kind == kind)
        m.fetchToy(); #expect(m.motion == nil)
    }

    @Test(arguments: PetToy.Kind.allCases) func toyBackInTheNotchBringsHimHome(_ kind: PetToy.Kind) {
        let m = manager(); putOut(m, kind); frames(m, 6)
        m.grabToy(kind, at: desk); m.drag(to: CGPoint(x: 720, y: 880)); frames(m, 0.2)
        m.drop(at: CGPoint(x: 720, y: 880), inNotch: true)
        #expect(m.motion?.toy == nil)
        frames(m, 10); #expect(!m.isOut)
    }

    @Test func takingAnotherToyReturnsTheFirst() {
        let m = manager(); putOut(m, .box); frames(m, 6); #expect(m.motion?.stay != nil)
        putOut(m, .mouse); frames(m, 1)
        #expect(m.motion?.toy?.kind == .mouse && m.motion?.stay == nil && m.isOut)
    }

    @Test func boxIsCarriedWithHimInside() {
        let m = manager(); putOut(m, .box); frames(m, 6)
        m.grabToy(.box, at: desk); m.drag(to: CGPoint(x: 900, y: 500)); frames(m, 1)
        #expect(m.motion?.stay != nil && m.motion?.pos.x == 900)
        m.drop(at: CGPoint(x: 900, y: 500), inNotch: false); frames(m, 1)
        #expect(m.motion?.stay != nil)
    }

    /// Di layar: bagian kardusnya yang diseret → kardusnya, badannya yang diseret → dia
    @Test func draggingTheBoxWallLiftsTheBoxNotTheCat() {
        let m = manager(); putOut(m, .box); frames(m, 6)
        let base = m.motion!.toy!.pos
        m.grabCat(at: CGPoint(x: base.x, y: base.y + 10)); frames(m, 0.2)
        #expect(m.motion?.toy?.held == true && m.motion?.dragged == false && m.motion?.stay != nil)
        m.drop(at: desk, inNotch: false); frames(m, 1)
        m.grabCat(at: CGPoint(x: desk.x, y: desk.y + 60)); frames(m, 0.2)
        #expect(m.motion?.dragged == true && m.motion?.stay == nil && m.motion?.toy?.held == false)
    }

    /// Kardus dikeluarkan waktu dia lagi menerkam kursor → begitu di dalam, dia & kardusnya tetap bisa dipegang
    @Test func boxTakenOutMidPrankCanStillBeGrabbed() {
        let m = manager { $0.cheeky = 100 }; m.goOut(); minutes(m, 1); #expect(m.motion?.goal == .prank)
        putOut(m, .box); frames(m, 8)
        #expect(m.motion?.stay != nil && m.motion?.passesClicks == false)
    }

    @Test func wandBringsHimOutWhileStillHeld() {
        let m = manager(); m.grabToy(.wand, at: desk); #expect(m.isOut && m.isDragging)
        let caged = manager(); caged.setCaged(true); caged.grabToy(.wand, at: desk)
        #expect(!caged.isOut && caged.motion?.toy?.held == true)
    }

    @Test func playingAndScratchingInTheRoomCount() {
        let m = manager(); m.play(with: .mouse)
        #expect(m.state?.needs.happy == 85 && m.state?.memories.last?.text.contains("mouse") == true)
        m.amuse(); #expect(m.state?.needs.happy == 90)
    }
}
