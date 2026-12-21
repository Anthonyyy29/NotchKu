# Media Downloader di Notch (Spotify, YouTube, Instagram) — macOS

## Kenapa
Pengguna sering kesulitan mengunduh lagu dari Spotify, video/audio dari YouTube, dan postingan dari Instagram. Tujuannya membuat alur unduh yang super ringkas langsung dari NotchKu: cukup salin lalu tempel link ke notch, bisa langsung tutup notch untuk lanjut kerja sambil progres tetap kelihatan di pulau tertutup, dan hasil akhirnya langsung tersedia di folder Downloads serta Shelf.

## Goals
- **Tab baru "Download"** di notch macOS (ikon panah bawah `arrow.down.circle.fill`), bisa dinyalakan/dimatikan di Pengaturan (`showDownloader`, default `true`), dan masuk opsi `DefaultTab`.
- **Dukungan 3 platform** dari satu kolom input URL:
  - **YouTube** (`youtube.com`, `youtu.be`, `music.youtube.com`): pilih cepat **Video (MP4 kualitas terbaik)** atau **Audio (MP3)**. Mendukung video/lagu satuan maupun **playlist** (`/playlist?list=...` dan `watch?v=...&list=...`, kecuali auto-generated Radio/Mix `list=RD...` yang langsung diunduh sebagai 1 video).
  - **Spotify** (`open.spotify.com/track/...`, `/album/...`, `/playlist/...`): **tanpa API key**. Ambil metadata (judul, artis, album, durasi, cover HD, serta daftar lagu untuk album/playlist) dari halaman Embed Spotify (`open.spotify.com/embed/...`) dengan fallback ke oEmbed (`open.spotify.com/oembed?url=...`) untuk lagu satuan; lalu cari & unduh audio terbaiknya dari YouTube Music lewat `yt-dlp`, dan tanam tag ID3 + cover album ke file MP3 memakai `ffmpeg`. Catatan: Embed Spotify hanya mendukung playlist publik dengan batas **maksimal 100 lagu pertama** (tampilkan info singkat jika mentok 100).
  - **Instagram** (`instagram.com/reel/...`, `/p/...`, `/tv/...`): Reels dan video publik memakai `yt-dlp`; postingan foto dan carousel memakai `gallery-dl` (otomatis beralih ke `gallery-dl` jika bukan video atau saat `yt-dlp` mendeteksi tidak ada video). Opsi opsional file **`cookies.txt`** di Pengaturan (default kosong/mati) untuk postingan yang butuh login.
- **Konfirmasi modal untuk playlist/album:**
  - Setiap kali link terdeteksi sebagai **playlist atau album** (YouTube maupun Spotify), ambil info ringkasnya dulu (judul & jumlah item) lalu tampilkan **modal konfirmasi di dalam notch** sebelum masuk antrean:
    - Untuk YouTube `/playlist?list=...` atau Spotify album/playlist: tombol **Lanjutkan (N item)** dan **Batal** (plus catatan batas 100 lagu bila playlist Spotify terpotong).
    - Untuk YouTube `watch?v=...&list=...` (non-Mix): tombol **1 video saja**, **Semua playlist (N)**, dan **Batal**.
  - Selama modal konfirmasi terbuka, notch tidak otomatis menutup (pola sama seperti `vault.isAuthenticating`).
- **Alur salin-tempel yang cepat:**
  - Kolom teks untuk paste (`⌘V`) + tombol **Paste** 1 klik + tombol **Download**.
  - Saat tab Download dibuka, jika isi clipboard saat ini adalah URL Spotify/YouTube/Instagram yang valid, tampilkan tombol/chip cepat 1 klik untuk langsung mengunduh link tersebut (pasif — tidak memunculkan pop-up saat notch tertutup).
- **Antrean & kontrol:**
  - Mendukung antrean beberapa link (dan ekspansi otomatis album/playlist Spotify maupun playlist YouTube menjadi item antrean per lagu/video setelah dikonfirmasi, diunduh berurutan satu per satu agar hemat CPU/bandwidth; mode Video/Audio YouTube saat konfirmasi diteruskan ke semua item playlist).
  - Setiap item menampilkan judul (atau URL saat baru masuk), platform, status/progres persen real-time, tombol batal (`✕`, menghentikan proses CLI aktif), tombol ulangi jika gagal, serta aksi cepat setelah selesai (buka file / tampilkan di Finder).
- **Live Activity saat notch tertutup:**
  - Jika ada unduhan yang sedang berjalan dan notch tertutup, pulau menampilkan aktivitas `.downloading` (ikon panah bawah + persen progres, atau status ringkas/indikator proses saat tahap persiapan).
  - Urutan prioritas `NotchViewModel.activity`: `.recording` > `.charging` > `.downloading` > `.file` > `.music` > `.none`.
- **Integrasi folder Downloads & Shelf:**
  - Unduh & olah file terlebih dahulu di folder staging sementara (`NSTemporaryDirectory()`), lalu pindahkan hasil akhir ke `~/Downloads` dengan penamaan anti-tabrakan (tambah akhiran `(2)`, dst. bila file sudah ada). Untuk carousel Instagram (banyak file) atau album/playlist Spotify, tiap file hasil akhir dipindahkan rapi (atau dalam subfolder yang jelas sesuai nama album/postingan — keputusan detail di builder).
  - Hasil akhir otomatis ditambahkan ke **Shelf** (jika `showShelf` aktif) + memicu kilasan notifikasi selesai (`flashFile(.download)`).
  - Berkoordinasi dengan `DownloadsWatcher` (abaikan sementara nama file yang baru dipindahkan oleh downloader) agar tidak memicu notifikasi atau penambahan ke Shelf dua kali.
- **Deteksi tool CLI yang ramah:**
  - Cari binary `yt-dlp`, `gallery-dl`, dan `ffmpeg` di path standar macOS (`/opt/homebrew/bin`, `/usr/local/bin`, `/usr/bin`, dan `PATH`), karena aplikasi GUI macOS tidak mewarisi `PATH` shell Homebrew.
  - Jika `yt-dlp` (atau `gallery-dl` saat butuh foto IG) belum terpasang, tampilkan info singkat yang ramah di tab Download beserta tombol untuk menyalin perintah instalasi (`brew install yt-dlp gallery-dl`).

## Non-goals
- Versi Windows (`windows/` belum disentuh pada iterasi ini).
- Integrasi Spotify Developer API, OAuth login, atau dekripsi DRM Spotify.
- Pilihan resolusi video YouTube terperinci (360p/720p/1080p/4K) — cukup sakelar Video (MP4) vs Audio (MP3).
- Unduhan paralel banyak item bersamaan (cukup 1 unduhan aktif + antrean berurutan).
- Membundel binary `yt-dlp`/`gallery-dl`/`ffmpeg` di dalam `NotchKu.app` (karena target awal untuk dipakai sendiri di Mac lokal via Homebrew).
- Pop-up otomatis saat menyalin link di aplikasi lain.

## Anti-goals (dianggap gagal walaupun secara teknis berjalan)
- Proses anak (`yt-dlp`, `gallery-dl`, `ffmpeg`) tertinggal sebagai proses zombie saat unduhan dibatalkan atau saat NotchKu ditutup (`applicationWillTerminate`).
- File hasil unduhan masuk Shelf dua kali atau memicu dua kali notifikasi `DownloadsWatcher`.
- Bar tab di sisi kiri notch bertabrakan dengan hardware notch atau terpotong pada ukuran Kecil (`560×180`) saat semua tab aktif.
- Notch menutup paksa ketika pengguna sedang mengetik/paste di kolom URL.
- CLI gagal ditemukan saat app dijalankan dari `/Applications/NotchKu.app` (di luar Terminal).

## Constraints
- Target **macOS 14+**, **Swift 5.9 + SwiftUI + AppKit**, dibangun via **SwiftPM** tanpa menambahkan dependency package eksternal.
- Ruang UI terbatas: ukuran notch melebar adalah Kecil `560×180`, Sedang `620×196`, Besar `700×220` (tinggi area isi ~125–165pt).
- `ffmpeg` sudah terpasang di `/opt/homebrew/bin/ffmpeg`; `yt-dlp` dan `gallery-dl` dipasang lewat Homebrew.
- **Aturan branch repo:** branch lokal `private/vault` tidak boleh di-push ke remote (ada hook `pre-push` untuk `Vault.swift`). Pengembangan fitur ini dibuat di branch fitur bersih dari `main` (mis. `feature/media-downloader`), lalu dapat di-merge ke `private/vault` untuk build pribadi di Mac ini (mengikuti pola `feature/reminder-detail`).
- Halaman Embed Spotify (`__NEXT_DATA__`) bukan API resmi dan strukturnya bisa berubah sewaktu-waktu — parser harus defensif, punya fallback oEmbed untuk lagu satuan, terbatas pada playlist publik maksimal 100 lagu pertama, dan menampilkan pesan error yang jelas jika gagal dibaca.
- Build macOS memakai tanda tangan *ad-hoc* (`codesign --sign -`), sehingga membaca cookie langsung dari Safari/Chrome (`--cookies-from-browser`) rawan gagal karena izin Full Disk Access/Keychain pada macOS 14+. Karena itu dukungan login Instagram memakai file `cookies.txt` opsional (`--cookies <path>`), bukan baca browser langsung.

## Approaches
1. **Tab "Download" khusus + Live Activity progres *(dipilih pengguna)***
   - Menambah 1 tab khusus untuk paste link, pilih Video/Audio (YouTube), memantau antrean & progres, serta menampilkan progres di pulau saat notch tertutup.
   - *Trade-off:* Menambah 1 ikon di bar tab kiri notch (diatasi dengan penyesuaian lebar/spasi tombol tab adaptif saat tab > 5).
2. **Menempel di dalam tab Shelf (tanpa tab baru)**
   - Bar input paste diletakkan di atas daftar Shelf dan item loading menjadi kartu di Shelf.
   - *Trade-off:* Ruang vertikal Shelf (~140pt) terlalu sempit untuk kontrol Video/Audio, antrean playlist, dan pesan error. Ditolak.
3. **Pop-up otomatis tiap copy link (via `ClipboardManager`)**
   - Pulau otomatis muncul menawarkan tombol Download setiap kali pengguna menyalin link Spotify/YT/IG.
   - *Trade-off:* Mengganggu ketika pengguna hanya ingin menyalin link untuk dikirim ke chat, dan tidak punya ruang nyaman untuk antrean. Ditolak.

## Bagian yang Sudah Diputuskan
- **Platform:** macOS dulu, untuk pemakaian pribadi.
- **Bentuk UI:** Tab baru `Download` + *live activity* progres saat notch tertutup + deteksi pasif link di clipboard saat tab dibuka.
- **Sumber & format:**
  - Spotify: tanpa API key (Embed + fallback oEmbed → audio YouTube Music via `yt-dlp` → MP3 bertag & cover via `ffmpeg`), mendukung lagu satuan, album, dan playlist publik (maks 100 lagu pertama dari Embed).
  - YouTube: sakelar cepat Video (MP4) / Audio (MP3), mendukung video satuan maupun playlist (dengan konfirmasi modal; link Mix `RD...` otomatis 1 video saja).
  - Instagram: Reels, video (`yt-dlp`), dan foto/carousel (`gallery-dl`); opsi opsional file `cookies.txt` di Pengaturan (default mati) *(keputusan builder untuk menghindari blokir TCC/Keychain pada build ad-hoc macOS 14+)*.
- **Konfirmasi playlist:** modal overlay di dalam notch (menjaga notch tetap terbuka) sebelum mengantrekan item playlist/album YouTube maupun Spotify.
- **Tujuan file:** `~/Downloads` (atomic move dari staging) + otomatis masuk Shelf + dedup `DownloadsWatcher`.
- **Tab bar adaptif:** saat `visibleTabs.count > 5`, lebar dan jarak tombol tab diperkecil proporsional agar tetap muat di notch ukuran Kecil.

## Diserahkan ke Builder
- Pembagian file Swift baru di `mac/Sources/NotchKu/` (mis. `Downloader.swift` dan `DownloaderView.swift`) serta struktur unit test di `mac/Tests/NotchKuTests/`.
- Detail flag CLI `yt-dlp` (format progres `--newline --progress-template`, pemilih kualitas MP4/MP3, format pencarian YouTube Music dengan filter durasi) dan `gallery-dl`.
- Penanganan folder hasil untuk batch (album/playlist Spotify & carousel Instagram): apakah langsung di `~/Downloads` atau subfolder rapi di dalam `~/Downloads`, dan item apa yang dimasukkan ke Shelf (mis. semua file vs folder untuk batch besar agar Shelf tidak penuh puluhan file).
- Mekanisme menjaga notch tetap terbuka saat `TextField` URL sedang fokus dan pembatalan bersih proses CLI saat app keluar.
- Pengaturan batas riwayat item selesai/gagal di memori serta tombol bersihkannya.
