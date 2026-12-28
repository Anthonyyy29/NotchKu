import AppKit
import AVFoundation
import EventKit
import IOKit.ps

// MARK: - Now Playing (Spotify & Apple Music lewat AppleScript, YouTube Music lewat BrowserMusic)

@MainActor
final class NowPlayingManager: ObservableObject {
    enum Source: Equatable {
        case none, spotify, music, browser

        var bundleID: String? {
            switch self {
            case .spotify: return "com.spotify.client"
            case .music: return "com.apple.Music"
            case .none, .browser: return nil
            }
        }
    }

    struct Snapshot {
        var source: Source
        var state: String
        var title: String
        var artist: String
        /// Spotify: alamat gambarnya. Browser: penandanya, berubah = gambarnya ganti
        var art: String
        var duration: Double
        var position: Double
        var volume: Double
        /// Browser yang memutar
        var app = "", appName = ""
    }

    @Published private(set) var source: Source = .none
    @Published private(set) var title = ""
    @Published private(set) var artist = ""
    @Published private(set) var isPlaying = false
    @Published private(set) var artwork: NSImage?
    @Published private(set) var duration: Double = 0
    @Published private(set) var position: Double = 0
    /// 0–100, volume di dalam Spotify / Music (bukan volume sistem)
    @Published private(set) var volume: Double = 50
    private var volumeEditedAt = Date.distantPast
    private var volumeTask: Task<Void, Never>?

    /// Browser yang lagi memutar, buat dibuka waktu covernya diklik
    @Published private(set) var browserName = ""
    private var browserID = ""

    var preference: AppSettings.MusicSource = .auto {
        didSet {
            guard oldValue != preference else { return }
            if !allows(.browser) { stopBrowserReader() }
            poll()
        }
    }
    private var enabled = true
    private var positionDate = Date()
    /// Browser baru melapor yang benar ±0,5 detik setelah disuruh. Sampai saat ini, percaya yang di layar
    private var trustScreenUntil = Date.distantPast
    private var artworkKey = ""
    private var timer: Timer?
    private var polling = false
    private let queue = DispatchQueue(label: "notchku.nowplaying")
    private let poller = ScriptRunner()
    private let browser: BrowserMusic

    init(preference: AppSettings.MusicSource = .auto, browser: BrowserMusic = BrowserMusic()) {
        self.preference = preference
        self.browser = browser
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        poll()
    }

    func currentPosition(at date: Date) -> Double {
        guard duration > 0 else { return 0 }
        let p = isPlaying ? position + date.timeIntervalSince(positionDate) : position
        return min(max(p, 0), duration)
    }

    // MARK: Controls

    func playPause() {
        position = currentPosition(at: Date())
        positionDate = Date()
        isPlaying.toggle()
        trustScreenUntil = Date() + 0.7
        command("playpause", browser: "press 2")
    }

    func nextTrack() { command("next track", browser: "press 4") }
    func previousTrack() { command("previous track", browser: "press 5") }

    /// Buka app musiknya & langsung ke lagu yang lagi jalan
    func openPlayer() {
        switch source {
        case .spotify:
            queue.async {
                // spotify:track:xxxx → Spotify kebuka di halaman lagu itu (lagunya nggak keputus)
                let uri = NowPlayingManager.runScript(
                    "tell application id \"com.spotify.client\" to return spotify url of current track"
                )?.stringValue
                Task { @MainActor in
                    if let uri, uri.hasPrefix("spotify:"), let url = URL(string: uri) {
                        NSWorkspace.shared.open(url)
                    } else {
                        NowPlayingManager.activateApp("com.spotify.client")
                    }
                }
            }
        case .music:
            queue.async {
                _ = NowPlayingManager.runScript("""
                tell application id "com.apple.Music"
                    activate
                    try
                        reveal current track
                    end try
                end tell
                """)
            }
        case .browser:
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: browserID) {
                NSWorkspace.shared.openApplication(at: url, configuration: .init())
            }
        case .none:
            break
        }
    }

    nonisolated static func activateApp(_ bundleID: String) {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.activate()
    }

    /// Lompat ke detik tertentu
    func seek(to seconds: Double) {
        guard duration > 0 else { return }
        let target = min(max(seconds, 0), duration)
        position = target
        positionDate = Date()
        trustScreenUntil = Date() + 0.7
        command("set player position to \(Int(target.rounded()))", browser: "seek \(target)")
    }

    /// Ubah volume app musik (dikirim max ~8x per detik biar nggak banjir AppleScript)
    func setVolume(_ value: Double) {
        volume = min(max(value, 0), 100)
        volumeEditedAt = Date()
        guard volumeTask == nil else { return }
        volumeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard let self else { return }
            self.volumeTask = nil
            self.command("set sound volume to \(Int(self.volume.rounded()))", repoll: false)
        }
    }

    private func command(_ cmd: String, browser question: String? = nil, repoll: Bool = true) {
        guard source != .none else { return }
        let id = source.bundleID
        queue.async { [weak self, browser] in
            if let id {
                _ = NowPlayingManager.runScript("tell application id \"\(id)\" to \(cmd)")
            } else if let question {
                browser.ask(question)
            }
            guard repoll else { return }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 300_000_000)
                self?.poll()
            }
        }
    }

    // MARK: Polling

    func setEnabled(_ on: Bool) {
        enabled = on
        if on { poll() } else { apply(nil); stopBrowserReader() }
    }

    private func allows(_ s: AppSettings.MusicSource) -> Bool { preference == .auto || preference == s }
    private func stopBrowserReader() { queue.async { [browser] in browser.stop() } }

    func poll() {
        guard enabled else { return }
        guard !polling else { return }
        let spotifyOn = allows(.spotify) && NowPlayingManager.isRunning("com.spotify.client")
        let musicOn = allows(.music) && NowPlayingManager.isRunning("com.apple.Music")
        let browserOn = allows(.browser), current = source
        guard spotifyOn || musicOn || browserOn else {
            apply(nil)
            return
        }
        polling = true
        let asked = Date()
        queue.async { [weak self, poller, browser] in
            var snaps: [Snapshot] = []
            if spotifyOn, let s = NowPlayingManager.fetch(.spotify, with: poller) { snaps.append(s) }
            if musicOn, let s = NowPlayingManager.fetch(.music, with: poller) { snaps.append(s) }
            if browserOn, let s = browser.song() { snaps.append(s) }
            let pick = NowPlayingManager.pick(snaps, current: current)
            Task { @MainActor in
                guard let self else { return }
                self.polling = false
                guard asked >= self.trustScreenUntil else { return }
                self.apply(self.enabled ? pick : nil)
            }
        }
    }

    /// Yang lagi bunyi menang. Semuanya diam → tetap di lagu yang tadi, biar bisa dilanjut dari notch
    nonisolated static func pick(_ snaps: [Snapshot], current: Source) -> Snapshot? {
        snaps.first { $0.state.contains("play") } ?? snaps.first { $0.source == current } ?? snaps.first
    }

    private func apply(_ s: Snapshot?) {
        guard let s else {
            if source != .none { source = .none }
            if !title.isEmpty { title = "" }
            if !artist.isEmpty { artist = "" }
            if isPlaying { isPlaying = false }
            if artwork != nil { artwork = nil }
            if duration != 0 { duration = 0 }
            artworkKey = ""
            return
        }
        if source != s.source { source = s.source }
        if title != s.title { title = s.title }
        if artist != s.artist { artist = s.artist }
        if browserName != s.appName { browserName = s.appName }
        browserID = s.app
        let playing = s.state.contains("play")
        if isPlaying != playing { isPlaying = playing }
        if abs(duration - s.duration) > 0.5 { duration = s.duration }
        // jangan timpa slider yang lagi digeser user
        if Date().timeIntervalSince(volumeEditedAt) > 1.5, abs(volume - s.volume) >= 1 { volume = s.volume }
        if abs(currentPosition(at: Date()) - s.position) > 1.5 || !playing {
            position = s.position
            positionDate = Date()
        }

        let key = "\(s.source)|\(s.title)|\(s.artist)|\(s.art)"
        if key != artworkKey {
            artworkKey = key
            artwork = nil
            loadArtwork(for: s, key: key)
        }
    }

    private func loadArtwork(for s: Snapshot, key: String) {
        if s.source == .spotify, !s.art.isEmpty, let url = URL(string: s.art) {
            URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
                guard let data, let img = NSImage(data: data) else { return }
                Task { @MainActor in
                    if self?.artworkKey == key { self?.artwork = img }
                }
            }.resume()
        } else if s.source == .music {
            queue.async { [weak self] in
                let script = """
                tell application id "com.apple.Music"
                    try
                        return raw data of artwork 1 of current track
                    end try
                end tell
                """
                guard let data = NowPlayingManager.runScript(script)?.data,
                      let img = NSImage(data: data) else { return }
                Task { @MainActor in
                    if self?.artworkKey == key { self?.artwork = img }
                }
            }
        } else if s.source == .browser {
            queue.async { [weak self, browser] in
                guard let data = browser.cover(), let img = NSImage(data: data) else { return }
                Task { @MainActor in
                    if self?.artworkKey == key { self?.artwork = img }
                }
            }
        }
    }

    // MARK: AppleScript helpers (jalan di background queue)

    nonisolated static func isRunning(_ bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    /// Nyimpen skrip yang dipakai berulang: macOS memeriksa keamanan tiap skrip baru, dan itu jauh lebih berat
    /// daripada menjalankannya. Satu runner cuma boleh dipakai dari satu antrean.
    final class ScriptRunner: @unchecked Sendable {
        private var ready: [String: NSAppleScript] = [:]

        func run(_ source: String) -> NSAppleEventDescriptor? {
            guard let script = ready[source] ?? NSAppleScript(source: source) else { return nil }
            var error: NSDictionary?
            let result = script.executeAndReturnError(&error)
            // gagal (misalnya pemutarnya dibuka ulang) → berikutnya mulai dari skrip baru
            ready[source] = error == nil ? script : nil
            return error == nil ? result : nil
        }
    }

    /// Buat perintah yang cuma sekali jalan
    nonisolated static func runScript(_ source: String) -> NSAppleEventDescriptor? { ScriptRunner().run(source) }

    nonisolated static func fetch(_ src: Source, with runner: ScriptRunner) -> Snapshot? {
        guard let id = src.bundleID else { return nil }
        let artPart = src == .spotify ? "(artwork url of t)" : "\"\""
        let script = """
        tell application id "\(id)"
            set ps to (player state as string)
            if ps is "stopped" then return "stopped"
            set t to current track
            return ps & "~|~" & (name of t) & "~|~" & (artist of t) & "~|~" & \(artPart) & "~|~" & ((duration of t) as string) & "~|~" & ((player position) as string) & "~|~" & ((sound volume) as string)
        end tell
        """
        guard let out = runner.run(script)?.stringValue else { return nil }
        let parts = out.components(separatedBy: "~|~")
        guard parts.count >= 6 else { return nil }
        var dur = number(parts[4])
        if src == .spotify { dur /= 1000 } // Spotify ngasih milidetik
        let vol = parts.count >= 7 ? number(parts[6]) : 50
        return Snapshot(source: src, state: parts[0], title: parts[1], artist: parts[2],
                        art: parts[3], duration: dur, position: number(parts[5]), volume: vol)
    }

    nonisolated private static func number(_ s: String) -> Double {
        Double(s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")) ?? 0
    }
}

// MARK: - Battery (IOKit)

@MainActor
final class BatteryManager: ObservableObject {
    @Published private(set) var percent = 100
    @Published private(set) var isCharging = false
    @Published private(set) var isPluggedIn = false
    @Published private(set) var hasBattery = false

    var onPlugChange: ((Bool) -> Void)?
    private var runLoopSource: CFRunLoopSource?

    init() {
        update(notify: false)
        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            let manager = Unmanaged<BatteryManager>.fromOpaque(ctx).takeUnretainedValue()
            MainActor.assumeIsolated { manager.update(notify: true) }
        }, context)?.takeRetainedValue() {
            runLoopSource = source
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        }
    }

    func update(notify: Bool) {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef]
        else { return }

        for ps in list {
            guard let desc = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any],
                  (desc["Type"] as? String) == "InternalBattery"
            else { continue }

            let current = desc["Current Capacity"] as? Int ?? 0
            let maxCap = desc["Max Capacity"] as? Int ?? 100
            let plugged = (desc["Power Source State"] as? String) == "AC Power"
            let charging = desc["Is Charging"] as? Bool ?? false
            let pct = maxCap > 0 ? Int((Double(current) / Double(maxCap) * 100).rounded()) : current

            hasBattery = true
            if percent != pct { percent = pct }
            if isCharging != charging { isCharging = charging }
            if isPluggedIn != plugged {
                isPluggedIn = plugged
                if notify { onPlugChange?(plugged) }
            }
            return
        }
        hasBattery = false
    }
}

// MARK: - Calendar (EventKit)

@MainActor
final class CalendarManager: ObservableObject {
    enum State { case loading, denied, ready }

    @Published private(set) var events: [EKEvent] = []
    @Published private(set) var state: State = .loading

    private let store = EKEventStore()
    private var activated = false

    init() {
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    /// Minta izin kalender cuma kalau fiturnya dinyalain
    func activate() {
        guard !activated else { return }
        activated = true
        requestAccess()
    }

    private func requestAccess() {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess:
            state = .ready
            refresh()
        case .notDetermined:
            store.requestFullAccessToEvents { [weak self] granted, _ in
                Task { @MainActor in
                    self?.state = granted ? .ready : .denied
                    self?.refresh()
                }
            }
        default:
            state = .denied
        }
    }

    func refresh() {
        guard state == .ready else { return }
        let now = Date()
        let cal = Calendar.current
        let start = cal.startOfDay(for: now)
        let end = cal.date(byAdding: .day, value: 1, to: start) ?? now.addingTimeInterval(86_400)
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        events = store.events(matching: predicate)
            .filter { $0.endDate > now }
            .sorted { $0.startDate < $1.startDate }
    }
}

// MARK: - File Shelf

@MainActor
final class ShelfStore: ObservableObject {
    @Published private(set) var items: [URL] = []
    private let key = "shelfItems"
    private let addedKey = "shelfAdded"
    /// kapan tiap file masuk shelf (path → detik sejak 1970), buat hapus otomatis
    private var added: [String: Double] = [:]
    private var cleanTimer: Timer?

    /// 0 = nggak pernah dihapus otomatis
    var autoClearHours = 0 {
        didSet { removeExpired() }
    }

    init() {
        let paths = UserDefaults.standard.stringArray(forKey: key) ?? []
        added = UserDefaults.standard.dictionary(forKey: addedKey) as? [String: Double] ?? [:]
        items = paths
            .map { ShelfStore.normalize(URL(fileURLWithPath: $0)) }
            .filter { !$0.path.hasPrefix("/.file/") && FileManager.default.fileExists(atPath: $0.path) }
        let now = Date().timeIntervalSince1970
        for url in items where added[url.path] == nil { added[url.path] = now }
        // Yang paling baru masuk di depan
        items.sort { (added[$0.path] ?? 0) > (added[$1.path] ?? 0) }
        save() // bersihin entri lama yang rusak

        cleanTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.removeExpired() }
        }
    }

    /// Finder kadang ngirim "file reference URL" (file:///.file/id=123.456) waktu drag & drop.
    /// Itu harus diubah dulu ke path asli, kalau nggak nama & ikon file-nya jadi aneh.
    nonisolated static func normalize(_ url: URL) -> URL {
        var u = url
        if let real = (url as NSURL).filePathURL {
            u = real
        }
        return u.standardizedFileURL
    }

    /// File baru (atau yang dimasukin lagi) selalu ditaruh paling depan
    func add(_ urls: [URL]) {
        let now = Date().timeIntervalSince1970
        var fresh: [URL] = []
        for url in urls where url.isFileURL {
            let u = ShelfStore.normalize(url)
            guard !u.path.hasPrefix("/.file/"),
                  FileManager.default.fileExists(atPath: u.path),
                  !fresh.contains(u) else { continue }
            fresh.append(u)
            added[u.path] = now
        }
        guard !fresh.isEmpty else { return }
        items = fresh + items.filter { !fresh.contains($0) }
        save()
    }

    func remove(_ url: URL) {
        items.removeAll { $0 == url }
        added[url.path] = nil
        save()
    }

    func clear() {
        items.removeAll()
        added.removeAll()
        save()
    }

    /// Buang file yang udah kelamaan di shelf (atau udah dihapus dari disk)
    private func removeExpired() {
        let now = Date().timeIntervalSince1970
        let limit = Double(autoClearHours) * 3600
        let before = items.count
        items.removeAll { url in
            if !FileManager.default.fileExists(atPath: url.path) { return true }
            guard autoClearHours > 0, let t = added[url.path] else { return false }
            return now - t > limit
        }
        if items.count != before { save() }
    }

    private func save() {
        let paths = Set(items.map(\.path))
        added = added.filter { paths.contains($0.key) }
        UserDefaults.standard.set(items.map(\.path), forKey: key)
        UserDefaults.standard.set(added, forKey: addedKey)
    }
}
