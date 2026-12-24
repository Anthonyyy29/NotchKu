# Karakter & Mainan Kucing Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Sifat kucing bisa diatur dengan slider dan template, tiang garukannya dipakai sungguhan, dan ada tiga mainan baru.

**Architecture:** `PetTraits` (murni) menghitung semua angka dari enam sifat; `PetState`, `PetMotion`, `PetRoomScene`, dan `PetMind` membaca angka dari sana, tidak ada yang menyimpan angkanya sendiri. `PetBall` diganti `PetToy` (satu mainan di layar, 4 jenis). Kucing di dalam kardus digambar jadi satu gambar di panel kucing.

**Tech Stack:** Swift 5.9, SwiftUI, AppKit, Swift Testing. Tanpa dependency baru.

**Spec:** `docs/superpowers/specs/2026-12-24-pet-design.md` (bagian Karakter, Mainan, Rumah, Parameter).

## Global Constraints

- Branch `release/next`. Tidak ada `git push`.
- `pet.json` versi lama harus tetap terbaca. Kucing user tidak boleh hilang.
- Mainan tidak pernah hilang sendiri. Letak perabot lama tidak digeser.
- Kucing tidak pernah menampilkan kata, tidak melompat waktu dielus, dielus saat rebahan tetap rebahan (juga di kardus), dan matanya terbuka waktu berburu.
- Di rumah dia tidur di kasur sampai energinya penuh; pengecualian: yang rakus dan lapar menunggu di mangkuk.
- Karakter Biasa (semua 0) = angka dan kelakuan yang sekarang.
- Teks UI bahasa Indonesia santai. Semua perintah dari `mac/`; tiap task selesai dengan `swift test` lolos semua, lalu commit dengan path eksplisit.

## Review Focus

1. `pet.json` lama tanpa sifat, atau sifat di luar batas (1e9) → kucingnya tetap ada, angkanya wajar (Task 1).
2. Kardus diambil, dipindah, atau kucing dipanggil waktu dia di dalam atau lagi loncat → dia keluar dengan benar, tidak nyangkut (Task 3).
3. Mac sempat macet (selang gambar 0,3 detik) waktu tongkat dipegang → bulunya tidak terlempar jauh (Task 3).
4. Mengetik waktu dia mau menerkam kursor → dia menunggu; klik selama diterkam tetap sampai ke app di bawahnya (Task 3, 5).
5. Mainan lain diambil waktu satu mainan masih di layar, atau kucing dikurung → tidak ada mainan yang hilang (Task 4).

---

### Task 1: Sifat

**Files:** Create `Sources/NotchKu/PetTraits.swift`, `Tests/NotchKuTests/PetTraitsTests.swift`. Modify `PetCore.swift`, `PetCoreTests.swift`.

**Produces:**
```swift
enum PetAxis: CaseIterable { case clingy, lively, greedy, neat, cheeky, forgiving; var low: String; var high: String }
struct PetTraits: Codable, Equatable {          // tiap sifat −100…100, urutan sama dengan PetAxis
    init(); init(_ clingy: Double, _ lively: Double, _ greedy: Double, _ neat: Double, _ cheeky: Double, _ forgiving: Double)
    subscript(_ a: PetAxis) -> Double { get }   // −1…1, dijepit
    var missing, charge, drain, hunger, dirt, boredom: Double          // per jam
    var seekAt, patience, seekAgain, begsAt, hurtAt, sulk: Double      // detik untuk patience, seekAgain, sulk
    var prankEvery: Double?                                             // detik
    var swats: Int
    func idle(_ random: Double) -> PetPose
    func caption(_ a: PetAxis) -> String
    var personality: String
}
enum PetTemplate: CaseIterable { case breed, plain, clingy, aloof, lively, lazy, greedy, cheeky
    var label: String; func traits(_ b: PetBreed) -> PetTraits; static func matching(_ t: PetTraits, _ b: PetBreed) -> PetTemplate? }
extension PetBreed { var traits: PetTraits }
// PetState: var traits: PetTraits { get set }; PetCare.amuse (senang +5, energi −3, tanpa sayang)
```

- [ ] Tes: Biasa = angka lama; Manja kangen lebih cepat; Energik terisi lebih cepat; file tanpa sifat terbaca dan memakai khas rasnya; khas ras ikut ras, sifat sendiri tidak; nilai 1e9 dijepit; `idle` Biasa = daftar lama; angka di `caption` cocok dengan simulasi `advance`.
- [ ] `swift test` → gagal kompilasi (`PetTraits` belum ada). Tulis kodenya. `swift test` → lolos. Commit.

### Task 2: Gambar

**Files:** Create `Sources/NotchKu/PetToyArt.swift`. Modify `PetSprites.swift`, `Support/Pet/make-sprites.py`, `Support/Pet/*.png`, `PetSpritesTests.swift`.

**Produces:** `PetPose.claw` (paling akhir); `PetSprites.boxed(_ pose:frame:flip:look:duck:) -> CGImage?` (alas kardus di baris 72); `typealias PetPlot = (Int, Int, Int, Int, Int) -> Void`; `PetToyArt.mouse/wand/boxBack/boxFront/ball(_ p: PetPlot, …)`; `enum PetToyLook: Equatable`, `PetToyArt.image(_ look: PetToyLook) -> CGImage?` (104×104, mainan di tengah).

- [ ] Tes: `everyPoseHasPixels` mencakup `claw`; di bawah bibir kardus tidak ada piksel kucing di luar dinding kardus; `duck` 12 menyembunyikan badan; tiap mainan punya gambar.
- [ ] Buat ulang PNG; 24 baris lama harus sama piksel demi piksel dengan versi di git. Commit.

### Task 3: Mainan dan gerak

**Files:** Create `Sources/NotchKu/PetToy.swift`, `Tests/NotchKuTests/PetToyTests.swift`. Modify `PetMotion.swift`, `PetMotionTests.swift`, dan pemanggil `PetBall` (`PetManager`, `PetWindow`, `PetRoomView`).

**Produces:**
```swift
struct PetToy { enum Kind: CaseIterable { case ball, mouse, wand, box }
    init(_ kind: Kind, at: CGPoint, held: Bool = false); let kind: Kind
    var pos: CGPoint, vel: CGVector, held: Bool, hits: Int, done: Bool
    mutating func carry(to cursor: CGPoint); mutating func move(_ dt: TimeInterval, in area: CGRect, chased: Bool, random: () -> Double)
    func contains(_ p: CGPoint) -> Bool; static func throwVelocity(_:) -> CGVector }
struct PetBoxStay { private(set) var duck: Int }        // dipakai di layar dan di kamar
// PetMotion: var traits; var toy: PetToy?; stay: PetBoxStay?; goal .follow, .prank; afterPetting(_: PetReaction); dropToy(velocity:)
```

- [ ] Tes lama bola tetap lolos dengan nama baru. Tes baru: tikus ditangkap lalu lepas lagi, berhenti waktu dia puas; bulu ditepuk sebanyak `swats`; kardus: masuk, ngumpet, nongol, keluar, tetap di tempatnya; dielus di kardus; dipanggil/diseret dari kardus; ikut kursor habis dielus (Manja), pergi (Cuek); menerkam kursor lalu selesai, tidak waktu mengetik; selang 0,3 detik aman.
- [ ] Merah → hijau → commit.

### Task 4: Emosi dan pengatur

**Files:** Modify `PetMind.swift`, `PetManager.swift`, tesnya.

**Produces:** `PetManager.grabToy(_:at:)`, `fetchToy()`, `play(with:)`, `amuse()`, `setTraits(_:)`, `show(_ a: PetAxis)`.

- [ ] Tes: pilihan reaksi menurut sifat tetap 3 dan berbeda; prompt berisi sifat; mencari kamu di `seekAt`; jeda `seekAgain`; menerkam kursor tiap `prankEvery` hanya di luar; mainan tidak hilang di semua cara pulang × 4 jenis; mainan lain diambil → yang tadi kembali ke kamar; sifat tersimpan; `show` tidak mengubah parameter dan tidak mengeluarkan kucing yang dikurung atau "jangan keluar sendiri".
- [ ] Merah → hijau → commit.

### Task 5: Panel di layar

**Files:** Modify `PetWindow.swift`, `PetWindowTests.swift`.

- [ ] Panel bola jadi panel mainan 208 pt; waktu dia di kardus, panel kucing memakai `boxed` dan panel mainan disembunyikan; menyeret bagian kardus memegang kardusnya; selama menerkam kursor panelnya tembus klik.
- [ ] `swift test` → commit.

### Task 6: Kamar

**Files:** Modify `PetRoomView.swift`, `PetRoomTests.swift`.

**Produces:** `PetRoomLayout.mouse/wand/box`, `toy(at:) -> PetToy.Kind?`; `PetRoomScene.step(_:_:boxHere:)`, `scratchPost`, `climbIn`.

- [ ] Tes: perabot baru muat dan tidak saling menutup di tiap ukuran notch; bangun tidur → menggaruk tiang; yang rakus menunggu di mangkuk; kardus di kamar: masuk, keluar, dan keluar kalau kardusnya diambil.
- [ ] Merah → hijau. Lihat kamarnya sebagai gambar. Commit.

### Task 7: Pengaturan

**Files:** Modify `PetRoomView.swift` (`PetSettingsSection`).

- [ ] Template 4×2, enam slider dengan angka di bawahnya, nama template atau "Atur sendiri". Lihat sebagai gambar terang dan gelap. Commit.

### Task 8: Selesai

- [ ] `BUILD.md` diperbarui. Salinan `pet.json` user terbaca oleh versi baru.
- [ ] Periksa sendiri seluruh perubahan (tanpa subagent, sesuai permintaan user), perbaiki yang penting dengan tes.
- [ ] Ukur CPU, `./build.sh --install`, pastikan kucing dan Vault user masih ada.
