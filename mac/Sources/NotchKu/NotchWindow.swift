import AppKit
import SwiftUI
import Combine

// MARK: - Panel transparan di atas menu bar

final class NotchPanel: NSPanel {
    init() {
        super.init(contentRect: .zero,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        isMovable = false
        ignoresMouseEvents = true
        becomesKeyOnlyIfNeeded = true
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
    }

    // Bisa nerima ketikan (kolom cari clipboard), tapi cuma kalau perlu —
    // klik tombol biasa nggak bakal nyolong fokus keyboard dari app lain
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    // Jangan biarin AppKit ngedorong window ke bawah menu bar
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Biar tombol langsung bisa diklik walaupun app nggak aktif
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// MARK: - Bentuk notch (sudut atas melengkung keluar, sudut bawah membulat)

struct NotchShape: Shape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topRadius, bottomRadius) }
        set {
            topRadius = newValue.first
            bottomRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let t = topRadius
        let b = bottomRadius
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.minX + t, y: rect.minY + t),
                       control: CGPoint(x: rect.minX + t, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.minX + t, y: rect.maxY - b))
        p.addQuadCurve(to: CGPoint(x: rect.minX + t + b, y: rect.maxY),
                       control: CGPoint(x: rect.minX + t, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX - t - b, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - t, y: rect.maxY - b),
                       control: CGPoint(x: rect.maxX - t, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX - t, y: rect.minY + t))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY),
                       control: CGPoint(x: rect.maxX - t, y: rect.minY))
        p.closeSubpath()
        return p
    }
}

// MARK: - Controller: posisi window + deteksi hover

@MainActor
final class NotchController {
    private let vm: NotchViewModel
    private let panel: NotchPanel
    private var screen: NSScreen
    private var timer: Timer?
    private var insideTicks = 0
    private var outsideTicks = 0
    private var petWindow: PetWindow?

    init(vm: NotchViewModel) {
        self.vm = vm
        self.panel = NotchPanel()
        self.screen = NotchController.targetScreen()

        let root = NotchRootView()
            .environmentObject(vm)
            .environmentObject(vm.settings)
            .environmentObject(vm.nowPlaying)
            .environmentObject(vm.lyrics)
            .environmentObject(vm.battery)
            .environmentObject(vm.calendar)
            .environmentObject(vm.reminders)
            .environmentObject(vm.shelf)
            .environmentObject(vm.camera)
            .environmentObject(vm.clipboard)
            .environmentObject(vm.downloader)
            .environmentObject(vm.vault)
            .environmentObject(vm.pet)

        let host = FirstMouseHostingView(rootView: AnyView(root))
        host.sizingOptions = []
        host.safeAreaRegions = []
        panel.contentView = host

        layoutPanel()
        panel.orderFrontRegardless()
        petWindow = PetWindow(pet: vm.pet, notchFrame: { [weak self] in self?.bodyFrame ?? .zero },
                              music: { [weak vm] in vm?.nowPlaying.isPlaying ?? false })

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.layoutPanel() }
        }

        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }

        // Setelah animasi nutup selesai, paksa window transparan digambar ulang
        // biar nggak ada sisa bayangan/piksel yang ketinggalan
        vm.$isExpanded
            .removeDuplicates()
            .filter { !$0 }
            .sink { [weak self] _ in
                self?.cleanupTask?.cancel()
                self?.cleanupTask = Task { @MainActor [weak self] in
                    for delay: UInt64 in [450_000_000, 400_000_000] {
                        try? await Task.sleep(nanoseconds: delay)
                        guard let self, !Task.isCancelled, !self.vm.isExpanded else { return }
                        self.forceRedraw()
                    }
                }
            }
            .store(in: &cancellables)

        // Notch nutup → kalau tadi kita ambil fokus keyboard, balikin ke app sebelumnya
        vm.$isExpanded
            .removeDuplicates()
            .filter { !$0 }
            .sink { [weak self] _ in self?.giveBackKeyboard() }
            .store(in: &cancellables)

        // Shortcut buka Clipboard
        hotKey.action = { [weak self] in
            guard let self else { return }
            if self.vm.toggleClipboardFromShortcut() {
                self.panel.makeKey()
            }
        }
        vm.settings.$clipboardHotkey
            .removeDuplicates()
            .sink { [weak self] raw in
                self?.hotKey.register(HotKey.Combo(rawValue: raw) ?? .off)
            }
            .store(in: &cancellables)

        // Klik di luar notch waktu dibuka lewat shortcut → tutup
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.vm.openedByShortcut, self.vm.isExpanded else { return }
                self.vm.setExpanded(false)
            }
        }
    }

    private var cancellables = Set<AnyCancellable>()
    private var cleanupTask: Task<Void, Never>?
    private let hotKey = HotKey(id: 1)
    private var clickMonitor: Any?

    private func giveBackKeyboard() {
        guard panel.isKeyWindow else { return }
        if let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            front.activate()
        } else {
            panel.resignKey()
        }
    }

    private func forceRedraw() {
        guard let view = panel.contentView else { return }
        view.needsDisplay = true
        view.displayIfNeeded()
        panel.display()
        panel.invalidateShadow()
    }

    static func targetScreen() -> NSScreen {
        NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 })
            ?? NSScreen.main
            ?? NSScreen.screens[0]
    }

    static func notchSize(for screen: NSScreen) -> CGSize {
        if screen.safeAreaInsets.top > 0,
           let left = screen.auxiliaryTopLeftArea,
           let right = screen.auxiliaryTopRightArea {
            return CGSize(width: screen.frame.width - left.width - right.width,
                          height: screen.safeAreaInsets.top)
        }
        // Layar tanpa notch: bikin "pulau" kecil di bawah menu bar
        let menuBar = screen.frame.maxY - screen.visibleFrame.maxY
        return CGSize(width: 190, height: max(24, menuBar > 0 ? menuBar : 24))
    }

    func layoutPanel() {
        screen = NotchController.targetScreen()
        vm.notchSize = NotchController.notchSize(for: screen)
        vm.hasHardwareNotch = screen.safeAreaInsets.top > 0
        let w = NotchViewModel.maxExpandedSize.width + 100
        let h = NotchViewModel.maxExpandedSize.height + 40
        let f = screen.frame
        panel.setFrame(NSRect(x: f.midX - w / 2, y: f.maxY - h, width: w, height: h), display: true)
        vm.pet.setScreen(screen.visibleFrame, door: CGPoint(x: f.midX, y: f.maxY - vm.notchSize.height))
    }

    /// Bagian hitamnya notch sekarang (kebuka / ketutup)
    private var bodyFrame: NSRect {
        let f = screen.frame
        let size = vm.isExpanded ? vm.expandedSize : vm.closedBodySize
        let centerX = f.midX + (vm.isExpanded ? 0 : vm.closedOffsetX)
        return NSRect(x: centerX - size.width / 2, y: f.maxY - size.height, width: size.width, height: size.height)
    }

    private func tick() {
        let mouse = NSEvent.mouseLocation
        let body = bodyFrame
        let padX: CGFloat = vm.isExpanded ? 12 : 10
        let padY: CGFloat = vm.isExpanded ? 12 : 6
        let hit = NSRect(x: body.minX - padX,
                         y: body.minY - padY,
                         width: body.width + padX * 2,
                         height: body.height + padY + 2)
        let inside = hit.contains(mouse)

        if panel.ignoresMouseEvents == inside {
            panel.ignoresMouseEvents = !inside
        }

        if inside { insideTicks += 1; outsideTicks = 0 } else { outsideTicks += 1; insideTicks = 0 }

        // Dibuka lewat shortcut: jangan auto-nutup selama kursor belum pernah masuk.
        // Begitu kursor masuk, balik ke perilaku hover biasa.
        if vm.openedByShortcut {
            if inside && vm.isExpanded { vm.openedByShortcut = false }
            return
        }
        let mouseDown = (NSEvent.pressedMouseButtons & 1) != 0

        let openTicks = max(1, Int((vm.settings.hoverDelay * 60).rounded()))
        let closeTicks = max(1, Int((vm.settings.collapseDelay * 60).rounded()))

        // Kucing / bola lagi diseret ke notch → itu pintu rumahnya, bukan mau buka panel
        if vm.pet.isDragging && (!vm.isExpanded || vm.isCollapsing) { return }

        if vm.isCollapsing && inside {
            vm.setExpanded(true) // kursor balik lagi pas lagi nutup → batalin
        } else if !vm.isExpanded && inside && insideTicks >= openTicks {
            vm.setExpanded(true)
        } else if vm.isExpanded && !inside && outsideTicks >= closeTicks && (!mouseDown || vm.pet.isDragging) && !vm.vault.isAuthenticating && !vm.shouldHoldOpenForDownloader && !vm.pet.isEditingName {
            vm.setExpanded(false)
        }
    }
}
