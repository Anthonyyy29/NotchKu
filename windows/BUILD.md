# NotchKu untuk Windows — Panduan Build & Catatan Pengembangan

Versi Windows dari NotchKu (versi Mac ada di folder `../mac`).
Dibikin pakai **Rust + Tauri 2** (logika di Rust, tampilan HTML/CSS/JS).

---

## 1. Ringkasan

Windows nggak punya notch, jadi NotchKu tampil sebagai **"pulau" hitam di tengah atas layar**
(ala Dynamic Island). Hover kursor ke situ (atau klik, bisa dipilih di Pengaturan) → pulau melebar.

| Fitur | Keterangan |
|---|---|
| 🏠 Home | Now Playing (Spotify, YouTube di browser, VLC, dll.) + kontrol, jam & tanggal, agenda hari ini (acara kalender iCal + reminder) |
| 🗂️ Shelf | Drag file ke pulau buat disimpen sementara (paling baru di depan). Dobel-klik = buka. **Tarik file keluar** ke app lain. **Klik kanan** = Buka, Tampilkan di Explorer, Share, Copy path, ZIP, ubah ke JPG/PNG, hapus. Tombol share = kirim semua file lewat jendela Share Windows (Nearby Share, dll.). Screenshot (Win+PrtScn / Snipping Tool) & file download otomatis masuk. Bisa hapus otomatis setelah 1–24 jam |
| 📋 Clipboard | Riwayat teks & gambar yang di-copy (5–50 item). Klik = copy lagi, pin = disimpen terus (tetap ada setelah restart). Isi dari password manager nggak direkam |
| ✅ Reminder | Tab sendiri: ketik reminder hari ini ("14:30 Meeting" = pakai jam). Klik bulatan = selesai. Waktu jamnya tiba, pulau nunjukin 🔔 + judulnya |
| 🪞 Mirror | Ngaca pakai webcam + **foto, video (bisa pakai suara), GIF boomerang 3 detik**, timer 3/5/10 detik, ring light, filter (Hitam Putih/Hangat/Dingin/Vintage), zoom 1–3x. Hasil ke `Pictures\NotchKu` + otomatis masuk Shelf |
| 🎚️ Musik | Klik/geser progress bar buat lompat, slider volume (volume app musiknya; kalau app-nya lagi nggak bunyi → volume sistem), klik cover/judul = munculin app musiknya |
| 🔋 Charging | Colok charger → ⚡ + persen baterai ~3,5 detik |
| 🎵 Live activity | Musik main → cover + equalizer di pulau waktu nutup |
| 🎤 Lirik | Baris lirik yang lagi dinyanyiin di pulau waktu nutup (LRCLIB). Tombol nyala/mati di kartu musik |
| ⚙️ Pengaturan | Klik kanan/kiri ikon NotchKu di system tray → Pengaturan…, atau tombol ⚙️ di pulau |

Bedanya sama versi Mac:
- **Kalender** dari link iCal (.ics) yang diisi di Pengaturan (Google Calendar, Outlook, iCloud), bukan kalender sistem:
  kalender bawaan Windows udah nggak dipakai (app Mail & Calendar dipensiunin). Dicek ulang tiap 15 menit.
- **Reminder** disimpen di NotchKu sendiri (Windows nggak punya app Reminder yang bisa dibaca app lain), jadi nggak sinkron ke HP
- **AirDrop** → jendela **Share** Windows (Nearby Share ke PC Windows lain, Phone Link, email, WhatsApp, dll.)
- **Shortcut buka Clipboard** belum ada (Windows udah punya Win+V)
- **Musik** malah lebih lengkap: kebaca dari aplikasi apa pun yang muncul di kontrol media Windows

Target: Windows 10 (1809+) / Windows 11, 64-bit.

---

## 2. Cara Build

### A. Lewat GitHub Actions (nggak perlu PC Windows)
Workflow-nya ada di root repo: `.github/workflows/build.yml` (nge-build Mac + Windows sekaligus).
1. Push ke branch `main` → ±15 menit kemudian installer muncul di halaman **Releases** (nama = versi di `tauri.conf.json`)
2. Juga bisa diambil dari tab **Actions** → run **Build NotchKu** → artifact **NotchKu-Windows**
3. Isinya: `NotchKu_<versi>_x64-setup.exe` (installer) dan `NotchKu_<versi>_x64_en-US.msi`

### B. Langsung di PC Windows
Sekali aja, install:
1. **Rust** → https://rustup.rs (jalanin `rustup-init.exe`, pilih default).
   Kalau diminta, ikutin juga install **Visual Studio C++ Build Tools** (centang "Desktop development with C++")
2. **Node.js LTS** → https://nodejs.org (buat jalanin Tauri CLI lewat `npx`)
3. WebView2 udah bawaan Windows 10/11

Lalu di PowerShell, dari folder project:
```powershell
.\build.ps1          # build installer → src-tauri\target\release\bundle\
.\build.ps1 -Dev     # mode development (langsung jalan, buat ngetes)
```
Kalau error "running scripts is disabled":
```powershell
Set-ExecutionPolicy -Scope CurrentUser RemoteSigned
```

### C. Dari Mac (eksperimental)
Bisa cross-compile pakai `cargo-xwin`, tapi buat Tauri statusnya masih eksperimental dan hasilnya
tetep harus dites di Windows. Lebih aman pakai cara A.

---

## 3. Install (buat orang awam)

1. Jalanin `NotchKu_…_x64-setup.exe`
2. Kalau muncul **"Windows protected your PC"** (SmartScreen) → klik **More info** → **Run anyway**.
   Ini muncul karena app belum ditandatanganin sertifikat code-signing (berbayar).
3. Ikutin installer → NotchKu jalan, ikonnya muncul di system tray (pojok kanan bawah, mungkin di balik tanda `^`)
4. Arahin kursor ke **tengah paling atas layar** → pulau kebuka

Uninstall: Settings → Apps → NotchKu → Uninstall.

---

## 4. Struktur Project

```
windows/   (di repo NotchKu)
├── build.ps1                             # script build di PC Windows
├── BUILD.md                              # dokumen ini
├── src/                                  # tampilan (tanpa bundler, langsung dipakai)
│   ├── index.html   notch.css   notch.js         # pulau
│   ├── lyrics.js                                 # cari & parse lirik (LRCLIB)
│   ├── mirror.js                                 # Mirror: kamera, foto, video, GIF
│   ├── agenda.js                                 # baca iCal + logika reminder (fungsi murni)
│   ├── features.js                               # UI clipboard, agenda/reminder, aksi cepat Shelf, tab hover
│   └── settings.html   settings.js               # jendela pengaturan
├── tests/lyrics.test.js  agenda.test.js  # tes JS: node tests/agenda.test.js
└── src-tauri/
    ├── Cargo.toml        # dependensi Rust
    ├── tauri.conf.json   # config window, bundle installer (NSIS + MSI)
    ├── capabilities/default.json   # izin API Tauri buat window "notch" & "settings"
    ├── icons/            # ikon app (dibikin dari script Python, bisa diganti)
    └── src/
        ├── main.rs       # setup app, tray, command, event drag & drop
        ├── hover.rs      # deteksi kursor 60x/detik, buka/tutup, klik tembus, posisi window
        ├── media.rs      # Now Playing lewat Windows Media Session (GSMTC)
        ├── battery.rs    # status baterai (GetSystemPowerStatus)
        ├── shelf.rs      # daftar file shelf (shelf.json) + ZIP, ubah gambar, drag keluar, Share
        ├── clipboard.rs  # riwayat clipboard (Win32 clipboard API, cek tiap 0,5 detik)
        ├── watch.rs      # screenshot & download baru → Shelf, hapus otomatis Shelf
        ├── calendar.rs   # ambil file iCal dari link di pengaturan (WinRT HttpClient)
        ├── capture.rs    # simpan foto/video/GIF Mirror ke Pictures\NotchKu (+ encode GIF, crate `gif`)
        └── settings.rs   # pengaturan (disimpen di settings.json)
```

Data user disimpen di `%APPDATA%\com.zra.notchku\` (`settings.json`, `shelf.json`, `clipboard\pinned.json` + gambar `.dib`).
Reminder & pilihan Mirror disimpen di localStorage WebView.

---

## 5. Cara Kerjanya

### Window
- Satu window transparan 800×290 (CSS px), tanpa border, selalu di atas, nggak muncul di taskbar,
  ditaruh di tengah atas monitor utama (dicek ulang tiap ±2 detik kalau resolusi berubah).
- Pulau digambar pakai CSS di tengah window. Sisanya transparan.

### Hover & klik tembus (`hover.rs`)
- Tiap 16 ms: ambil posisi kursor (`app.cursor_position()`), cek apakah di dalam kotak pulau.
- Di luar → `set_ignore_cursor_events(true)` (klik tembus ke aplikasi di belakang).
- Di dalam → klik ditangkap + buka setelah `hoverDelay`.
- Keluar → tutup setelah `collapseDelay`, kecuali tombol mouse lagi ditekan (biar drag file aman).
- Pulau disembunyiin waktu idle → area hover cuma garis tipis 4 px di paling atas layar
  (biar nggak ganggu title bar jendela yang di-maximize).
- Rust ngirim event `notch-state` → frontend nambahin class `.expanded`.
- Frontend ngirim ukuran pulau tertutup lewat `set_closed_size` (berubah waktu ada live activity).

### Animasi (CSS, `notch.css`)
- **Buka:** pulau melebar langsung (`--open-ease`, ada pantulan) → isi muncul 40–50 ms kemudian
  dari blur 8px + scale 0.94.
- **Tutup:** isi hilang cepat (0,14 s) → pulau mulai mengecil 50 ms kemudian (`--close-ease`).
- Isi ukurannya **dikunci** (`--ew`/`--eh`) dan cuma di-clip sama pulau → nggak reflow.
- Sudut atas (flare) & bawah pakai custom property `@property --f/--r` biar bisa dianimasiin.

### Fitur
- **Media:** `GlobalSystemMediaTransportControlsSessionManager` (crate `windows` 0.58), polling 1 detik
  di thread sendiri (COM MTA). Cover dikirim sebagai data URL base64 cuma waktu lagu ganti.
  Posisi lagu dikoreksi pakai `LastUpdatedTime`. Kontrol (`toggle`/`next`/`prev`) dikirim lewat channel.
- **Baterai:** `GetSystemPowerStatus` tiap 1,5 detik. Colok charger → event `charging-flash`.
- **Shelf:** event drag & drop Tauri (`DragDropEvent`). Buka file: `explorer <path>`.
  Tampilkan: `explorer /select, <path>`. Semua command shelf cuma nerima path yang emang ada di shelf.
  - Drag keluar: crate `drag` (OLE `DoDragDrop`) di thread UI, dimulai dari JS waktu file ditahan & digeser > 6 px.
  - ZIP: `tar -a -c -f` bawaan Windows 10+. Ubah gambar: System.Drawing lewat PowerShell (path lewat env var);
    WebP/HEIC belum bisa. Hasil di sebelah file asli, kalau foldernya nggak bisa ditulis → Downloads.
  - Share: `IDataTransferManagerInterop::ShowShareUIForWindow`, file dibuka sebagai `StorageFile` di thread lain (pakai deferral).
  - `watch.rs`: cek `Pictures\Screenshots` & `Downloads` tiap 2 detik; file baru dianggap selesai kalau ukurannya
    sama 2x berturut-turut & bisa dibuka (`.crdownload`/`.part`/dll. dilewat). Hapus otomatis dicek tiap 1 menit.
- **Clipboard:** `GetClipboardSequenceNumber` tiap 0,5 detik → baca `CF_UNICODETEXT` / `CF_DIB`. Dilewat kalau ada format
  `ExcludeClipboardContentFromMonitorProcessing`, `Clipboard Viewer Ignore`, atau `CanIncludeInClipboardHistory` = 0 (password manager).
  Thumbnail gambar = BMP 24-bit kecil (maks 240×120) dibikin di Rust. Copy lagi pakai jendela notch sebagai owner clipboard.
- **Kalender & reminder (`agenda.js`):** parser iCal sendiri: baris terlipat, TZID (Intl, + nama zona ala Windows), seharian,
  RRULE DAILY/WEEKLY(BYDAY)/MONTHLY(BYMONTHDAY, BYDAY "3MO")/YEARLY + INTERVAL/COUNT/UNTIL, EXDATE, RECURRENCE-ID, STATUS:CANCELLED.
  Reminder: `{ title, day, time }`, yang tampil = belum selesai & hari ini/telat. Dicek tiap 15 detik buat tanda 🔔.
- **Buka pakai klik** (`openMode = click`): `hover.rs` buka pulau cuma waktu tombol kiri baru ditekan di atas pulau.
- **Pindah tab pakai hover:** `mouseover` di tombol tab + jeda `tabHoverDelay`.
- **Mirror (`mirror.js`):** `getUserMedia` 1280×720 di WebView2, kamera dimatiin 300 ms setelah keluar tab/pulau nutup
  (kecuali lagi rekam / hitung mundur / bikin GIF). Kaca = CSS (zoom `scale`, cermin, filter; Hangat/Dingin = SVG `feColorMatrix`).
  Hasil digambar ulang ke canvas dengan filter yang sama → foto JPEG, video WebM (`MediaRecorder` dari `canvas.captureStream`,
  30 fps, mic opsional), GIF 36 frame 320 px (12 fps × 3 dtk) dikirim mentah ke Rust → di-encode boomerang (maju lalu mundur).
  Data dikirim pakai raw IPC: `invoke('save_capture', Uint8Array, { headers })`. Pilihan mode/filter/zoom/timer disimpen di localStorage.
  Waktu rekam & pulau nutup → live activity titik merah + durasi (biar WebView tetep nge-render).
- **Seek / volume / buka app:** lewat channel media: `seek:<detik>` (`TryChangePlaybackPositionAsync`),
  `vol:<0–1>` (Core Audio: sesi audio milik exe app musiknya → `ISimpleAudioVolume`; nggak ketemu → `IAudioEndpointVolume` volume sistem), `open` (cari jendela exe dari
  AppUserModelId, utamain yang judulnya ada judul lagu, terus `SetForegroundWindow`; nggak ketemu → `shell:AppsFolder\<id>`).
- **Autostart:** plugin `tauri-plugin-autostart`.
- **Lirik (`lyrics.js`):** `fetch` langsung dari WebView ke `https://lrclib.net/api/search` (CORS terbuka, nggak perlu kode Rust).
  Cari pakai judul (dibersihin dari " - Remastered", "(feat. …)") + artis pertama, kalau kosong cari bebas.
  Pilih yang ber-timing & durasinya paling deket (maks beda 8 detik). Hasil di-cache per lagu; gagal konek nggak di-cache.
  Baris aktif dicek tiap 150 ms (cuma waktu lirik tampil). Lebar pulau ngikutin panjang teks (maks 380 px, lebih dari itu teks jalan).

### Pemakaian RAM
- Bagian Rust-nya kecil (±10–20 MB). Yang besar itu **WebView2** (mesin Edge) yang jalan sebagai
  beberapa proses (browser, GPU, renderer, utility) — di Task Manager dihitung di bawah NotchKu.
- Penghematan yang dipasang:
  1. `additionalBrowserArgs` (di `tauri.conf.json` **dan** `BROWSER_ARGS` di `main.rs` — harus sama persis):
     matiin extension, sync, background networking, component update, dan `--renderer-process-limit=1`
  2. `memory.rs`: 2 detik setelah pulau nutup → `MemoryUsageTargetLevel = Low` (WebView2 buang cache);
     balik `Normal` begitu kursor nyentuh pulau
- Kalau mau jauh lebih ringan (±20–40 MB) harus ganti UI ke native (Win32/Direct2D/WinUI) → tulis ulang tampilan.

### Pemakaian GPU (penting buat laptop tanpa GPU dedicated)
- Pulau disembunyiin & idle 0,5 detik → `ICoreWebView2Controller::SetIsVisible(false)` (`memory.rs` → `set_render`):
  WebView2 berhenti nge-render total. Nyala lagi begitu kursor nyentuh atas layar / ada musik / charging.
- Equalizer dianimasiin pakai `transform: scaleY` (compositor aja, nggak gambar ulang tiap frame).
- Jam cuma di-update waktu pulau kebuka.
- Akselerasi GPU WebView2 **sengaja nggak dimatiin** (`--disable-gpu` malah bikin semua animasi jalan di CPU).

### Event & command (Rust ↔ JS)
| Event (Rust → JS) | Isi |
|---|---|
| `notch-state` | `{ expanded }` |
| `media` | `{ hasSession, title, artist, app, playing, position, duration, art, volume, appVolume }` |
| `battery` | `{ hasBattery, percent, charging, plugged }` |
| `charging-flash` | — |
| `shelf` | daftar file |
| `clipboard` | `[{ id, kind: "text"/"image", text, thumb, pinned }]` |
| `drop-hover` | `true/false` |
| `settings` | objek pengaturan |

Command (JS → Rust): `get_settings`, `save_settings`, `set_closed_size`, `open_settings`,
`get_autostart`, `set_autostart`, `quit_app`, `media_control`, `get_battery`,
`shelf_list`, `shelf_remove`, `shelf_clear`, `shelf_open`, `shelf_reveal`, `shelf_copy_path`, `shelf_zip`,
`shelf_convert`, `shelf_drag`, `shelf_share`, `clipboard_list`, `clipboard_copy`, `clipboard_pin`, `clipboard_remove`,
`clipboard_clear`, `calendar_fetch`, `save_capture`, `save_gif` (raw body).
`media_control` action: `toggle` · `next` · `prev` · `open` · `seek:<detik>` · `vol:<0–1>`.

---

## 6. Ngecek Kode dari Linux/Mac (tanpa Windows)

Kode khusus Windows bisa di-*compile-check* (bukan dijalanin) dari OS lain:
```bash
cd src-tauri
rustup target add x86_64-pc-windows-msvc
cargo check --target x86_64-pc-windows-msvc
```

---

## 7. Troubleshooting

| Masalah | Solusi |
|---|---|
| Pulau nggak keliatan | Normal kalau "Sembunyiin pulau waktu idle" nyala → arahin kursor ke tengah paling atas layar |
| Musik nggak kebaca | Pastiin aplikasinya muncul di kontrol media Windows (tekan tombol volume, ada panel media) |
| Kamera error | Settings Windows → Privacy & security → Camera → izinin desktop apps |
| "Windows protected your PC" | More info → Run anyway |
| Build gagal di GitHub | Buka log run di tab Actions, kasih ke AI bareng file yang error |

---

## 8. Riwayat

1. **v1.0** — Pulau + hover + klik tembus, Home (media + jam), Shelf, Mirror, charging, live activity,
   tray icon, jendela Pengaturan, autostart, installer NSIS + MSI, GitHub Actions.
2. **v1.0.1** — Hemat RAM: argumen WebView2 + mode memori Low waktu pulau nutup.
3. **v1.1.0** — Mirror lengkap (foto/video/GIF, timer, ring light, filter, zoom), seek, volume, klik cover buka app. Lirik berjalan (LRCLIB). Hemat GPU: stop render waktu pulau nggak keliatan, equalizer pakai transform, jam cuma update waktu kebuka.
4. **v1.2.0** — Riwayat clipboard (teks & gambar, pin), screenshot & download otomatis masuk Shelf, drag file keluar, aksi cepat (klik kanan: ZIP, ubah gambar, copy path, Share), hapus otomatis Shelf, Share Windows (pengganti AirDrop), kalender iCal + reminder di Home & tab Reminder, volume per-app, buka pulau & pindah tab pakai hover atau klik.
5. **v1.3.0** — Isinya sama dengan v1.2.0, nomornya cuma ikut rilis versi Mac.

## 9. Ide Lanjutan

- Shortcut global buat buka tab Clipboard
- Sinkron reminder ke Microsoft To Do (butuh login Microsoft / Graph API)
- Ikon file asli dari Windows (SHGetFileInfo) / thumbnail gambar
- Indikator volume & brightness
- Pilih monitor
- Code signing biar nggak muncul SmartScreen

### Prompt buat lanjut bareng AI
> Aku punya project Tauri 2 + Rust `NotchKu-Windows` (Dynamic Island buat Windows). Baca `BUILD.md`
> dulu buat konteksnya. Aku mau nambahin: **[fitur]**. Build lewat GitHub Actions / `.\build.ps1`.
