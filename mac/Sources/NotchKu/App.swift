import AppKit

@main
enum NotchKuApp {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory) // nggak muncul di Dock
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var settings: AppSettings?
    private var viewModel: NotchViewModel?
    private var controller: NotchController?
    private var settingsWindow: SettingsWindowController?
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let settings = AppSettings()
        let settingsWindow = SettingsWindowController(settings: settings)
        let vm = NotchViewModel(settings: settings)
        vm.openSettings = { [weak settingsWindow] in settingsWindow?.show() }

        settingsWindow.pet = vm.pet

        self.settings = settings
        self.settingsWindow = settingsWindow
        self.viewModel = vm
        self.controller = NotchController(vm: vm)
        setupStatusItem()
    }

    func applicationWillTerminate(_ notification: Notification) {
        viewModel?.downloader.shutdown()
        viewModel?.pet.save()
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "rectangle.topthird.inset.filled",
                                     accessibilityDescription: "NotchKu")
        let menu = NSMenu()

        let title = NSMenuItem(title: AppSettings.appTitle, action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        menu.addItem(.separator())

        let prefs = NSMenuItem(title: "Pengaturan…", action: #selector(openSettings), keyEquivalent: ",")
        prefs.target = self
        menu.addItem(prefs)

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Keluar NotchKu", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = menu
        statusItem = item
    }

    @objc private func openSettings() {
        settingsWindow?.show()
    }
}
