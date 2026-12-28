# NotchKu — Panduan Build & Catatan Pengembangan

Dokumen ini buat nge-build ulang NotchKu kapan aja, plus catatan lengkap biar gampang
lanjut ngembangin lagi (sendiri atau bareng AI) tanpa harus jelasin dari awal.

---

## 1. Ringkasan

**NotchKu** = app "Dynamic Notch" buat MacBook (ala NotchNook / Boring Notch).
Hover kursor ke notch → notch melebar jadi panel kecil.

| Fitur | Keterangan |
|---|---|
| 🏠 Home | Now Playing (Spotify / Apple Music / YouTube Music di browser) + kontrol, jam, tanggal, acara kalender hari ini |
| 🗂️ Shelf | Drag file ke notch buat disimpen sementara, drag keluar lagi kapan aja |
| 🪞 Mirror | Ngaca pakai kamera depan + **foto, video (bisa pakai suara), GIF boomerang 3 detik**, timer 3/5/10 detik, ring light, filter (Hitam Putih/Hangat/Dingin/Vintage), zoom 1–3x. Hasil ke ~/Pictures/NotchKu + otomatis masuk Shelf |
| 🔋 Charging | Colok charger → notch nampilin ⚡ + persen baterai ~3,5 detik |
| 📋 Clipboard | Tab riwayat teks/gambar yang di-copy (jumlahnya diatur 5–50 di Pengaturan), klik buat copy ulang |
| 📸 Screenshot → Shelf | Screenshot baru otomatis masuk Shelf + live activity sebentar |
| 📡 AirDrop | Kirim file di Shelf via AirDrop (klik tombol / drop file ke tombol AirDrop) |
| ⌨️ Shortcut | ⇧⌘V (bisa diganti/dimatiin) buka tab Clipboard + langsung bisa ngetik cari |
| 📌 Pin & cari | Pin item clipboard (nggak kehapus, disimpen ke disk), cari di riwayat, Enter = copy hasil pertama |
| ⬇️ Download | File baru di ~/Downloads → live activity + otomatis masuk Shelf |
| 📥 Media Downloader | Tab Download: paste link Spotify (Embed → YouTube Music + tag/cover MP3), YouTube (MP4/MP3 + playlist), dan Instagram (Reels/video `yt-dlp`, foto/carousel `gallery-dl`). Modal konfirmasi playlist, live activity progres, hasil ke `~/Downloads` + Shelf |
| ⚡ Aksi cepat | Klik kanan file Shelf: copy path, ZIP, ubah gambar ke JPG/PNG |
| 🧹 Auto-clear | File di Shelf hilang sendiri setelah 1–24 jam (opsional) |
| 🎚️ Musik | Klik/geser progress bar buat lompat, slider volume Spotify/Music, klik cover/judul = buka lagu di Spotify/Music |
| 🎤 Lirik | Lirik berjalan di dalam pulau waktu notch nutup — dibelah kiri+kanan notch (atau kiri aja), lebar ngikutin teks, kepanjangan → teks jalan. Sumber LRCLIB |
| 🖱️ Tab hover | Pindah tab cukup di-hover (jeda 0,12 dtk biar nggak ke-ganti waktu kursor lewat), bisa dimatiin di Pengaturan |
| ✅ Reminder | Agenda di Home (acara kalender + reminder digabung, urut waktu, bisa dicentang) dan/atau tab Reminder sendiri (lengkap + tambah reminder). Sinkron sama iPhone lewat iCloud |
| 🎵 Live activity | Musik main → cover album + equalizer di samping notch waktu notch nutup |
| ⚙️ Pengaturan | Jendela settings (menu bar → Pengaturan… / ⌘, atau tombol ⚙️ di notch) |

- Bahasa: **Swift 5.9 + SwiftUI + AppKit**, dibangun pakai **Swift Package Manager** (tanpa file .xcodeproj)
- Target: **macOS 14 Sonoma ke atas**, Apple Silicon & Intel (universal)
- App jalan sebagai *accessory* (nggak ada ikon di Dock, cuma ikon di menu bar)
- Lokasi project: `~/projects/NotchKu`

---

## 2. Syarat

- macOS 14+ 
- Xcode **atau** Command Line Tools:
  ```bash
  xcode-select --install
  ```
- Cek Swift udah ada:
  ```bash
  swift --version
  ```

---

## 3. Cara Build

Semua lewat `build.sh` di root project:

```bash
cd ~/projects/NotchKu
```

| Perintah | Hasil |
|---|---|
| `./build.sh` | Build buat Mac ini, jalanin dari `build/NotchKu.app` |
| `./build.sh --install` | Build buat Mac ini, copy ke `/Applications`, lalu jalanin |
| `./build.sh --universal` | Build Apple Silicon + Intel → `build/NotchKu-universal.zip` |
| `./build.sh --universal --install` | Universal + langsung install di Mac ini **(yang biasa dipakai)** |
| `./build.sh --intel` | Khusus Intel → `build/NotchKu-intel.zip` |
| `./build.sh --arm` | Khusus Apple Silicon |
| `./build.sh --dmg` | **Installer DMG** Apple Silicon + Intel → `build/dmg/NotchKu-<versi>-AppleSilicon.dmg` & `…-Intel.dmg` |
| `./build.sh --dmg --install` | DMG + install versi universal di Mac ini |

Output build juga disimpen ke **`build.log`** (berguna buat dikasih ke AI kalau ada error).

Kalau sukses, di akhir muncul:
```
→ Arsitektur: x86_64 arm64
📦 Zip siap dibagiin: …/build/NotchKu-universal.zip
✅ BUILD SUKSES — terinstall di /Applications/NotchKu.app
```

### Apa yang dilakuin build.sh
1. `swift build -c release` (per arsitektur pakai `--triple <arch>-apple-macosx14.0` dan
   `--scratch-path .build-<arch>` — **folder dipisah**, karena SwiftPM versi baru naruh hasil
   semua arsitektur di folder yang sama, jadi bakal saling timpa)
2. `lipo -create` buat gabungin jadi universal binary
3. Rakit bundle `NotchKu.app` manual: `Contents/MacOS/NotchKu` + `Contents/Info.plist` (dari `Support/Info.plist`)
4. `codesign --sign -` (ad-hoc, tanpa akun developer)
5. Bikin zip pakai `ditto`, install ke /Applications kalau `--install`

---

## 4. Install di Mac Lain (termasuk Intel)

**Cara paling gampang (buat orang awam): kasih file DMG.**

1. `./build.sh --dmg` → hasilnya di `build/dmg/`:
   - `NotchKu-1.0-AppleSilicon.dmg` → Mac M1/M2/M3/M4
   - `NotchKu-1.0-Intel.dmg` → Mac Intel
2. Kirim DMG yang sesuai (Google Drive / GitHub Releases / AirDrop)
3. Orangnya buka DMG → seret NotchKu ke folder Applications
4. Di dalam DMG ada **`Cara Install.txt`** (sumbernya `Support/Cara Install.txt`) — panduan
   langkah demi langkah, termasuk cara lewatin blokir keamanan macOS

Versi app diambil dari `CFBundleShortVersionString` di `Support/Info.plist` — naikin angkanya
tiap rilis biar nama DMG-nya ikut berubah.

**Blokir keamanan (karena belum ditandatanganin Apple Developer ID):**
- macOS 15 Sequoia+: buka app → "Done" → System Settings → Privacy & Security → **Open Anyway**
  (klik kanan → Open udah nggak mempan di Sequoia)
- macOS 14 Sonoma: **klik kanan → Open**
- Kalau muncul "is damaged":
  ```bash
  xattr -dr com.apple.quarantine /Applications/NotchKu.app
  ```
- Solusi permanen: Apple Developer Program (USD 99/tahun) → tanda tangan Developer ID + notarisasi.

Alternatif lain: zip dari `./build.sh --universal`, atau copy folder project lalu `./build.sh --install`.

Alternatif: copy folder project ke Mac itu, terus `./build.sh --install` di sana.

**Mac Intel nggak punya notch** → NotchKu muncul sebagai "pulau" hitam di tengah atas layar
(tingginya = tinggi menu bar, lebar 190pt). Waktu idle pulaunya disembunyiin
(bisa dimatiin di Pengaturan → Tampilan). Arahin kursor ke tengah atas layar buat buka.

---

## 5. Izin (Permissions) macOS

Diminta otomatis waktu fitur pertama kali dipakai:

| Izin | Kapan | Kalau ditolak |
|---|---|---|
| Kalender | Saat fitur Jam & Kalender nyala | System Settings → Privacy & Security → Calendars |
| Kamera | Saat buka tab Mirror | System Settings → Privacy & Security → Camera |
| Automation (Spotify / Music) | Saat ada lagu diputar | System Settings → Privacy & Security → Automation |

> ⚠️ Karena tanda tangannya ad-hoc, **tiap build ulang** macOS bisa nanya izin lagi
> (terutama kamera). Itu normal.

Reset izin kalau kacau:
```bash
tccutil reset Camera com.zra.notchku
tccutil reset Calendar com.zra.notchku
tccutil reset AppleEvents com.zra.notchku
```

---

## 6. Struktur Project

```
NotchKu/
├── Package.swift              # SwiftPM, target executable "NotchKu", macOS 14
├── build.sh                   # script build (lihat bagian 3)
├── BUILD.md                   # dokumen ini
├── README.md                  # ringkasan singkat
├── Support/
│   ├── Info.plist             # bundle id com.zra.notchku, LSUIElement, teks izin, versi
│   └── Cara Install.txt       # panduan install buat orang awam (ikut masuk ke DMG)
└── Sources/NotchKu/
    ├── App.swift              # @main, AppDelegate, ikon & menu di menu bar
    ├── NotchWindow.swift      # NotchPanel (NSPanel), NotchShape, NotchController (posisi + hover)
    ├── NotchViewModel.swift   # state utama: buka/tutup, tab, activity, animasi bertahap
    ├── Managers.swift         # NowPlaying, Battery, Calendar, Shelf, Camera
    ├── BrowserMusic.swift     # Lagu dari browser (YouTube Music), dibaca lewat osascript
    ├── Settings.swift         # AppSettings (UserDefaults) + jendela Pengaturan
    ├── Features.swift         # ScreenshotWatcher, AirDrop, FileThumbnail
    ├── Clipboard.swift        # ClipboardManager (pin), HotKey (Carbon), tab Clipboard
    ├── ShelfExtras.swift      # DownloadsWatcher, FileActions (path/ZIP/konversi gambar)
    ├── Reminders.swift        # RemindersManager, Agenda di Home, tab Reminder
    ├── Camera.swift           # CameraManager: olah frame, foto, video, GIF
    ├── MirrorView.swift       # tab Mirror: kaca, toolbar, tombol jepret
    ├── Lyrics.swift           # LyricsManager (LRCLIB + parse LRC), LyricsTicker
    ├── DownloaderCore.swift   # parser URL (Spotify/YT/IG), Spotify Embed, CLI args, file placer
    ├── Downloader.swift       # DownloaderManager: antrean, modal playlist, fallback IG, dedup watcher
    ├── DownloaderView.swift   # tab Download + modal konfirmasi playlist
    └── Views.swift            # semua tampilan SwiftUI di dalam notch
```

---

## 7. Cara Kerjanya (Arsitektur)

### Window
- `NotchPanel` = `NSPanel` borderless + `.nonactivatingPanel`, transparan, level
  `mainMenu + 3` (di atas menu bar), muncul di semua Space & fullscreen.
- Ukuran panel **tetap** (cukup buat ukuran notch paling besar + margin), ditaruh di tengah atas
  layar. Bentuk notch digambar SwiftUI di dalamnya.
- `FirstMouseHostingView` → tombol bisa langsung diklik walau app nggak aktif.
- `sizingOptions = []` dan `safeAreaRegions = []` biar SwiftUI nggak ngubah ukuran window /
  nggak kedorong ke bawah sama safe area notch.

### Deteksi hover (`NotchController.tick`, 60×/detik)
- Ambil `NSEvent.mouseLocation`, cek apakah di dalam kotak notch (ukuran tertutup atau terbuka).
- Di luar kotak → `panel.ignoresMouseEvents = true` (klik tembus ke menu bar/app lain).
- Di dalam kotak → `ignoresMouseEvents = false` + buka notch setelah jeda (`hoverDelay`).
- Keluar kotak → tutup setelah `collapseDelay`, **kecuali** tombol mouse lagi ditekan
  (biar drag file nggak kepotong).

### Ukuran notch
- Layar dengan notch: lebar = `screen.frame.width − auxiliaryTopLeftArea − auxiliaryTopRightArea`,
  tinggi = `safeAreaInsets.top`.
- Tanpa notch: 190 × tinggi menu bar.
- Ukuran melebar dari Pengaturan: Kecil 560×180, Sedang 620×196, Besar 700×220.

### Animasi buka/tutup (`NotchViewModel.setExpanded`)
State yang dipisah: `isExpanded` (bentuk hitam), `showContent` (isi kelihatan),
`contentMounted` (isi masih ada di view tree), `isCollapsing`.

- **Buka:** `contentMounted = true` → bentuk melebar (`openSpring`, sedikit memantul) →
  40 ms kemudian isi muncul (`contentIn`: dari blur 8 + scale 0.94 + opacity 0).
- **Tutup:** isi fade/blur dulu (`contentOut` 0,14 s) → 50 ms kemudian bentuk mengecil
  (`closeSpring`, tanpa pantulan) → 450 ms kemudian isi dicopot.
- Kursor balik pas lagi nutup → dibatalin, buka lagi.
- **Isi expanded ukurannya dikunci** di ukuran penuh lalu di-clip pakai `NotchShape`, jadi
  layout nggak reflow tiap frame (ini kunci biar smooth).
- Jangan pakai `.animation(_, value: isExpanded)` di root view — animasi buka/tutup cuma dari
  `withAnimation` di view model (satu sumber).
- Bayangan cuma nyala waktu `showContent`, hilangnya cepat (biar nggak ninggalin jejak), plus
  `forceRedraw()` di panel ~0,45 s & ~0,85 s setelah nutup buat bersihin sisa piksel.

### Fitur
- **Now Playing:** AppleScript ke `com.spotify.client` / `com.apple.Music` tiap 1 detik di
  background queue. Script cuma dijalanin kalau app-nya lagi running (biar nggak maksa buka app), dan
  dipakai ulang (`ScriptRunner`): tiap script baru diperiksa keamanannya sama macOS, itu yang dulu makan
  ±4% satu inti terus-terusan.
  Spotify: durasi dalam ms, cover dari `artwork url`. Music: cover dari `raw data of artwork 1`.
  Posisi lagu diinterpolasi antar polling.
- **YouTube Music di browser** (`BrowserMusic.swift`): dibaca dari "Sedang Diputar" punya macOS (MediaRemote, API privat).
  Sejak macOS 15.4 itu diblok buat app biasa, tapi masih boleh buat program bawaan Apple, jadi yang membaca satu proses
  `osascript` yang tidur sampai ditanya (tiap 1 detik, ±1 ms). Dites di macOS 26.7; kalau suatu saat diblok juga,
  pembacanya nggak menjawab dan lagu dari browser cuma nggak muncul (dicoba lagi tiap 60 detik).
  - Browser melaporkan semua video. Yang dianggap lagu: ada nama albumnya, atau covernya persegi. **Klip di YT Music nggak
    ikut**: laporannya sama persis dengan video YouTube biasa (16:9, tanpa album). Bedanya cuma alamat tab, dan itu butuh izin
    mengontrol browser.
  - Browser baru melapor "berhenti" ±0,1 detik dan posisi barunya ±0,5 detik setelah disuruh, makanya ada `trustScreenUntil`.
  - Volume nggak ada (disembunyikan), dan klik cover cuma membuka browsernya, bukan tab-nya.
  - Di tes, pakai `NowPlayingManager(preference: .browser, …)`: mode otomatis bertanya ke Spotify, dan AppleScript yang ditolak
    macOS bikin antrean utama alat tesnya berhenti (di app sungguhan nggak).
- **Battery:** IOKit `IOPSCopyPowerSourcesInfo` + `IOPSNotificationCreateRunLoopSource`.
  Event colok charger → `flashCharging()`.
- **Calendar:** EventKit `requestFullAccessToEvents` (macOS 14 API), acara dari sekarang
  sampai akhir hari, tampil maks 2.
- **Shelf:** simpan path file di UserDefaults key `shelfItems`. Drop pakai `.onDrop([.fileURL])`,
  drag keluar pakai `NSItemProvider(contentsOf:)`.
- **Clipboard:** polling `NSPasteboard.changeCount` tiap 0,5 detik. Maks item diatur `clipboardLimit` (5–50, default 10), cuma di memori
  (nggak disimpen ke disk). Isi dari password manager (`org.nspasteboard.ConcealedType` dll.) & copy
  file di Finder dilewatin. Gambar disimpen sebagai data PNG/TIFF asli + thumbnail kecil (ImageIO).
- **Screenshot → Shelf:** `NSMetadataQuery` dengan `kMDItemIsScreenCapture == 1` (Spotlight), cuma
  screenshot yang dibikin setelah fitur nyala. Butuh Spotlight aktif. File baru masuk ~beberapa detik
  setelah thumbnail melayang macOS hilang.
- **AirDrop:** `NSSharingService(named: .sendViaAirDrop)`.
- **Shortcut global:** Carbon `RegisterEventHotKey` (nggak butuh izin Accessibility). Panel boleh jadi key
  window (`becomesKeyOnlyIfNeeded`) biar kolom cari bisa diketik; waktu nutup, fokus dibalikin ke app depan.
  Dibuka lewat shortcut → nggak auto-nutup sampai shortcut lagi / Esc / Enter / klik di luar
  (`NSEvent.addGlobalMonitorForEvents`) / kursor masuk lalu keluar.
- **Pin clipboard:** `~/Library/Application Support/NotchKu/ClipboardPins/` (index.json + file gambar).
- **Download:** `DispatchSource` pantau ~/Downloads, file sementara (.crdownload, .download, .part, …)
  dilewatin, nunggu ukuran stabil 1 detik sebelum dianggap selesai. Foldernya dibuka di antrean belakang:
  selama izin Downloads belum dijawab macOS menahan yang membacanya, dan tiap habis dipasang ulang ditanya lagi.
- **Aksi cepat:** ZIP pakai `/usr/bin/ditto`, konversi gambar pakai ImageIO (JPG ditempel di latar putih).
  Hasil disimpen di sebelah file asli (atau ~/Downloads kalau folder-nya nggak bisa ditulis).
- **Auto-clear Shelf:** waktu masuk tiap file disimpen di UserDefaults `shelfAdded`, dicek tiap 1 menit.
- **Reminder:** EventKit `requestFullAccessToReminders`, ambil reminder belum selesai yang jatuh tempo
  ≤ hari ini (termasuk yang telat). Centang → `isCompleted = true` + `save`. Reminder baru dari tab → list
  default, jatuh tempo hari ini. Setting: `showReminders` (Home), `showRemindersTab` (tab).
- **Buka lagu:** Spotify → ambil `spotify url of current track` lalu buka URI `spotify:track:…`;
  Music → `activate` + `reveal current track`.
- **Lirik (`Lyrics.swift`):** Spotify/Music nggak ngasih akses lirik, jadi dicari di LRCLIB
  (`https://lrclib.net/api/search`, judul dibersihin dari "- Remastered", "(feat. …)", dll.), dipilih hasil
  yang punya `syncedLyrics` & durasinya paling deket (maks selisih 8 dtk). Format LRC di-parse jadi
  (detik, teks), baris aktif dicari pakai posisi lagu + 0,25 dtk. Cache per lagu di memori.
  Tampil di dalam pulau kalau: setting `showLyrics` nyala, lagu main, notch nutup, lirik ketemu.
  Baris aktif dicek tiap 0,15 dtk (`LyricsManager.tick`), lalu dibelah di spasi yang bikin kiri & kanan
  paling seimbang (`split`, setting `lyricsLayout` = split/left). Lebar tiap sisi = lebar teks + cover/
  equalizer, maks 260 pt (kiri aja: 320) → `closedInsets`; pulau & area hover digeser `closedOffsetX`.
  Kalau masih kepanjangan, `MarqueeText` geser teks: sisi kiri di ~45% awal durasi baris, kanan sesudahnya. Lirik komunitas, bukan berlisensi — aman buat dipakai sendiri, abu-abu kalau app disebar luas.
- **Seek & volume:** AppleScript `set player position to N` / `set sound volume to N`.
- **Thumbnail Shelf:** `QLThumbnailGenerator` (QuickLook) + cache.
- **Mirror (`Camera.swift`, `MirrorView.swift`):** `AVCaptureVideoDataOutput` 720p → tiap frame diolah
  CoreImage (zoom crop → cermin → filter) → preview (CALayer, diperkecil 640px) **dan** hasil rekaman,
  jadi yang kelihatan = yang kesimpan. Foto: JPEG dari frame terakhir. Video: `AVAssetWriter` H.264 +
  AAC (mikrofon ditambahin ke sesi cuma kalau rekam bersuara). GIF: 12 fps × 3 detik, maju+mundur, loop.
  Timer = countdown 3/5/10 detik (klik tombol ⏱ buat ganti, klik kanan buat pilih) sebelum jepret/rekam/GIF. Ring light = area tab Mirror jadi putih terang.
  Lagi rekam lalu notch ditutup → kamera tetap jalan, notch tertutup nampilin ● + durasi.
  Setting kamera disimpan di UserDefaults `cam.*`.

- **Vault** (`Vault.swift`, mati dari awal): foto di `~/Library/Application Support/NotchKu/.vault/`, disembunyikan dan
  dikunci Touch ID di app, tapi **tidak dienkripsi**. Foldernya baru dibuat waktu fiturnya dinyalain.
- **Pet kucing** (mati dari awal, Pengaturan → Pet): kucing piksel yang tinggal di tab Pet dan bisa jalan-jalan di layar.
  - Murni aturan, jadi bisa dites tanpa layar: `PetCore` (kebutuhan & keadaan), `PetTraits` (karakter: enam slider, delapan
    template, dan semua angka yang turun dari situ), `PetMotion` (jalan, elus, main), `PetToy` (gerak mainannya), dan
    `PetMind` (emosi). `PetManager` nyambungin semuanya, `PetWindow` = panel kucing & mainan, `PetRoomView` = tab kamar
    dan pengaturannya.
  - Getaran trackpad (`PetHaptics`, setting `petHaptics`): dengkuran = ketukan rapat berirama napas selama tangannya mengelus,
    plus satu ketukan waktu diangkat, dilepas, atau cakarnya kena mainan di tangan user. Dia gerak sendiri = nggak pernah getar.
  - Mainan: bola, tikus, tongkat bulu, kardus. Tempatnya di kamar atau di layar (satu dalam satu waktu), nggak pernah hilang
    sendiri. Tiang garuk cuma di kamar.
  - Jendela kucing & mainan dibuat waktu muncul dan dibuang waktu hilang, nggak pernah disembunyikan (`orderOut`). Begitu ada
    layar fullscreen yang ditutup, macOS mencabut jendela yang sembunyi dari semua desktop, dan dimunculkan lagi pun nggak
    kelihatan. Keluar-masuknya jendela dari desktop kecatat di log: `/usr/bin/log show --info --predicate 'process ==
    "WindowServer" AND category == "packages"'` (cari `joined space` / `parted space`).
  - Data: `~/Library/Application Support/NotchKu/pet.json`. Kalau rusak dipindah ke `pet.rusak-<waktu>.json`. Nggak ada
    `ownTraits` di situ = karakternya khas rasnya.
  - Waktu Mac mati/tidur dihitung maks 8 jam dan nggak pernah bikin mati. Fitur dimatiin = beku.
  - Emosi: aturan nyaring 3 tingkah, model bawaan macOS 26 (FoundationModels) milih satu; tanpa model → acak berbobot.
  - Timer cuma jalan kalau kucing/mainan di luar: 30×/detik waktu gerak, 10× diam, 4× tidur. Terukur di app yang terpasang,
    M5, persen dari satu inti: ±0% di rumah, ±1% duduk, 3–7% diajak main atau digendong, ±9% selama tab kamarnya kebuka.
  - Gambar mainannya dari kode (`PetToyArt`). Kucingnya `Support/Pet/*.png`, dibikin dari mockup di `docs/superpowers/specs/`
    pakai `python3 Support/Pet/make-sprites.py` (butuh Chrome). `build.sh` nyalin PNG-nya ke dalam app.

### Pengaturan (`AppSettings`, semua di UserDefaults)
`showNowPlaying`, `showCalendar`, `showShelf`, `showMirror`, `musicActivity`,
`chargingActivity`, `notchSize`, `defaultTab`, `hoverDelay` (0,1), `collapseDelay` (0,3),
`showShadow`, `showBatteryPercent`, `haptics`, `hideIdleIsland`, `musicSource`, `mirrorFlip`.
Buka saat login pakai `SMAppService.mainApp`.

---

## 8. Troubleshooting

| Masalah | Solusi |
|---|---|
| `swift: command not found` | `xcode-select --install` |
| `lipo: same architectures` | Udah dibenerin (scratch path per arsitektur). Kalau muncul lagi: `rm -rf .build .build-arm64 .build-x86_64` lalu build ulang |
| Build aneh / cache rusak | `rm -rf .build .build-arm64 .build-x86_64 build` |
| App nggak muncul | Cek ikon NotchKu di menu bar; atau `pkill NotchKu && open /Applications/NotchKu.app` |
| Musik nggak kebaca | Izinin Automation (bagian 5), pastiin Spotify/Music lagi jalan. YouTube Music di browser nggak butuh izin, tapi klip video & jendela penyamaran memang nggak ditampilkan |
| Kamera hitam | Izinin Kamera, tutup app lain yang lagi pakai kamera |
| Video nggak ada suara | Izinin Mikrofon (System Settings → Privacy & Security → Microphone), cek ikon 🎤 di Mirror nyala |
| "App is damaged" di Mac lain | `xattr -dr com.apple.quarantine /Applications/NotchKu.app` |
| Lihat log app | `log stream --predicate 'process == "NotchKu"'` |

---

## 9. Riwayat Perubahan

1. **v1** — Notch window + hover, Home (musik + jam + kalender), Shelf, Mirror, animasi charging,
   live activity musik, ikon menu bar.
2. **Pengaturan** — jendela settings lengkap + tombol ⚙️ di notch.
3. **Intel / Universal** — opsi `--universal` / `--intel`, mode "pulau" buat layar tanpa notch.
4. **Fix bayangan** — bayangan nggak ninggalin jejak waktu nutup + paksa redraw.
5. **Fix lipo** — scratch path terpisah per arsitektur.
6. **Animasi bertahap** — isi ditutup dulu sebelum notch mengecil.
7. **Polish animasi** — isi dikunci ukuran penuh (nggak reflow), blur+scale, spring beda buat
   buka/tutup, satu sumber animasi, hover 60 Hz.
8. **Installer DMG** — `./build.sh --dmg` bikin DMG Apple Silicon & Intel + `Cara Install.txt`.
9. **v1.1.0** — Riwayat Clipboard (jumlah bisa diatur, pin, cari, shortcut ⇧⌘V), Screenshot & Download
   otomatis masuk Shelf, AirDrop, aksi cepat file (path/ZIP/JPG/PNG), auto-clear Shelf, thumbnail asli,
   seek bar & volume musik, Reminder (Agenda di Home + tab sendiri), layout Home ngikutin ukuran notch.
10. **v1.3.0** — Pet kucing pixel (8 ras, karakter, mainan, kamar di notch), tab Download (YouTube, Instagram, Spotify),
    lagu dari YouTube Music di browser, detail reminder (waktu, prioritas, ulangi), dan Vault foto (Touch ID).
    Pet dan Vault mati dari awal. Nomornya loncat dari 1.1.0 biar sama dengan versi Windows.

---

## 10. Ide Lanjutan (belum dikerjain)

- Indikator volume & brightness muncul di notch (ganti HUD bawaan macOS)
- Notifikasi AirPods nyambung + baterai AirPods
- Timer / stopwatch / Pomodoro di notch
- Clipboard history
- Cuaca
- Gesture swipe di trackpad buat ganti tab
- Pilih layar mana yang dipakai (kalau pakai monitor eksternal)
- Tanda tangan + notarisasi pakai Apple Developer ID biar nggak perlu klik kanan → Open

### Prompt buat lanjut bareng AI
> Aku punya project Swift `~/projects/NotchKu` (app Dynamic Notch macOS). Baca `BUILD.md` dulu
> buat konteks arsitekturnya. Aku mau nambahin: **[fitur]**. Build pakai `./build.sh --universal --install`,
> log error ada di `build.log`.
