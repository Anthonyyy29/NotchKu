# Media Downloader Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Menambahkan tab "Download" di NotchKu macOS untuk mengunduh lagu/album/playlist Spotify (tanpa API key), video/audio/playlist YouTube, dan Reels/video/foto/carousel Instagram lewat salin-tempel URL, lengkap dengan modal konfirmasi playlist, *live activity* progres saat notch tertutup, dan integrasi `~/Downloads` + Shelf.

**Architecture:** Pisahkan logika murni (`DownloaderCore.swift`: parser URL, parser Embed/oEmbed Spotify, pencari binary CLI, pembuat argumen CLI & parser progres, pemindah file atomik) dari orkestrasi proses & antrean (`Downloader.swift`: `DownloaderManager` dengan `ProcessRunner` yang bisa di-stub untuk unit test) dan tampilan SwiftUI (`DownloaderView.swift`). Sambungkan ke `NotchViewModel`, `Views`, `NotchWindow`, `Settings`, `ShelfExtras`, dan `App`.

**Tech Stack:** Swift 5.9, SwiftUI, AppKit, Foundation (`Process`, `URLSession`), Swift Testing (`swift test`), Homebrew CLI (`yt-dlp`, `gallery-dl`, `ffmpeg`).

**Spec:** `docs/superpowers/specs/2026-12-21-media-downloader-design.md`

## Global Constraints

- Target macOS 14+, Swift 5.9, SwiftPM tanpa menambah dependency package eksternal.
- Kerja di branch fitur bersih dari `main` (`feature/media-downloader`), **jangan** campur dengan `Vault.swift` / `private/vault` (setelah selesai bisa di-merge ke `private/vault` untuk build pribadi lokal).
- Cari binary CLI di `/opt/homebrew/bin`, `/usr/local/bin`, `/usr/bin`, dan `PATH` (app GUI tidak mewarisi `PATH` shell).
- Semua teks UI memakai bahasa Indonesia santai konsisten dengan NotchKu.
- Urutan prioritas `NotchViewModel.activity`: `.recording` > `.charging` > `.downloading` > `.file` > `.music` > `.none`.
- Tidak ada proses CLI yang tertinggal saat item dibatalkan atau app keluar (`applicationWillTerminate`).
- Unduhan masuk staging sementara dulu lalu dipindahkan ke `~/Downloads` secara atomik dengan dedup `DownloadsWatcher`.

## Review Focus

1. **YouTube `&list=RD...` (Radio/Mix) vs `&list=PL...` (playlist biasa):** Mix `RD...` harus langsung diunduh sebagai 1 video (`--no-playlist`) tanpa modal; `&list=PL...` memunculkan modal dengan opsi `canDownloadSingleVideo == true` ("1 video saja" vs "Semua playlist"). *(Tes di Task 1 & Task 2)*
2. **Spotify Embed `__NEXT_DATA__` berubah / mentok 100 lagu:** Track satuan harus fallback ke JSON oEmbed jika Embed HTML gagal; playlist 100 lagu harus menandai `truncatedAt100 == true` untuk catatan di modal; halaman privat/tak terbaca menghasilkan pesan error bahasa Indonesia yang jelas. *(Tes di Task 1 & Task 2)*
3. **Instagram foto/carousel & postingan butuh login:** Saat `yt-dlp` gagal karena bukan video (`"There is no video in this post"`), manager harus otomatis beralih ke `gallery-dl`; error login/rate-limit menghasilkan pesan jelas yang mengarahkan ke opsi `cookies.txt` di Pengaturan. *(Tes di Task 1 & Task 2)*
4. **Tabrakan nama file & dobel notifikasi `DownloadsWatcher`:** File dengan nama sama di `~/Downloads` disimpan sebagai `Nama (2).ext` tanpa menimpa; `onWillPlaceFile` dipanggil sebelum pemindahan dan `DownloadsWatcher` mengabaikan nama itu walau `scan()` berjalan lebih dulu sebelum file muncul. *(Tes di Task 1 & Task 2)*
5. **Pembatalan & keluar app saat CLI aktif:** `cancel(_:)` dan `shutdown()` harus memanggil `terminate()` pada proses aktif, menghapus folder staging sementara, dan memastikan tidak ada item tertinggal dalam status `.downloading`. *(Tes di Task 2)*

---

### Task 1: Inti Logika Downloader (`DownloaderCore.swift`) + Unit Test

**Files:**
- Create: `mac/Sources/NotchKu/DownloaderCore.swift`
- Create: `mac/Tests/NotchKuTests/DownloaderCoreTests.swift`
- Modify: `mac/Package.swift` (tambah `.testTarget(name: "NotchKuTests", dependencies: ["NotchKu"], path: "Tests/NotchKuTests")` karena `main` belum punya target test — persis sama seperti `feature/reminder-detail` agar merge bersih)

**Interfaces:**
- Produces:
  - `enum DownloadPlatform: String, Codable, Equatable, Sendable { case youtube, spotify, instagram }`
  - `enum YouTubeFormat: String, CaseIterable, Identifiable, Codable, Sendable { case video, audio }`
  - `enum SpotifyKind: String, Equatable, Sendable { case track, album, playlist }`
  - `enum InstagramKind: String, Equatable, Sendable { case reel, post, tv }`
  - `struct ParsedDownloadURL: Equatable, Sendable` (`platform`, `canonicalURL: URL`, `youtubeVideoID: String?`, `youtubePlaylistID: String?`, `isYouTubeRadioMix: Bool`, `spotifyKind: SpotifyKind?`, `spotifyID: String?`, `instagramKind: InstagramKind?`)
  - `enum DownloadURLParser { static func parse(_ raw: String) -> ParsedDownloadURL? }`
  - `struct SpotifyTrackMeta: Equatable, Sendable` (`title: String`, `artist: String`, `album: String?`, `durationSeconds: Int?`, `coverURL: URL?`)
  - `struct SpotifyEmbedMetadata: Equatable, Sendable` (`kind: SpotifyKind`, `title: String`, `tracks: [SpotifyTrackMeta]`, `truncatedAt100: Bool`)
  - `enum SpotifyEmbedParser`:
    - `static func parseEmbedHTML(_ html: String, kind: SpotifyKind) -> SpotifyEmbedMetadata?`
    - `static func parseOEmbedJSON(_ data: Data) -> SpotifyEmbedMetadata?`
  - `struct ResolvedTools: Equatable, Sendable` (`ytDlp: URL?`, `galleryDl: URL?`, `ffmpeg: URL?`)
  - `enum ToolLocator { static func resolve(searchDirs: [String] = defaultSearchDirs, fileManager: FileManager = .default) -> ResolvedTools }`
  - `enum CLIArgBuilder`:
    - `static func ytDlpYouTube(url: URL, format: YouTubeFormat, outputTemplate: String, ffmpegDir: String?, cookiesPath: String?) -> [String]`
    - `static func ytDlpPlaylistInspect(url: URL, cookiesPath: String?) -> [String]`
    - `static func ytDlpSpotifySearch(track: SpotifyTrackMeta, outputTemplate: String, ffmpegDir: String?) -> [String]`
    - `static func ytDlpInstagram(url: URL, outputTemplate: String, ffmpegDir: String?, cookiesPath: String?) -> [String]`
    - `static func galleryDlInstagram(url: URL, outputDir: String, cookiesPath: String?) -> [String]`
    - `static func ffmpegTagAudio(input: URL, cover: URL?, meta: SpotifyTrackMeta, output: URL) -> [String]`
    - `static func parseProgress(line: String) -> Double?`
    - `static func looksLikeNoVideoError(_ output: String) -> Bool`
    - `static func looksLikeAuthError(_ output: String) -> Bool`
  - `enum DownloadFilePlacer`:
    - `static func sanitizedName(_ raw: String) -> String`
    - `static func uniqueDestination(in directory: URL, fileName: String, fileManager: FileManager = .default) -> URL`
    - `static func moveFiles(from stagingFiles: [URL], to downloadsDir: URL, batchSubfolderName: String?, beforePlace: (String) -> Void, fileManager: FileManager = .default) throws -> [URL]`

- [ ] **Step 1: Siapkan branch fitur bersih dari `main` & tambah target test di `mac/Package.swift`**

Run: `git checkout -b feature/media-downloader main`
Tambahkan `.testTarget(name: "NotchKuTests", dependencies: ["NotchKu"], path: "Tests/NotchKuTests")` ke `targets` di `mac/Package.swift`.
Expected: berada di branch `feature/media-downloader` (tanpa `Vault.swift`), `mac/Package.swift` sudah punya target `NotchKuTests`.

- [ ] **Step 2: Tulis unit test di `mac/Tests/NotchKuTests/DownloaderCoreTests.swift`**

Tulis test memakai Swift Testing (`import Testing`, `@testable import NotchKu`):
```swift
@Test func parsesYouTubeSingleVideoAndShortsAndMusic()
// watch?v=abc, youtu.be/abc, youtube.com/shorts/abc, music.youtube.com/watch?v=abc → platform == .youtube, youtubeVideoID == "abc", youtubePlaylistID == nil

@Test func distinguishesYouTubePlaylistFromRadioMix()
// watch?v=abc&list=RDxyz → youtubePlaylistID == nil, isYouTubeRadioMix == true
// watch?v=abc&list=PL123 → youtubeVideoID == "abc", youtubePlaylistID == "PL123", isYouTubeRadioMix == false
// youtube.com/playlist?list=PL123 → youtubeVideoID == nil, youtubePlaylistID == "PL123"

@Test func parsesSpotifyAndInstagramAndRejectsUnsupportedURLs()
// open.spotify.com/track/123?si=xx, /intl-id/album/456, /playlist/789
// instagram.com/reel/abc/, /p/def/, /tv/ghi/
// https://example.com, "bukan url", "" → nil

@Test func parsesSpotifyEmbedTrackAndPlaylistAndFlags100TrackCap()
// HTML berisi <script id="__NEXT_DATA__" type="application/json">...</script> untuk track (title, artists, duration ms, visualIdentity/coverArt) dan playlist (100 track → truncatedAt100 == true; 3 track → truncatedAt100 == false)

@Test func parsesSpotifyOEmbedFallbackJSON()
// {"title":"Lagu - Artis","thumbnail_url":"https://..."} → tracks.count == 1, coverURL tidak nil

@Test func toolLocatorFindsExecutablesInCustomDirs()
// Buat direktori temp berisi file executable dummy "yt-dlp" & "ffmpeg" → resolved.ytDlp != nil, resolved.galleryDl == nil

@Test func cliArgBuilderProducesExpectedFlagsAndParsesProgress()
// YouTube video: mengandung "--no-playlist", "--merge-output-format", "mp4", "--newline"
// YouTube audio: mengandung "-x", "--audio-format", "mp3"
// cookiesPath non-empty → mengandung "--cookies", cookiesPath
// parseProgress("notchku:42.5%") == 0.425; parseProgress("[download]  62.3% of ...") == 0.623; parseProgress("noise") == nil
// looksLikeNoVideoError("ERROR: [Instagram] ... There is no video in this post") == true
// looksLikeAuthError("ERROR: Requested content is not available, rate-limit reached or login required") == true

@Test func filePlacerAvoidsCollisionsAndCreatesBatchSubfolder()
// File "lagu.mp3" sudah ada di temp Downloads → dipindah jadi "lagu (2).mp3", beforePlace dipanggil dengan "lagu (2).mp3"
// Batch dengan batchSubfolderName: "Album Keren" → buat subfolder unik di Downloads, beforePlace dipanggil dengan nama subfolder
```

- [ ] **Step 3: Jalankan test dan pastikan gagal**

Run: `cd mac && swift test --filter DownloaderCoreTests`
Expected: FAIL (tipe-tipe `DownloaderCore` belum ada).

- [ ] **Step 4: Implement `mac/Sources/NotchKu/DownloaderCore.swift`**

Detail penting yang harus diikuti:
- `DownloadURLParser.parse(_:)`: terima URL dengan spasi/newline di sekitar; dukung path lokalisasi Spotify `/intl-xx/(track|album|playlist)/<id>`; deteksi YouTube Radio/Mix bila `list` diawali `RD` (`RD`, `RDAMVM`, `RDCLAK`, `RDMM`).
- `SpotifyEmbedParser.parseEmbedHTML(_:kind:)`: ekstrak JSON dari tag `<script id="__NEXT_DATA__"...>...</script>`, baca `props.pageProps.state.data.entity` (untuk track: `name`, `artists[].name`, `duration` ms, `coverArt.sources` / `visualIdentity.image`; untuk album/playlist: `name` + `trackList[]` dengan `title`, `subtitle`, `duration` ms). Set `truncatedAt100 = (kind == .playlist && tracks.count >= 100)`.
- `CLIArgBuilder`:
  - Selalu sertakan `--newline`, `--progress-template`, `"download:notchku:%(progress._percent_str)s"` pada `yt-dlp` agar parsing progres stabil.
  - YouTube Video: `-f "bv*[ext=mp4]+ba[ext=m4a]/b[ext=mp4]/bv*+ba/b" --merge-output-format mp4 --no-playlist`.
  - YouTube Audio: `-x --audio-format mp3 --audio-quality 0 --embed-thumbnail --add-metadata --no-playlist`.
  - Spotify→YouTube Music: query `"ytsearch1:\(track.artist) - \(track.title) official audio"` dengan `-x --audio-format mp3 --audio-quality 0 --no-playlist`.
  - `ytDlpPlaylistInspect`: `--flat-playlist --dump-single-json --no-warnings`.
  - `ffmpegTagAudio`: `-y -i <input>` (+ `-i <cover> -map 0:a -map 1:v -c:a copy -c:v mjpeg -id3v2_version 3` bila ada cover) + `-metadata title=... -metadata artist=...` (+ album bila ada).
- `DownloadFilePlacer`: pindahkan via `moveItem` (fallback `copyItem` + `removeItem` jika lintas volume/APFS mount berbeda antara `/var/folders` dan `~/Downloads`). Panggil `beforePlace(topLevelName)` **sebelum** menulis/memindahkan ke `downloadsDir`.

- [ ] **Step 5: Jalankan test dan pastikan semua lulus**

Run: `cd mac && swift test --filter DownloaderCoreTests`
Expected: semua test PASS.

- [ ] **Step 6: Commit Task 1**

```bash
git add docs/superpowers/specs/2026-12-21-media-downloader-design.md docs/superpowers/plans/2026-12-21-media-downloader.md mac/Package.swift mac/Sources/NotchKu/DownloaderCore.swift mac/Tests/NotchKuTests/DownloaderCoreTests.swift
git commit -m "Mac: inti logika media downloader (parser URL, Spotify embed, CLI, file placer)"
```

---

### Task 2: `DownloadsWatcher.ignore` + `DownloaderManager` (`Downloader.swift`) + Unit Test

**Files:**
- Modify: `mac/Sources/NotchKu/ShelfExtras.swift:10-67` (tambah `ignore(_ name: String, for seconds: TimeInterval = 15)` dan pengecekan `ignored` dengan TTL di `scan()`)
- Create: `mac/Sources/NotchKu/Downloader.swift`
- Create: `mac/Tests/NotchKuTests/DownloaderManagerTests.swift`

**Interfaces:**
- Consumes: semua tipe dari `DownloaderCore.swift` (Task 1).
- Produces:
  - Di `DownloadsWatcher`: `func ignore(_ name: String, for seconds: TimeInterval = 15)` dan helper testable `func shouldIgnore(_ name: String, now: Date = Date()) -> Bool`.
  - `protocol RunningProcess: AnyObject, Sendable { func terminate() }`
  - `struct ProcessResult: Sendable { let exitCode: Int32; let stdout: String; let stderr: String }`
  - `protocol ProcessRunning: Sendable`:
    `func run(executable: URL, arguments: [String], onLine: @escaping @Sendable (String) -> Void, onStarted: @escaping @Sendable (RunningProcess) -> Void) async throws -> ProcessResult`
  - `protocol DownloaderNetworkFetching: Sendable`:
    `func fetchData(from url: URL) async throws -> Data`
  - `struct DownloadItem: Identifiable, Equatable`:
    - `enum Status: Equatable { case queued, preparing, downloading(Double?), processing, completed([URL]), failed(String) }`
    - `let id: UUID`, `let platform: DownloadPlatform`, `let sourceURL: URL`, `var title: String`, `var subtitle: String`, `let format: YouTubeFormat`, `var status: Status`, `let batchFolderName: String?`, `let spotifyMeta: SpotifyTrackMeta?`
  - `struct PendingPlaylistPrompt: Identifiable, Equatable`:
    - `let id: UUID`, `let platform: DownloadPlatform`, `let title: String`, `let itemCount: Int`, `let truncatedAt100: Bool`, `let canDownloadSingleVideo: Bool`
  - `@MainActor final class DownloaderManager: ObservableObject`:
    - `@Published private(set) var items: [DownloadItem]`
    - `@Published private(set) var pendingPrompt: PendingPlaylistPrompt?`
    - `@Published private(set) var isInspectingLink: Bool`
    - `@Published private(set) var inputError: String?`
    - `@Published private(set) var tools: ResolvedTools`
    - `@Published var selectedYouTubeFormat: YouTubeFormat`
    - `@Published var isEditingInput: Bool`
    - `var cookiesPath: String`
    - `var downloadsDirectory: URL`
    - `var onWillPlaceFile: ((String) -> Void)?`
    - `var onCompleted: (([URL]) -> Void)?`
    - `var isConfirming: Bool { pendingPrompt != nil }`
    - `var isActive: Bool` (true saat ada item `.preparing` / `.downloading` / `.processing`)
    - `var activeItem: DownloadItem?`
    - `var activeProgress: Double?`
    - `var pendingCount: Int`
    - `func refreshTools()`
    - `func submit(_ raw: String, format: YouTubeFormat? = nil)`
    - `func confirmPlaylist(downloadAll: Bool)`
    - `func cancelPlaylistPrompt()`
    - `func cancel(_ id: UUID)`
    - `func retry(_ id: UUID)`
    - `func remove(_ id: UUID)`
    - `func clearFinished()`
    - `func shutdown()`

- [ ] **Step 1: Tulis unit test di `mac/Tests/NotchKuTests/DownloaderManagerTests.swift`**

Gunakan `MockProcessRunner` & `MockNetworkFetcher` dan temp directory untuk `downloadsDirectory`:
```swift
@Test @MainActor func downloadsWatcherIgnoresRegisteredNameBeforeAndAfterScan()
// watcher.ignore("lagu.mp3", for: 10) → shouldIgnore("lagu.mp3") == true; setelah expired → false

@Test @MainActor func submitYouTubeSingleVideoRunsAndCallsHooksInOrder()
// MockProcessRunner tulis file dummy ke folder staging yang diterima argumen "-o" + emit "notchku:50.0%"
// Verifikasi: onWillPlaceFile dipanggil SEBELUM file muncul di downloadsDir, onCompleted dipanggil dengan URL hasil di downloadsDir, status == .completed

@Test @MainActor func submitYouTubeWatchWithListShowsPromptAndRespectsChoice()
// watch?v=abc&list=PL123 → pendingPrompt != nil, canDownloadSingleVideo == true, itemCount == 3
// confirmPlaylist(downloadAll: false) → cuma 1 item diantrekan
// Ulangi dengan downloadAll: true → 3 item diantrekan berurutan

@Test @MainActor func submitYouTubeRadioMixSkipsPrompt()
// watch?v=abc&list=RDxyz → pendingPrompt == nil, langsung antre 1 item

@Test @MainActor func submitSpotifyPlaylistShowsPromptWith100CapAndDownloadsTrack()
// MockNetworkFetcher kembalikan Embed HTML 100 track → pendingPrompt?.truncatedAt100 == true
// Track tunggal Spotify → fallback oEmbed saat Embed HTML 404 → panggil yt-dlp search + ffmpeg tag → .completed

@Test @MainActor func instagramFallsBackToGalleryDlOnNoVideoAndSurfacesAuthError()
// 1) yt-dlp exit 1 dengan stderr "There is no video in this post" → otomatis jalankan gallery-dl yang menulis 2 JPG → .completed dengan 2 file
// 2) yt-dlp & gallery-dl exit 1 dengan "login required" → status .failed mengandung "cookies.txt"

@Test @MainActor func cancelAndShutdownTerminateRunningProcessAndCleanStaging()
// MockProcessRunner nahan continuation sampai terminate() dipanggil → cancel(id) atau shutdown() memanggil terminate(), status bukan .downloading, direktori staging sudah terhapus
```

- [ ] **Step 2: Jalankan test dan pastikan gagal**

Run: `cd mac && swift test --filter DownloaderManagerTests`
Expected: FAIL (`DownloaderManager` belum ada).

- [ ] **Step 3: Tambah `ignore(_:for:)` di `mac/Sources/NotchKu/ShelfExtras.swift`**

Di `DownloadsWatcher`: simpan `private var ignored: [String: Date] = [:]`. Di `scan()`, bersihkan entri yang sudah kedaluwarsa dan lewati `name` bila `shouldIgnore(name)` bernilai `true` (juga masukkan ke `known` jika file-nya sudah terlihat di disk agar setelah TTL habis tidak mendadak dianggap file baru).

- [ ] **Step 4: Implement `mac/Sources/NotchKu/Downloader.swift`**

Detail penting:
- `SystemProcessRunner`: jalankan `Process()` di background queue, baca stdout+stderr per baris (via `Pipe` + `readabilityHandler` tanpa deadlock), panggil `onStarted(handle)` sebelum `waitUntilExit()`, panggil `terminate()` (dan `SIGKILL` fallback bila perlu) saat dibatalkan.
- Pemrosesan antrean berurutan (`processQueueIfNeeded()`): 1 item aktif pada satu waktu.
- Saat `submit(_:format:)`:
  - Validasi URL lewat `DownloadURLParser.parse`. Jika invalid → set `inputError = "Link harus dari Spotify, YouTube, atau Instagram."`.
  - Cek ketersediaan `yt-dlp` (jika tidak ada → set `inputError` ramah + tampil banner install).
  - YouTube playlist (`/playlist?list=...`) atau `watch?v=...&list=...` (non-Mix): set `isInspectingLink = true`, jalankan `yt-dlp --flat-playlist --dump-single-json`, tampilkan `pendingPrompt`.
  - Spotify album/playlist: fetch Embed HTML → tampilkan `pendingPrompt` (untuk track satuan langsung antre tanpa modal).
  - Instagram: jalankan `yt-dlp` dulu; bila `looksLikeNoVideoError(stderr)` → otomatis jalankan `gallery-dl` (kalau `gallery-dl` belum terpasang → pesan `"Postingan foto IG butuh gallery-dl (brew install gallery-dl)"`).
- Batch Shelf protection: untuk batch ≥ 4 file yang ditaruh dalam subfolder (`batchFolderName != nil`), masukkan **folder hasil** ke `onCompleted([folderURL])` agar Shelf tidak dibanjiri puluhan item; untuk 1–3 file masukkan langsung file-nya.
- `shutdown()`: batalkan task aktif, panggil `terminate()` pada `currentProcess`, dan hapus direktori staging aktif.

- [ ] **Step 5: Jalankan seluruh test Swift dan pastikan lulus**

Run: `cd mac && swift test`
Expected: semua test (`DownloaderCoreTests`, `DownloaderManagerTests`) PASS.

- [ ] **Step 6: Commit Task 2**

```bash
git add mac/Sources/NotchKu/ShelfExtras.swift mac/Sources/NotchKu/Downloader.swift mac/Tests/NotchKuTests/DownloaderManagerTests.swift
git commit -m "Mac: DownloaderManager antrean, konfirmasi playlist, fallback IG, dan dedup DownloadsWatcher"
```

---

### Task 3: Pengaturan & Sambungan App (`Settings.swift`, `NotchViewModel.swift`, `NotchWindow.swift`, `App.swift`)

**Files:**
- Modify: `mac/Sources/NotchKu/Settings.swift`
- Modify: `mac/Sources/NotchKu/NotchViewModel.swift`
- Modify: `mac/Sources/NotchKu/NotchWindow.swift`
- Modify: `mac/Sources/NotchKu/App.swift`

**Interfaces:**
- Consumes: `DownloaderManager`, `YouTubeFormat`, `ToolLocator` (Tasks 1–2); `DownloadsWatcher.ignore` (Task 2).
- Produces:
  - Di `AppSettings`:
    - `DefaultTab.downloader` (`label: "Download"`)
    - `@Published var showDownloader: Bool` (default `true`, key `"showDownloader"`)
    - `@Published var downloaderDefaultYouTubeFormat: String` (default `"video"`, key `"downloaderDefaultYouTubeFormat"`)
    - `@Published var downloaderCookiesPath: String` (default `""`, key `"downloaderCookiesPath"`)
  - Di `NotchViewModel`:
    - `Tab.downloader` (`icon: "arrow.down.circle.fill"`, `title: "Download"`)
    - `Activity.downloading`
    - `let downloader: DownloaderManager`
  - Di `NotchController`: `.environmentObject(vm.downloader)` + guard collapse `!vm.downloader.isConfirming && !vm.downloader.isEditingInput`.
  - Di `AppDelegate`: `applicationWillTerminate(_:)` memanggil `viewModel?.downloader.shutdown()`.

- [ ] **Step 1: Tambah pengaturan Download di `mac/Sources/NotchKu/Settings.swift`**

- Tambah `case downloader` ke `DefaultTab` (`"Download"`).
- Tambah 3 `@Published` properties + inisialisasi + `resetToDefaults()`.
- Di `SettingsView`:
  - Di `Section("Fitur")`, tambah `Toggle("Media Downloader", isOn: $s.showDownloader)`.
  - Tambah `Section("Media Downloader")` (disabled saat `!s.showDownloader`):
    - Picker `"Format default YouTube"`: `"Video (MP4)"` (`"video"`), `"Audio (MP3)"` (`"audio"`).
    - Baris `"Cookies Instagram (opsional)"`: tampilkan nama file atau `"Tidak dipakai"`, tombol `"Pilih…"` (`NSOpenPanel` `.plainText` / `.txt`) dan tombol `"Hapus"` bila terisi.
    - Footer singkat menjelaskan fungsi `cookies.txt` (khusus postingan Instagram yang butuh login) serta status deteksi `yt-dlp`, `gallery-dl`, `ffmpeg`.

- [ ] **Step 2: Sambungkan `DownloaderManager` ke `mac/Sources/NotchKu/NotchViewModel.swift`**

- Tambah `case downloader` di `Tab` (sebelum `.mirror`).
- Tambah `case downloading` di `Activity`, prioritas di `var activity`:
  `recording` → `charging` → `downloading` (`downloader.isActive`) → `file` → `music` → `none`.
- Di `init`:
  - Forward `downloader.objectWillChange` (atau `$items` / `$isInspectingLink` / `isActive`) agar `NotchRootView` memperbarui *live activity* saat progres berubah.
  - Sink `settings.$downloaderDefaultYouTubeFormat` → `downloader.selectedYouTubeFormat`.
  - Sink `settings.$downloaderCookiesPath` → `downloader.cookiesPath`.
  - `downloader.onWillPlaceFile = { [weak self] name in self?.downloads.ignore(name) }`.
  - `downloader.onCompleted = { [weak self] urls in ... }` → jika `settings.showShelf`, `shelf.add(urls)`; jika `settings.downloadNotify`, `if let first = urls.first { self.flashFile(first, kind: .download) }`.
- Tambah `if settings.showDownloader { tabs.append(.downloader) }` di `visibleTabs`.

- [ ] **Step 3: Sambungkan environment, guard collapse, dan shutdown**

- `NotchWindow.swift`:
  - Tambah `.environmentObject(vm.downloader)` pada `NotchRootView()`.
  - Di `tick()`, jangan tutup notch saat `vm.downloader.isConfirming || vm.downloader.isEditingInput`.
- `App.swift`:
  - Implement `func applicationWillTerminate(_ notification: Notification) { viewModel?.downloader.shutdown() }`.

- [ ] **Step 4: Build & jalankan test**

Run: `cd mac && swift test`
Expected: compile sementara akan butuh `case .downloader` & `case .downloading` di `Views.swift` — tambahkan placeholder sementara hanya jika perlu, atau lanjut langsung ke Task 4 sebelum commit jika Swift switch exhaustive; lebih bersih: tambahkan 2 baris stub kecil `EmptyView()` di `Views.swift` agar Task 3 compile & pass `swift test` sendiri, lalu diisi penuh di Task 4.
Run: `cd mac && swift test && swift build`
Expected: PASS & build sukses.

- [ ] **Step 5: Commit Task 3**

```bash
git add mac/Sources/NotchKu/Settings.swift mac/Sources/NotchKu/NotchViewModel.swift mac/Sources/NotchKu/NotchWindow.swift mac/Sources/NotchKu/App.swift mac/Sources/NotchKu/Views.swift
git commit -m "Mac: pengaturan, ViewModel, live activity, dan lifecycle untuk Media Downloader"
```

---

### Task 4: UI Tab Download, Modal Konfirmasi Playlist, Tab Bar Adaptif & Live Activity (`DownloaderView.swift`, `Views.swift`)

**Files:**
- Create: `mac/Sources/NotchKu/DownloaderView.swift`
- Modify: `mac/Sources/NotchKu/Views.swift` (`ExpandedView` switch + tab bar adaptif, `ClosedActivityView` case `.downloading`)

**Interfaces:**
- Consumes: `DownloaderManager`, `DownloadItem`, `PendingPlaylistPrompt`, `ClipboardManager`, `NotchViewModel`, `AppSettings`.
- Produces: `struct DownloaderView: View`.

- [ ] **Step 1: Buat `mac/Sources/NotchKu/DownloaderView.swift`**

Struktur tampilan (muat rapi di tinggi konten ~125–165pt):
1. **Bar Input atas (`HStack`, tinggi ~28pt):**
   - `TextField("Tempel link Spotify, YouTube, atau IG…", text: $urlText)` dengan `@FocusState` disinkronkan ke `downloader.isEditingInput`, `.onSubmit { triggerSubmit() }`.
   - Tombol **Paste** (ikon `doc.on.clipboard`) yang membaca `NSPasteboard.general.string(forType: .string)` → langsung mengisi `urlText` dan jika valid langsung memanggil `downloader.submit(...)`.
   - Sakelar cepat **MP4 / MP3** (tampil ringkas saat input kosong atau link YouTube; diikat ke `$downloader.selectedYouTubeFormat`).
   - Tombol **Download** (`arrow.down.circle.fill`) — disabled saat input kosong atau `isInspectingLink`.
2. **Banner / Chip Kontekstual (maks 1 baris tipis bila relevan):**
   - Jika `downloader.tools.ytDlp == nil`: banner peringatan `"yt-dlp belum terpasang"` + tombol `"Salin perintah"` (`brew install yt-dlp gallery-dl`) + tombol `"Cek lagi"` (`downloader.refreshTools()`).
   - Else jika `downloader.inputError != nil`: teks error merah singkat + tombol `✕`.
   - Else jika di clipboard terbaru (`NSPasteboard.general` / `clipboard.items.first`) ada URL valid yang belum ada di `downloader.items`: chip 1-klik `"Unduh link [Spotify/YouTube/IG] dari clipboard"` → klik langsung `downloader.submit(url)`.
3. **Daftar Antrean (`ScrollView` vertikal):**
   - Kosong: teks singkat `"Salin link Spotify, YouTube, atau Instagram lalu tempel di sini"`.
   - Per item (`DownloadRow`): ikon platform, judul + status/progres persen (bar progres tipis saat `.downloading`), tombol sesuai status:
     - Aktif / Antre → tombol `✕` (`downloader.cancel(item.id)`).
     - Gagal → pesan ringkas + tombol `↻` (`downloader.retry(item.id)`) & `✕`.
     - Selesai → tombol buka (`NSWorkspace.shared.open`) & tampil di Finder (`NSWorkspace.shared.activateFileViewerSelecting`).
   - Tombol kecil `"Bersihkan"` di pojok saat ada item selesai/gagal.
4. **Overlay Modal Konfirmasi Playlist (`if let prompt = downloader.pendingPrompt`):**
   - Kartu gelap semi-transparan menimpa isi tab (mengisi area tab, sudut membulat):
   - Judul: `"Terdeteksi \(prompt.platform == .spotify ? "Album/Playlist" : "Playlist")"` + nama playlist & jumlah item (`"\(prompt.itemCount) item"`).
   - Bila `prompt.truncatedAt100`: catatan kuning kecil `"Embed publik Spotify dibatasi 100 lagu pertama."`.
   - Tombol aksi:
     - `Batal` → `downloader.cancelPlaylistPrompt()`
     - Bila `prompt.canDownloadSingleVideo`: `1 video saja` → `downloader.confirmPlaylist(downloadAll: false)`
     - `Lanjutkan (\(prompt.itemCount))` (aksen putih/biru menonjol) → `downloader.confirmPlaylist(downloadAll: true)`

- [ ] **Step 2: Update `mac/Sources/NotchKu/Views.swift`**

- `ExpandedView`:
  - Ganti stub `case .downloader:` menjadi `DownloaderView()`.
  - Buat lebar `TabButton` dan spacing `HStack` adaptif berdasarkan `vm.visibleTabs.count`:
    - `count <= 5`: `width = 28`, `spacing = 6` (persis seperti sekarang).
    - `count == 6`: `width = 24`, `spacing = 4`.
    - `count >= 7`: `width = 22`, `spacing = 3`.
    (7 tab × 22 + 6 × 3 = 172pt, atau untuk `notchSize == .small` lebar tombol 21pt × 7 + 6 × 2 = 159pt ≤ 163pt ruang kiri hardware notch — tidak bertabrakan di ukuran Kecil sekalipun.)
- `ClosedActivityView`:
  - Implement `case .downloading:`:
    - Kiri: ikon `arrow.down.circle.fill` berwarna biru/cyan (dengan animasi pulse halus saat aktif).
    - Kanan: jika `downloader.activeProgress` ada → teks `"\(Int((p * 100).rounded()))%"` (`monospacedDigit`), jika masih preparing/processing → `"..."` atau `"\(downloader.pendingCount)"`.

- [ ] **Step 3: Jalankan test & release build**

Run: `cd mac && swift test && swift build -c release`
Expected: semua unit test PASS dan release build sukses tanpa error.

- [ ] **Step 4: Commit Task 4**

```bash
git add mac/Sources/NotchKu/DownloaderView.swift mac/Sources/NotchKu/Views.swift
git commit -m "Mac: tampilan tab Media Downloader, modal playlist, tab bar adaptif, dan live activity"
```

---

### Task 5: Pasang Tool Lokal (`yt-dlp`, `gallery-dl`), Verifikasi Build & Cek Manual

**Files:**
- (Tidak ada perubahan kode kecuali perbaikan bug yang ditemukan saat verifikasi)
- Optional update: `mac/BUILD.md` (tambah 1 baris ringkasan fitur Downloader di tabel fitur)

- [ ] **Step 1: Pastikan `yt-dlp` dan `gallery-dl` terpasang di Mac ini**

Run: `brew install yt-dlp gallery-dl`
Expected: `which yt-dlp gallery-dl ffmpeg` menampilkan ketiganya di `/opt/homebrew/bin/`.

- [ ] **Step 2: Jalankan seluruh test suite dan build app**

Run: `cd mac && swift test && ./build.sh --install`
Expected: semua test PASS dan `✅ BUILD SUKSES — terinstall di /Applications/NotchKu.app`.
*(Catatan: bila pengguna ingin memakai build pribadi bersama Vault & Reminder detail, merge `feature/media-downloader` ke `private/vault` lalu jalankan `./build.sh --install` dari `private/vault`.)*

- [ ] **Step 3: Verifikasi cepat parser Spotify Embed & CLI secara langsung (smoke check)**

- Cek manual di NotchKu yang baru di-install (atau tes CLI via `yt-dlp --version` & `gallery-dl --version`):
  1. Buka tab Download di notch ukuran Kecil (`560×180`) → pastikan bar tab tidak bertabrakan dengan notch.
  2. Paste link YouTube satuan (MP4 & MP3) → tutup notch → cek live activity progres → selesai masuk `~/Downloads` & Shelf cuma 1 kali (tidak dobel dari `DownloadsWatcher`).
  3. Paste link YouTube dengan `&list=PL...` → cek modal konfirmasi muncul ("1 video saja" vs "Semua playlist") & notch tidak auto-nutup.
  4. Paste link Spotify track → selesai jadi MP3 dengan cover + metadata; paste link playlist Spotify → modal konfirmasi muncul.
  5. Paste link Instagram Reels & link post foto/carousel → Reels via `yt-dlp`, foto via `gallery-dl`.
  6. Batalin download saat jalan & keluar NotchKu (`⌘Q`) → cek `pgrep -fl "yt-dlp|gallery-dl"` kosong (tidak ada proses zombie).

- [ ] **Step 4: Update `mac/BUILD.md` & commit akhir (jika ada perubahan)**

```bash
git add mac/BUILD.md
git commit -m "Docs: catat fitur Media Downloader di BUILD.md"
```
