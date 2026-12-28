import SwiftUI
import AppKit
import ServiceManagement
import UniformTypeIdentifiers

// MARK: - Model pengaturan (disimpen di UserDefaults)

@MainActor
final class AppSettings: ObservableObject {
    /// "NotchKu 1.3.0", nomornya dari Info.plist
    nonisolated static let appTitle = "NotchKu \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")"

    enum NotchSize: String, CaseIterable, Identifiable {
        case small, medium, large
        var id: String { rawValue }
        var label: String {
            switch self {
            case .small: return "Kecil"
            case .medium: return "Sedang"
            case .large: return "Besar"
            }
        }
        /// Ukuran-ukuran isi Home, disesuaiin sama lebar notch biar nggak kepotong
        struct HomeMetrics {
            let artwork: CGFloat
            let calendarWidth: CGFloat
            let clockFont: CGFloat
            let controlSpacing: CGFloat
            let cardSpacing: CGFloat
            let agendaItems: Int
            let showMoreLabel: Bool
        }

        var home: HomeMetrics {
            switch self {
            case .small:  return HomeMetrics(artwork: 78, calendarWidth: 140, clockFont: 24, controlSpacing: 6, cardSpacing: 12, agendaItems: 2, showMoreLabel: false)
            case .medium: return HomeMetrics(artwork: 96, calendarWidth: 170, clockFont: 28, controlSpacing: 12, cardSpacing: 16, agendaItems: 2, showMoreLabel: true)
            case .large:  return HomeMetrics(artwork: 104, calendarWidth: 190, clockFont: 30, controlSpacing: 14, cardSpacing: 18, agendaItems: 3, showMoreLabel: true)
            }
        }

        var size: CGSize {
            switch self {
            case .small: return CGSize(width: 560, height: 180)
            case .medium: return CGSize(width: 620, height: 196)
            case .large: return CGSize(width: 700, height: 220)
            }
        }
    }

    enum DefaultTab: String, CaseIterable, Identifiable {
        case last, home, shelf, clipboard, reminders, downloader, mirror
        var id: String { rawValue }
        var label: String {
            switch self {
            case .last: return "Terakhir dibuka"
            case .home: return "Home"
            case .shelf: return "Shelf"
            case .clipboard: return "Clipboard"
            case .reminders: return "Reminder"
            case .downloader: return "Download"
            case .mirror: return "Mirror"
            }
        }
    }

    enum MusicSource: String, CaseIterable, Identifiable {
        case auto, spotify, music, browser
        var id: String { rawValue }
        var label: String {
            switch self {
            case .auto: return "Otomatis"
            case .spotify: return "Spotify aja"
            case .music: return "Apple Music aja"
            case .browser: return "YouTube Music aja"
            }
        }
    }

    private let d = UserDefaults.standard

    // Fitur
    @Published var showNowPlaying: Bool { didSet { d.set(showNowPlaying, forKey: "showNowPlaying") } }
    @Published var showCalendar: Bool { didSet { d.set(showCalendar, forKey: "showCalendar") } }
    @Published var showShelf: Bool { didSet { d.set(showShelf, forKey: "showShelf") } }
    @Published var showMirror: Bool { didSet { d.set(showMirror, forKey: "showMirror") } }
    @Published var showVault: Bool { didSet { d.set(showVault, forKey: "showVault") } }
    @Published var showPet: Bool { didSet { d.set(showPet, forKey: "showPet") } }
    @Published var petStaysHome: Bool { didSet { d.set(petStaysHome, forKey: "petStaysHome") } }
    @Published var petUsesModel: Bool { didSet { d.set(petUsesModel, forKey: "petUsesModel") } }
    @Published var petHaptics: Bool { didSet { d.set(petHaptics, forKey: "petHaptics") } }
    @Published var showDownloader: Bool { didSet { d.set(showDownloader, forKey: "showDownloader") } }
    @Published var downloaderDefaultYouTubeFormat: String { didSet { d.set(downloaderDefaultYouTubeFormat, forKey: "downloaderDefaultYouTubeFormat") } }
    @Published var downloaderCookiesPath: String { didSet { d.set(downloaderCookiesPath, forKey: "downloaderCookiesPath") } }
    @Published var showClipboard: Bool { didSet { d.set(showClipboard, forKey: "showClipboard") } }
    /// Reminder digabung sama acara kalender di Home
    @Published var showReminders: Bool { didSet { d.set(showReminders, forKey: "showReminders") } }
    /// Tab Reminder sendiri (lengkap + bisa nambah reminder)
    @Published var showRemindersTab: Bool { didSet { d.set(showRemindersTab, forKey: "showRemindersTab") } }
    /// Jumlah maksimal riwayat clipboard (5–50)
    @Published var clipboardLimit: Int { didSet { d.set(clipboardLimit, forKey: "clipboardLimit") } }
    @Published var screenshotToShelf: Bool { didSet { d.set(screenshotToShelf, forKey: "screenshotToShelf") } }
    /// HotKey.Combo rawValue: off | cmdShiftV | optCmdV | ctrlCmdV
    @Published var clipboardHotkey: String { didSet { d.set(clipboardHotkey, forKey: "clipboardHotkey") } }
    @Published var downloadNotify: Bool { didSet { d.set(downloadNotify, forKey: "downloadNotify") } }
    @Published var downloadToShelf: Bool { didSet { d.set(downloadToShelf, forKey: "downloadToShelf") } }
    /// 0 = nggak pernah
    @Published var shelfAutoClearHours: Int { didSet { d.set(shelfAutoClearHours, forKey: "shelfAutoClearHours") } }

    // Live activity (waktu notch nutup)
    @Published var musicActivity: Bool { didSet { d.set(musicActivity, forKey: "musicActivity") } }
    @Published var chargingActivity: Bool { didSet { d.set(chargingActivity, forKey: "chargingActivity") } }

    // Tampilan & perilaku
    @Published var notchSize: NotchSize { didSet { d.set(notchSize.rawValue, forKey: "notchSize") } }
    @Published var defaultTab: DefaultTab { didSet { d.set(defaultTab.rawValue, forKey: "defaultTab") } }
    @Published var hoverDelay: Double { didSet { d.set(hoverDelay, forKey: "hoverDelay") } }
    @Published var collapseDelay: Double { didSet { d.set(collapseDelay, forKey: "collapseDelay") } }
    @Published var showShadow: Bool { didSet { d.set(showShadow, forKey: "showShadow") } }
    @Published var showBatteryPercent: Bool { didSet { d.set(showBatteryPercent, forKey: "showBatteryPercent") } }
    @Published var haptics: Bool { didSet { d.set(haptics, forKey: "haptics") } }
    /// Pindah tab cukup di-hover (tanpa klik)
    @Published var hoverSwitchTabs: Bool { didSet { d.set(hoverSwitchTabs, forKey: "hoverSwitchTabs") } }
    @Published var tabHoverDelay: Double { didSet { d.set(tabHoverDelay, forKey: "tabHoverDelay") } }
    @Published var hideIdleIsland: Bool { didSet { d.set(hideIdleIsland, forKey: "hideIdleIsland") } }

    // Musik & Mirror
    @Published var musicSource: MusicSource { didSet { d.set(musicSource.rawValue, forKey: "musicSource") } }
    /// Lirik berjalan di bawah notch (dari LRCLIB)
    @Published var showLyrics: Bool { didSet { d.set(showLyrics, forKey: "showLyrics") } }
    /// "split" = dibelah kiri + kanan notch, "left" = kiri aja
    @Published var lyricsLayout: String { didSet { d.set(lyricsLayout, forKey: "lyricsLayout") } }
    @Published var mirrorFlip: Bool { didSet { d.set(mirrorFlip, forKey: "mirrorFlip") } }

    init() {
        func bool(_ key: String, _ def: Bool) -> Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? def }
        func double(_ key: String, _ def: Double) -> Double { UserDefaults.standard.object(forKey: key) as? Double ?? def }
        func string(_ key: String) -> String { UserDefaults.standard.string(forKey: key) ?? "" }

        showNowPlaying = bool("showNowPlaying", true)
        showCalendar = bool("showCalendar", true)
        showShelf = bool("showShelf", true)
        showMirror = bool("showMirror", true)
        showVault = bool("showVault", false)
        showPet = bool("showPet", false)
        petStaysHome = bool("petStaysHome", false)
        petUsesModel = bool("petUsesModel", true)
        petHaptics = bool("petHaptics", true)
        showDownloader = bool("showDownloader", true)
        let savedYTFormat = string("downloaderDefaultYouTubeFormat")
        downloaderDefaultYouTubeFormat = savedYTFormat == "audio" ? "audio" : "video"
        downloaderCookiesPath = string("downloaderCookiesPath")
        showClipboard = bool("showClipboard", true)
        showReminders = bool("showReminders", true)
        showRemindersTab = bool("showRemindersTab", false)
        let savedLimit = UserDefaults.standard.object(forKey: "clipboardLimit") as? Int ?? 10
        clipboardLimit = min(max(savedLimit, 5), 50)
        screenshotToShelf = bool("screenshotToShelf", true)
        clipboardHotkey = UserDefaults.standard.string(forKey: "clipboardHotkey") ?? HotKey.Combo.cmdShiftV.rawValue
        downloadNotify = bool("downloadNotify", true)
        downloadToShelf = bool("downloadToShelf", true)
        shelfAutoClearHours = UserDefaults.standard.object(forKey: "shelfAutoClearHours") as? Int ?? 0
        musicActivity = bool("musicActivity", true)
        chargingActivity = bool("chargingActivity", true)
        notchSize = NotchSize(rawValue: string("notchSize")) ?? .medium
        defaultTab = DefaultTab(rawValue: string("defaultTab")) ?? .last
        hoverDelay = double("hoverDelay", 0.1)
        collapseDelay = double("collapseDelay", 0.3)
        showShadow = bool("showShadow", true)
        showBatteryPercent = bool("showBatteryPercent", true)
        haptics = bool("haptics", false)
        hoverSwitchTabs = bool("hoverSwitchTabs", true)
        tabHoverDelay = double("tabHoverDelay", 0.12)
        hideIdleIsland = bool("hideIdleIsland", true)
        musicSource = MusicSource(rawValue: string("musicSource")) ?? .auto
        showLyrics = bool("showLyrics", true)
        lyricsLayout = string("lyricsLayout").isEmpty ? "split" : string("lyricsLayout")
        mirrorFlip = bool("mirrorFlip", true)
    }

    func resetToDefaults() {
        showNowPlaying = true
        showCalendar = true
        showShelf = true
        showMirror = true
        showVault = false
        showPet = false
        petStaysHome = false
        petUsesModel = true
        petHaptics = true
        showDownloader = true
        downloaderDefaultYouTubeFormat = "video"
        downloaderCookiesPath = ""
        showClipboard = true
        showReminders = true
        showRemindersTab = false
        clipboardLimit = 10
        screenshotToShelf = true
        clipboardHotkey = HotKey.Combo.cmdShiftV.rawValue
        downloadNotify = true
        downloadToShelf = true
        shelfAutoClearHours = 0
        musicActivity = true
        chargingActivity = true
        notchSize = .medium
        defaultTab = .last
        hoverDelay = 0.1
        collapseDelay = 0.3
        showShadow = true
        showBatteryPercent = true
        haptics = false
        hoverSwitchTabs = true
        tabHoverDelay = 0.12
        hideIdleIsland = true
        musicSource = .auto
        showLyrics = true
        lyricsLayout = "split"
        mirrorFlip = true
    }
}

// MARK: - Jendela Pengaturan

@MainActor
final class SettingsWindowController {
    private let settings: AppSettings
    var pet: PetManager?
    private var window: NSWindow?

    init(settings: AppSettings) {
        self.settings = settings
    }

    func show() {
        if window == nil {
            let host = NSHostingController(rootView: SettingsView(pet: pet).environmentObject(settings))
            let w = NSWindow(contentViewController: host)
            w.title = "Pengaturan NotchKu"
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.setContentSize(NSSize(width: 500, height: 720))
            w.center()
            window = w
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
    let pet: PetManager?
    @EnvironmentObject var s: AppSettings
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        Form {
            Section("Umum") {
                Toggle("Buka NotchKu saat login", isOn: Binding(
                    get: { launchAtLogin },
                    set: { setLaunchAtLogin($0) }
                ))
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.red)
                }
                Picker("Tab pas notch dibuka", selection: $s.defaultTab) {
                    ForEach(AppSettings.DefaultTab.allCases) { Text($0.label).tag($0) }
                }
            }

            Section("Fitur") {
                Toggle("Now Playing (musik)", isOn: $s.showNowPlaying)
                Toggle("Acara Kalender di Home", isOn: $s.showCalendar)
                Toggle("Reminder di Home", isOn: $s.showReminders)
                Toggle("Tab Reminder sendiri", isOn: $s.showRemindersTab)
                Toggle("File Shelf", isOn: $s.showShelf)
                Toggle("Riwayat Clipboard", isOn: $s.showClipboard)
                Toggle("Media Downloader", isOn: $s.showDownloader)
                Toggle("Mirror (kamera)", isOn: $s.showMirror)
                Toggle("Vault", isOn: $s.showVault)
                Text("Foto disembunyikan dan dikunci Touch ID di NotchKu, tapi file-nya tidak dienkripsi.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            if let pet { PetSettingsSection(pet: pet) }

            Section {
                Stepper(value: $s.clipboardLimit, in: 5...50, step: 5) {
                    LabeledContent("Simpan maksimal", value: "\(s.clipboardLimit) item")
                }
                Picker("Shortcut buka Clipboard", selection: $s.clipboardHotkey) {
                    ForEach(HotKey.Combo.allCases) { Text($0.label).tag($0.rawValue) }
                }
            } header: {
                Text("Clipboard")
            } footer: {
                Text("Item yang di-pin nggak dihitung & tetap disimpen walau app ditutup. ⇧⌘V juga dipakai sebagian app buat \"Paste tanpa format\" — ganti shortcut-nya kalau bentrok.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .disabled(!s.showClipboard)

            Section("Shelf & Download") {
                Toggle("Screenshot otomatis masuk Shelf", isOn: $s.screenshotToShelf)
                    .disabled(!s.showShelf)
                Toggle("Notif di notch waktu download selesai", isOn: $s.downloadNotify)
                Toggle("File download otomatis masuk Shelf", isOn: $s.downloadToShelf)
                    .disabled(!s.showShelf)
                Picker("Hapus otomatis file di Shelf", selection: $s.shelfAutoClearHours) {
                    Text("Nggak pernah").tag(0)
                    Text("Setelah 1 jam").tag(1)
                    Text("Setelah 3 jam").tag(3)
                    Text("Setelah 6 jam").tag(6)
                    Text("Setelah 12 jam").tag(12)
                    Text("Setelah 24 jam").tag(24)
                }
                .disabled(!s.showShelf)
            }

            Section {
                Toggle("Cover + equalizer waktu musik main", isOn: $s.musicActivity)
                    .disabled(!s.showNowPlaying)
                Toggle("Animasi waktu colok charger", isOn: $s.chargingActivity)
            } header: {
                Text("Waktu notch nutup")
            }

            Section("Tampilan") {
                Picker("Ukuran notch melebar", selection: $s.notchSize) {
                    ForEach(AppSettings.NotchSize.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle("Bayangan di bawah notch", isOn: $s.showShadow)
                Toggle("Tampilin persen baterai", isOn: $s.showBatteryPercent)
                Toggle("Sembunyiin pulau waktu idle (Mac tanpa notch)", isOn: $s.hideIdleIsland)
            }

            Section("Perilaku") {
                LabeledContent("Jeda sebelum melebar") {
                    HStack {
                        Slider(value: $s.hoverDelay, in: 0...1, step: 0.05)
                        Text(String(format: "%.2f s", s.hoverDelay))
                            .monospacedDigit()
                            .frame(width: 52, alignment: .trailing)
                    }
                }
                LabeledContent("Jeda sebelum nutup") {
                    HStack {
                        Slider(value: $s.collapseDelay, in: 0.1...2, step: 0.05)
                        Text(String(format: "%.2f s", s.collapseDelay))
                            .monospacedDigit()
                            .frame(width: 52, alignment: .trailing)
                    }
                }
                Toggle("Pindah tab cukup di-hover", isOn: $s.hoverSwitchTabs)
                if s.hoverSwitchTabs {
                    LabeledContent("Jeda hover tab") {
                        HStack {
                            Slider(value: $s.tabHoverDelay, in: 0...0.5, step: 0.02)
                            Text(String(format: "%.2f s", s.tabHoverDelay))
                                .monospacedDigit()
                                .frame(width: 52, alignment: .trailing)
                        }
                    }
                }
                Toggle("Getaran trackpad waktu melebar", isOn: $s.haptics)
            }

            Section {
                Picker("Sumber musik", selection: $s.musicSource) {
                    ForEach(AppSettings.MusicSource.allCases) { Text($0.label).tag($0) }
                }
                Toggle("Lirik berjalan di samping notch", isOn: $s.showLyrics)
                Picker("Posisi lirik", selection: $s.lyricsLayout) {
                    Text("Kiri + kanan notch").tag("split")
                    Text("Kiri aja").tag("left")
                }
                .disabled(!s.showLyrics)
            } header: {
                Text("Musik")
            } footer: {
                Text("Lirik diambil dari LRCLIB (database lirik komunitas), bukan dari Spotify. Nggak semua lagu ada, dan cuma lirik yang punya timing per baris yang ditampilin.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .disabled(!s.showNowPlaying)

            Section {
                Picker("Format default YouTube", selection: $s.downloaderDefaultYouTubeFormat) {
                    Text("Video (MP4)").tag("video")
                    Text("Audio (MP3)").tag("audio")
                }
                LabeledContent("Cookies Instagram (opsional)") {
                    HStack(spacing: 8) {
                        Text(s.downloaderCookiesPath.isEmpty
                             ? "Tidak dipakai"
                             : URL(fileURLWithPath: s.downloaderCookiesPath).lastPathComponent)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Button("Pilih…") { pickCookiesFile() }
                        if !s.downloaderCookiesPath.isEmpty {
                            Button("Hapus") { s.downloaderCookiesPath = "" }
                        }
                    }
                }
            } header: {
                Text("Media Downloader")
            } footer: {
                let t = ToolLocator.resolve()
                let status = [
                    "yt-dlp \(t.ytDlp != nil ? "✓" : "✕")",
                    "gallery-dl \(t.galleryDl != nil ? "✓" : "✕")",
                    "ffmpeg \(t.ffmpeg != nil ? "✓" : "✕")",
                ].joined(separator: " · ")
                Text("File cookies.txt cuma perlu kalau mau unduh postingan Instagram yang wajib login (ekspor dari browser). Tool terdeteksi: \(status).")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .disabled(!s.showDownloader)

            Section("Mirror") {
                Toggle("Balik gambar kayak cermin", isOn: $s.mirrorFlip)
                    .disabled(!s.showMirror)
            }

            Section {
                HStack {
                    Button("Reset ke default") { s.resetToDefaults() }
                    Spacer()
                    Button("Keluar NotchKu") { NSApp.terminate(nil) }
                }
            } footer: {
                Text(AppSettings.appTitle).font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 500, height: 720)
    }

    private func pickCookiesFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.plainText]
        panel.message = "Pilih file cookies.txt yang diekspor dari browser"
        if panel.runModal() == .OK, let url = panel.url {
            s.downloaderCookiesPath = url.path
        }
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch {
            loginError = "Gagal: \(error.localizedDescription)"
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}
