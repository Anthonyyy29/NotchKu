import AppKit
import AVFoundation
import EventKit
import IOKit.ps

// MARK: - Now Playing (Spotify & Apple Music lewat AppleScript)

@MainActor
final class NowPlayingManager: ObservableObject {
    enum Source: Equatable {
        case none, spotify, music

        var bundleID: String? {
            switch self {
            case .spotify: return "com.spotify.client"
            case .music: return "com.apple.Music"
            case .none: return nil
            }
        }
    }

    struct Snapshot {
        var source: Source
        var state: String
        var title: String
        var artist: String
        var artURL: String
        var duration: Double
        var position: Double
        var volume: Double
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

    var preference: AppSettings.MusicSource = .auto {
        didSet { if oldValue != preference { poll() } }
    }
    private var enabled = true
    private var positionDate = Date()
    private var artworkKey = ""
    private var timer: Timer?
    private var polling = false
    private let queue = DispatchQueue(label: "notchku.nowplaying")

    init() {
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
        command("playpause")
    }

    func nextTrack() { command("next track") }
    func previousTrack() { command("previous track") }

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
        command("set player position to \(Int(target.rounded()))")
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

    private func command(_ cmd: String, repoll: Bool = true) {
        guard let id = source.bundleID else { return }
        let script = "tell application id \"\(id)\" to \(cmd)"
        queue.async { [weak self] in
            _ = NowPlayingManager.runScript(script)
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
        if on { poll() } else { apply(nil) }
    }

    func poll() {
        guard enabled else { return }
        guard !polling else { return }
        let spotifyOn = preference != .music && NowPlayingManager.isRunning("com.spotify.client")
        let musicOn = preference != .spotify && NowPlayingManager.isRunning("com.apple.Music")
        guard spotifyOn || musicOn else {
            apply(nil)
            return
        }
        polling = true
        queue.async { [weak self] in
            var snaps: [Snapshot] = []
            if spotifyOn, let s = NowPlayingManager.fetch(.spotify) { snaps.append(s) }
            if musicOn, let s = NowPlayingManager.fetch(.music) { snaps.append(s) }
            let pick = snaps.first(where: { $0.state.contains("play") }) ?? snaps.first
            Task { @MainActor in
                guard let self else { return }
                self.polling = false
                self.apply(self.enabled ? pick : nil)
            }
        }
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
        let playing = s.state.contains("play")
        if isPlaying != playing { isPlaying = playing }
        if abs(duration - s.duration) > 0.5 { duration = s.duration }
        // jangan timpa slider yang lagi digeser user
        if Date().timeIntervalSince(volumeEditedAt) > 1.5, abs(volume - s.volume) >= 1 { volume = s.volume }
        if abs(currentPosition(at: Date()) - s.position) > 1.5 || !playing {
            position = s.position
            positionDate = Date()
        }

        let key = "\(s.source)|\(s.title)|\(s.artist)"
        if key != artworkKey {
            artworkKey = key
            artwork = nil
            loadArtwork(for: s, key: key)
        }
    }

    private func loadArtwork(for s: Snapshot, key: String) {
        if s.source == .spotify, !s.artURL.isEmpty, let url = URL(string: s.artURL) {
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
        }
    }

    // MARK: AppleScript helpers (jalan di background queue)

    nonisolated static func isRunning(_ bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    nonisolated static func runScript(_ source: String) -> NSAppleEventDescriptor? {
        guard let script = NSAppleScript(source: source) else { return nil }
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        return error == nil ? result : nil
    }

    nonisolated static func fetch(_ src: Source) -> Snapshot? {
        guard let id = src.bundleID else { return nil }
        let artPart = src == .spotify ? "(artwork url of t)" : "\"\""
        let script = """
        tell application id "\(id)"
            try
                set ps to (player state as string)
                if ps is "stopped" then return "stopped"
                set t to current track
                return ps & "~|~" & (name of t) & "~|~" & (artist of t) & "~|~" & \(artPart) & "~|~" & ((duration of t) as string) & "~|~" & ((player position) as string) & "~|~" & ((sound volume) as string)
            on error
                return "error"
            end try
        end tell
        """
        guard let out = runScript(script)?.stringValue else { return nil }
        let parts = out.components(separatedBy: "~|~")
        guard parts.count >= 6 else { return nil }
        var dur = number(parts[4])
        if src == .spotify { dur /= 1000 } // Spotify ngasih milidetik
        let vol = parts.count >= 7 ? number(parts[6]) : 50
        return Snapshot(source: src, state: parts[0], title: parts[1], artist: parts[2],
                        artURL: parts[3], duration: dur, position: number(parts[5]), volume: vol)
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

    func add(_ urls: [URL]) {
        let now = Date().timeIntervalSince1970
        for url in urls where url.isFileURL {
            let u = ShelfStore.normalize(url)
            guard !u.path.hasPrefix("/.file/"),
                  FileManager.default.fileExists(atPath: u.path) else { continue }
            if !items.contains(u) { items.append(u) }
            added[u.path] = now
        }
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

// MARK: - Camera (Mirror)

final class CameraManager: ObservableObject {
    enum Status { case idle, running, denied, noCamera }

    let session = AVCaptureSession()
    @Published var status: Status = .idle

    private let queue = DispatchQueue(label: "notchku.camera")
    private var configured = false

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            run()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] ok in
                DispatchQueue.main.async {
                    if ok { self?.run() } else { self?.status = .denied }
                }
            }
        default:
            status = .denied
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning { self.session.stopRunning() }
            DispatchQueue.main.async { if self.status == .running { self.status = .idle } }
        }
    }

    private func run() {
        queue.async { [weak self] in
            guard let self else { return }
            if !self.configured {
                self.session.beginConfiguration()
                self.session.sessionPreset = .high
                if let device = AVCaptureDevice.default(for: .video),
                   let input = try? AVCaptureDeviceInput(device: device),
                   self.session.canAddInput(input) {
                    self.session.addInput(input)
                    self.configured = true
                }
                self.session.commitConfiguration()
                if !self.configured {
                    DispatchQueue.main.async { self.status = .noCamera }
                    return
                }
            }
            if !self.session.isRunning { self.session.startRunning() }
            DispatchQueue.main.async { self.status = .running }
        }
    }
}
