import SwiftUI
import Combine

@MainActor
final class NotchViewModel: ObservableObject {
    enum Tab: String, CaseIterable {
        case home, shelf, clipboard, reminders, downloader, mirror, vault, pet

        var icon: String {
            switch self {
            case .home: return "house.fill"
            case .shelf: return "tray.full.fill"
            case .clipboard: return "doc.on.clipboard.fill"
            case .reminders: return "checklist"
            case .downloader: return "arrow.down.circle.fill"
            case .mirror: return "camera.fill"
            case .vault: return "lock.fill"
            case .pet: return "pawprint.fill"
            }
        }

        var title: String {
            switch self {
            case .home: return "Home"
            case .shelf: return "Shelf"
            case .clipboard: return "Clipboard"
            case .reminders: return "Reminder"
            case .downloader: return "Download"
            case .mirror: return "Mirror"
            case .vault: return "Vault"
            case .pet: return "Pet"
            }
        }
    }

    enum Activity: Equatable {
        case none, music, charging, downloading, file, recording
    }

    /// File yang barusan masuk (screenshot / download) — tampil sebentar waktu notch nutup
    struct FileFlash: Equatable {
        enum Kind { case screenshot, download, capture }
        let url: URL
        let kind: Kind
    }

    @Published var isExpanded = false
    @Published var tab: Tab = .home
    @Published var isDropTargeted = false
    @Published var notchSize = CGSize(width: 190, height: 32)
    /// false di Mac Intel / layar eksternal (nggak ada notch fisik)
    @Published var hasHardwareNotch = true
    @Published private(set) var showCharging = false
    @Published private(set) var fileFlash: FileFlash?

    /// Notch dibuka lewat shortcut keyboard → tetap kebuka walau kursor jauh,
    /// sampai shortcut ditekan lagi / Esc / klik di luar / kursor masuk lalu keluar
    @Published var openedByShortcut = false
    /// Naik tiap kali shortcut ditekan → kolom cari clipboard minta fokus
    @Published private(set) var focusSearchToken = 0

    /// Ukuran window panel (cukup buat ukuran notch paling besar)
    static let maxExpandedSize = AppSettings.NotchSize.large.size

    let settings: AppSettings
    let nowPlaying: NowPlayingManager
    let lyrics: LyricsManager
    let battery: BatteryManager
    let calendar: CalendarManager
    let reminders: RemindersManager
    let shelf: ShelfStore
    let camera: CameraManager
    let clipboard: ClipboardManager
    let screenshots: ScreenshotWatcher
    let downloads: DownloadsWatcher
    let downloader: DownloaderManager
    let vault = VaultStore()
    let pet = PetManager()

    var openSettings: (() -> Void)?

    private var cancellables = Set<AnyCancellable>()
    private var chargingTask: Task<Void, Never>?
    private var fileFlashTask: Task<Void, Never>?

    init(settings: AppSettings) {
        self.settings = settings
        nowPlaying = NowPlayingManager()
        lyrics = LyricsManager()
        battery = BatteryManager()
        calendar = CalendarManager()
        reminders = RemindersManager()
        shelf = ShelfStore()
        camera = CameraManager()
        clipboard = ClipboardManager()
        screenshots = ScreenshotWatcher()
        downloads = DownloadsWatcher()
        downloader = DownloaderManager()

        nowPlaying.$isPlaying
            .removeDuplicates()
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        // Lirik: cari ulang tiap lagu ganti (ditunda dikit biar judul/artis/durasi udah lengkap)
        Publishers.CombineLatest3(nowPlaying.$title, nowPlaying.$artist, settings.$showLyrics)
            .debounce(for: .milliseconds(600), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.updateLyrics() }
            .store(in: &cancellables)

        lyrics.$state
            .removeDuplicates()
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        // Tiap baris lirik ganti → lebar pulau ikut berubah
        Publishers.CombineLatest(lyrics.$leftText, lyrics.$rightText)
            .removeDuplicates { $0 == $1 }
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        lyrics.positionProvider = { [weak self] in
            self?.nowPlaying.currentPosition(at: Date()) ?? 0
        }

        settings.$lyricsLayout
            .sink { [weak self] layout in self?.lyrics.splitLayout = (layout != "left") }
            .store(in: &cancellables)

        camera.$isRecording
            .removeDuplicates()
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        settings.$mirrorFlip
            .sink { [weak self] on in self?.camera.mirrored = on }
            .store(in: &cancellables)

        // Foto / video / GIF dari Mirror → masuk Shelf + notif kecil di notch
        camera.onSaved = { [weak self] url in
            guard let self else { return }
            if self.settings.showShelf { self.shelf.add([url]) }
            self.flashFile(url, kind: .capture)
        }

        settings.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        settings.$showNowPlaying
            .sink { [weak self] on in self?.nowPlaying.setEnabled(on) }
            .store(in: &cancellables)

        settings.$musicSource
            .sink { [weak self] src in self?.nowPlaying.preference = src }
            .store(in: &cancellables)

        settings.$showCalendar
            .sink { [weak self] on in if on { self?.calendar.activate() } }
            .store(in: &cancellables)

        Publishers.CombineLatest(settings.$showReminders, settings.$showRemindersTab)
            .sink { [weak self] inHome, tab in if inHome || tab { self?.reminders.activate() } }
            .store(in: &cancellables)

        // Notch nutup → Vault kekunci lagi
        $isExpanded
            .filter { !$0 }
            .sink { [weak self] _ in self?.vault.lock() }
            .store(in: &cancellables)

        settings.$showVault
            .sink { [weak self] on in on ? self?.vault.activate() : self?.vault.lock() }
            .store(in: &cancellables)

        pet.$isDragging
            .removeDuplicates()
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        settings.$petStaysHome
            .sink { [weak self] on in self?.pet.staysHome = on }
            .store(in: &cancellables)

        settings.$petUsesModel
            .sink { [weak self] on in self?.pet.usesModel = on }
            .store(in: &cancellables)

        settings.$petHaptics
            .sink { [weak self] on in self?.pet.haptics.isOn = on }
            .store(in: &cancellables)

        settings.$showPet
            .sink { [weak self] on in self?.pet.setEnabled(on) }
            .store(in: &cancellables)

        settings.$showClipboard
            .sink { [weak self] on in self?.clipboard.enabled = on }
            .store(in: &cancellables)

        settings.$clipboardLimit
            .sink { [weak self] limit in self?.clipboard.maxItems = limit }
            .store(in: &cancellables)

        Publishers.CombineLatest(settings.$screenshotToShelf, settings.$showShelf)
            .sink { [weak self] toShelf, shelfOn in self?.screenshots.setEnabled(toShelf && shelfOn) }
            .store(in: &cancellables)

        screenshots.onNewScreenshot = { [weak self] url in
            guard let self else { return }
            self.shelf.add([url])
            self.flashFile(url, kind: .screenshot)
        }

        Publishers.CombineLatest3(settings.$downloadNotify, settings.$downloadToShelf, settings.$showShelf)
            .sink { [weak self] notify, toShelf, shelfOn in
                self?.downloads.setEnabled(notify || (toShelf && shelfOn))
            }
            .store(in: &cancellables)

        downloads.onNewFile = { [weak self] url in
            guard let self else { return }
            if self.settings.downloadToShelf && self.settings.showShelf { self.shelf.add([url]) }
            if self.settings.downloadNotify { self.flashFile(url, kind: .download) }
        }

        settings.$shelfAutoClearHours
            .sink { [weak self] hours in self?.shelf.autoClearHours = hours }
            .store(in: &cancellables)

        battery.onPlugChange = { [weak self] plugged in
            guard let self, plugged, self.settings.chargingActivity else { return }
            self.flashCharging()
        }

        downloader.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        settings.$downloaderDefaultYouTubeFormat
            .sink { [weak self] raw in
                self?.downloader.selectedYouTubeFormat = YouTubeFormat(rawValue: raw) ?? .video
            }
            .store(in: &cancellables)

        settings.$downloaderCookiesPath
            .sink { [weak self] path in self?.downloader.cookiesPath = path }
            .store(in: &cancellables)

        downloader.onWillPlaceFile = { [weak self] name in
            self?.downloads.ignore(name)
        }

        downloader.onCompleted = { [weak self] urls in
            guard let self else { return }
            if self.settings.showShelf { self.shelf.add(urls) }
            if self.settings.downloadNotify, let first = urls.first {
                self.flashFile(first, kind: .download)
            }
        }
    }

    var expandedSize: CGSize { settings.notchSize.size }

    /// Tahan notch tetap kebuka hanya saat sedang di tab Download & sedang mengetik atau konfirmasi playlist
    nonisolated static func shouldHoldOpenForDownloader(tab: Tab, isConfirming: Bool, isEditingInput: Bool) -> Bool {
        tab == .downloader && (isConfirming || isEditingInput)
    }

    var shouldHoldOpenForDownloader: Bool {
        Self.shouldHoldOpenForDownloader(
            tab: tab,
            isConfirming: downloader.isConfirming,
            isEditingInput: downloader.isEditingInput
        )
    }

    var visibleTabs: [Tab] {
        var tabs: [Tab] = []
        if settings.showNowPlaying || settings.showCalendar || settings.showReminders { tabs.append(.home) }
        if settings.showShelf { tabs.append(.shelf) }
        if settings.showClipboard { tabs.append(.clipboard) }
        if settings.showRemindersTab { tabs.append(.reminders) }
        if settings.showDownloader { tabs.append(.downloader) }
        if settings.showMirror { tabs.append(.mirror) }
        if settings.showVault { tabs.append(.vault) }
        if settings.showPet { tabs.append(.pet) }
        return tabs
    }

    /// Aktivitas kecil yang tampil waktu notch nutup (ala Dynamic Island)
    var activity: Activity {
        if camera.isRecording { return .recording }
        if showCharging && settings.chargingActivity { return .charging }
        if downloader.isActive { return .downloading }
        if fileFlash != nil { return .file }
        if settings.musicActivity && settings.showNowPlaying && nowPlaying.isPlaying { return .music }
        return .none
    }

    /// Di layar tanpa notch, "pulau" hitam disembunyiin kalau lagi nggak ada aktivitas
    var hideIdleIsland: Bool {
        Self.hidesIsland(idle: !hasHardwareNotch && settings.hideIdleIsland && !isExpanded && activity == .none,
                         dragging: pet.isDragging)
    }

    /// Kucing / bola lagi diseret → pulaunya harus kelihatan, itu pintu rumahnya
    nonisolated static func hidesIsland(idle: Bool, dragging: Bool) -> Bool {
        idle && !dragging
    }

    /// Lirik lagu yang lagi main udah ketemu & fiturnya nyala
    var lyricsReady: Bool {
        settings.showLyrics && settings.showNowPlaying && lyrics.state == .synced
    }

    /// Lirik tampil di dalam pulau, di kiri notch (waktu notch nutup & musik main)
    var showLyricsInIsland: Bool {
        !isExpanded && activity == .music && lyricsReady
    }

    /// Seberapa jauh pulau melebar ke kiri & kanan dari notch waktu nutup
    var closedInsets: (left: CGFloat, right: CGFloat) {
        Self.insetsWithDoor(activityInsets, open: pet.isDragging)
    }

    /// Kucing / bola lagi diseret → notch melebar dikit kayak pintu
    nonisolated static func insetsWithDoor(_ i: (left: CGFloat, right: CGFloat), open: Bool) -> (left: CGFloat, right: CGFloat) {
        open ? (max(34, i.left), max(34, i.right)) : i
    }

    private var activityInsets: (left: CGFloat, right: CGFloat) {
        switch activity {
        case .none: return (0, 0)
        case .music where lyricsReady: return lyrics.islandInsets
        default: return (42, 42)
        }
    }

    /// Pulau yang melebar nggak simetris (lirik di kiri) → titik tengahnya geser
    var closedOffsetX: CGFloat {
        let i = closedInsets
        return (i.right - i.left) / 2
    }

    private func updateLyrics() {
        guard settings.showLyrics, settings.showNowPlaying else {
            lyrics.clear()
            return
        }
        lyrics.load(title: nowPlaying.title, artist: nowPlaying.artist, duration: nowPlaying.duration)
    }

    var closedBodySize: CGSize {
        let i = closedInsets
        return CGSize(width: notchSize.width + i.left + i.right, height: notchSize.height)
    }

    /// Isi notch (tab, musik, dll). Dipisah dari `isExpanded` biar animasinya bertahap:
    /// buka  = notch melebar dulu → isi muncul
    /// tutup = isi hilang dulu → notch mengecil
    @Published private(set) var showContent = false
    /// Isi tetap "terpasang" sampai animasi nutup beres, biar nggak hilang mendadak
    @Published private(set) var contentMounted = false
    private(set) var isCollapsing = false
    private var phaseTask: Task<Void, Never>?

    // Kurva animasi — buka sedikit memantul, nutup mulus tanpa pantulan
    static let openSpring = Animation.spring(response: 0.4, dampingFraction: 0.76)
    static let closeSpring = Animation.spring(response: 0.34, dampingFraction: 1.0)
    static let contentIn = Animation.spring(response: 0.36, dampingFraction: 0.9)
    static let contentOut = Animation.easeOut(duration: 0.14)

    func setExpanded(_ value: Bool) {
        if value {
            if isExpanded && !isCollapsing { return }
            phaseTask?.cancel()
            isCollapsing = false

            if !isExpanded {
                if settings.defaultTab != .last, let t = Tab(rawValue: settings.defaultTab.rawValue) {
                    tab = t
                }
                if !visibleTabs.contains(tab), let first = visibleTabs.first {
                    tab = first
                }
                if settings.haptics {
                    NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
                }
                contentMounted = true
                withAnimation(Self.openSpring) { isExpanded = true }
            }

            phaseTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 40_000_000)
                guard let self, !Task.isCancelled else { return }
                withAnimation(Self.contentIn) { self.showContent = true }
            }
        } else {
            guard isExpanded, !isCollapsing else { return }
            isCollapsing = true
            openedByShortcut = false
            phaseTask?.cancel()

            // 1) isi mulai fade + blur
            withAnimation(Self.contentOut) { showContent = false }

            phaseTask = Task { [weak self] in
                // 2) notch mulai mengecil sedikit setelahnya (overlap, biar nyambung)
                try? await Task.sleep(nanoseconds: 50_000_000)
                guard let self, !Task.isCancelled else { return }
                self.isCollapsing = false
                withAnimation(Self.closeSpring) { self.isExpanded = false }

                // 3) setelah animasi beres, copot isinya
                try? await Task.sleep(nanoseconds: 450_000_000)
                guard !Task.isCancelled, !self.isExpanded else { return }
                self.contentMounted = false
            }
        }
    }

    /// Shortcut keyboard ditekan: buka tab Clipboard (atau tutup kalau lagi kebuka)
    /// - returns: true kalau notch jadi kebuka
    @discardableResult
    func toggleClipboardFromShortcut() -> Bool {
        guard settings.showClipboard else { return false }
        if isExpanded && !isCollapsing && tab == .clipboard {
            setExpanded(false)
            return false
        }
        openedByShortcut = true
        setExpanded(true)
        tab = .clipboard
        focusSearchToken += 1
        return true
    }

    func flashFile(_ url: URL, kind: FileFlash.Kind) {
        fileFlashTask?.cancel()
        withAnimation(.spring(response: 0.4, dampingFraction: 0.75)) { fileFlash = FileFlash(url: url, kind: kind) }
        fileFlashTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.4, dampingFraction: 0.75)) { self?.fileFlash = nil }
        }
    }

    func flashCharging() {
        chargingTask?.cancel()
        withAnimation(.spring(response: 0.4, dampingFraction: 0.75)) { showCharging = true }
        chargingTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.4, dampingFraction: 0.75)) { self?.showCharging = false }
        }
    }
}
