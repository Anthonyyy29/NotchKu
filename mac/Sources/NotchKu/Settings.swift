import SwiftUI
import AppKit
import ServiceManagement

// MARK: - Model pengaturan (disimpen di UserDefaults)

@MainActor
final class AppSettings: ObservableObject {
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
        var size: CGSize {
            switch self {
            case .small: return CGSize(width: 560, height: 180)
            case .medium: return CGSize(width: 620, height: 196)
            case .large: return CGSize(width: 700, height: 220)
            }
        }
    }

    enum DefaultTab: String, CaseIterable, Identifiable {
        case last, home, shelf, clipboard, mirror
        var id: String { rawValue }
        var label: String {
            switch self {
            case .last: return "Terakhir dibuka"
            case .home: return "Home"
            case .shelf: return "Shelf"
            case .clipboard: return "Clipboard"
            case .mirror: return "Mirror"
            }
        }
    }

    enum MusicSource: String, CaseIterable, Identifiable {
        case auto, spotify, music
        var id: String { rawValue }
        var label: String {
            switch self {
            case .auto: return "Otomatis"
            case .spotify: return "Spotify aja"
            case .music: return "Apple Music aja"
            }
        }
    }

    private let d = UserDefaults.standard

    // Fitur
    @Published var showNowPlaying: Bool { didSet { d.set(showNowPlaying, forKey: "showNowPlaying") } }
    @Published var showCalendar: Bool { didSet { d.set(showCalendar, forKey: "showCalendar") } }
    @Published var showShelf: Bool { didSet { d.set(showShelf, forKey: "showShelf") } }
    @Published var showMirror: Bool { didSet { d.set(showMirror, forKey: "showMirror") } }
    @Published var showClipboard: Bool { didSet { d.set(showClipboard, forKey: "showClipboard") } }
    /// Jumlah maksimal riwayat clipboard (5–50)
    @Published var clipboardLimit: Int { didSet { d.set(clipboardLimit, forKey: "clipboardLimit") } }
    @Published var screenshotToShelf: Bool { didSet { d.set(screenshotToShelf, forKey: "screenshotToShelf") } }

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
    @Published var hideIdleIsland: Bool { didSet { d.set(hideIdleIsland, forKey: "hideIdleIsland") } }

    // Musik & Mirror
    @Published var musicSource: MusicSource { didSet { d.set(musicSource.rawValue, forKey: "musicSource") } }
    @Published var mirrorFlip: Bool { didSet { d.set(mirrorFlip, forKey: "mirrorFlip") } }

    init() {
        func bool(_ key: String, _ def: Bool) -> Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? def }
        func double(_ key: String, _ def: Double) -> Double { UserDefaults.standard.object(forKey: key) as? Double ?? def }
        func string(_ key: String) -> String { UserDefaults.standard.string(forKey: key) ?? "" }

        showNowPlaying = bool("showNowPlaying", true)
        showCalendar = bool("showCalendar", true)
        showShelf = bool("showShelf", true)
        showMirror = bool("showMirror", true)
        showClipboard = bool("showClipboard", true)
        let savedLimit = UserDefaults.standard.object(forKey: "clipboardLimit") as? Int ?? 10
        clipboardLimit = min(max(savedLimit, 5), 50)
        screenshotToShelf = bool("screenshotToShelf", true)
        musicActivity = bool("musicActivity", true)
        chargingActivity = bool("chargingActivity", true)
        notchSize = NotchSize(rawValue: string("notchSize")) ?? .medium
        defaultTab = DefaultTab(rawValue: string("defaultTab")) ?? .last
        hoverDelay = double("hoverDelay", 0.1)
        collapseDelay = double("collapseDelay", 0.3)
        showShadow = bool("showShadow", true)
        showBatteryPercent = bool("showBatteryPercent", true)
        haptics = bool("haptics", false)
        hideIdleIsland = bool("hideIdleIsland", true)
        musicSource = MusicSource(rawValue: string("musicSource")) ?? .auto
        mirrorFlip = bool("mirrorFlip", true)
    }

    func resetToDefaults() {
        showNowPlaying = true
        showCalendar = true
        showShelf = true
        showMirror = true
        showClipboard = true
        clipboardLimit = 10
        screenshotToShelf = true
        musicActivity = true
        chargingActivity = true
        notchSize = .medium
        defaultTab = .last
        hoverDelay = 0.1
        collapseDelay = 0.3
        showShadow = true
        showBatteryPercent = true
        haptics = false
        hideIdleIsland = true
        musicSource = .auto
        mirrorFlip = true
    }
}

// MARK: - Jendela Pengaturan

@MainActor
final class SettingsWindowController {
    private let settings: AppSettings
    private var window: NSWindow?

    init(settings: AppSettings) {
        self.settings = settings
    }

    func show() {
        if window == nil {
            let host = NSHostingController(rootView: SettingsView().environmentObject(settings))
            let w = NSWindow(contentViewController: host)
            w.title = "Pengaturan NotchKu"
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.setContentSize(NSSize(width: 480, height: 620))
            w.center()
            window = w
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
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
                Toggle("Jam & Kalender", isOn: $s.showCalendar)
                Toggle("File Shelf", isOn: $s.showShelf)
                Toggle("Screenshot otomatis masuk Shelf", isOn: $s.screenshotToShelf)
                    .disabled(!s.showShelf)
                Toggle("Riwayat Clipboard", isOn: $s.showClipboard)
                Stepper(value: $s.clipboardLimit, in: 5...50, step: 5) {
                    LabeledContent("Simpan maksimal", value: "\(s.clipboardLimit) item")
                }
                .disabled(!s.showClipboard)
                Toggle("Mirror (kamera)", isOn: $s.showMirror)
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
                Toggle("Getaran trackpad waktu melebar", isOn: $s.haptics)
            }

            Section("Musik") {
                Picker("Sumber musik", selection: $s.musicSource) {
                    ForEach(AppSettings.MusicSource.allCases) { Text($0.label).tag($0) }
                }
                .disabled(!s.showNowPlaying)
            }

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
                Text("NotchKu 1.0").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 620)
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
