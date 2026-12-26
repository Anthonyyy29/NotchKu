import AppKit
import Combine

// MARK: - Kucing & mainan di layar: dua panel kecil tembus klik yang ngikutin mereka

/// Gambar ke berapa sejak pose ini mulai (10/detik)
struct PetFrameClock {
    private var pose: PetPose?
    private var start: TimeInterval = 0

    mutating func frame(_ p: PetPose, at t: TimeInterval) -> Int {
        if p != pose { pose = p; start = t }
        return Int((t - start) * 10)
    }
}

@MainActor
final class PetWindow {
    private static let catSize: CGFloat = 160
    private static let toySize = CGFloat(PetToyArt.grid) * 2
    /// Kaki kucing ada di baris 69 dari 80
    private static let feet: CGFloat = 22
    /// Di bawah panel notch, biar dia kelihatan keluar dari balik notch
    private static let level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
    private static let dragLevel = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 4)

    private let pet: PetManager
    private let notchFrame: () -> CGRect
    private let music: () -> Bool
    /// Cuma ada selama kelihatan. Jangan disembunyikan (orderOut): begitu ada layar fullscreen yang ditutup, macOS
    /// mencabut jendela yang sembunyi dari semua desktop, lalu dimunculkan lagi pun tetap nggak kelihatan.
    private var catPanel, toyPanel: PetPanel?

    private var timer: Timer?
    private var currentRate = 0.0
    private var minuteTimer: Timer?
    private var lastTick = Date()
    private var time: TimeInterval = 0
    private var screenAsleep = false
    private var cancellables = Set<AnyCancellable>()

    /// `duck` ada = dia di dalam kardus
    private struct Drawn: Equatable { var pose: PetPose; var frame: Int; var flip: Bool; var look: PetLook; var breed: PetBreed; var duck: Int? }
    private var drawn: Drawn?
    private var frames = PetFrameClock()
    private var catImage: CGImage?
    private var drawnToy: PetToyLook?
    /// Yang menentukan siapa di depan. `cat` = kucingnya kelihatan & lagi nggak diangkat
    private struct Stack: Equatable { var behind, held, cat: Bool }
    private var stack: Stack?

    init(pet: PetManager, notchFrame: @escaping () -> CGRect, music: @escaping () -> Bool) {
        self.pet = pet
        self.notchFrame = notchFrame
        self.music = music

        // objectWillChange datang sebelum nilainya berubah → baca di putaran berikutnya
        pet.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.refresh() }
            .store(in: &cancellables)
        let center = NSWorkspace.shared.notificationCenter
        center.publisher(for: NSWorkspace.screensDidSleepNotification)
            .sink { [weak self] _ in self?.screenAsleep = true; self?.refresh() }
            .store(in: &cancellables)
        center.publisher(for: NSWorkspace.screensDidWakeNotification)
            .sink { [weak self] _ in self?.screenAsleep = false; self?.refresh() }
            .store(in: &cancellables)
        refresh()
    }

    // MARK: Laju

    static func rate(visible: Bool, busy: Bool, asleep: Bool) -> Double {
        guard visible else { return 0 }
        return busy ? 30 : asleep ? 4 : 10
    }

    /// Titik (dari kiri-bawah panel) kena gambar beneran, bukan area kosong/bayangan
    static func isDrawn(_ image: CGImage, at p: CGPoint, panel: CGFloat) -> Bool {
        let k = CGFloat(image.width) / panel
        let x = Int((p.x * k).rounded(.down)), y = image.height - 1 - Int((p.y * k).rounded(.down))
        guard (0..<image.width).contains(x), (0..<image.height).contains(y),
              let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return false }
        return bytes[y * image.bytesPerRow + x * 4 + 3] > 60
    }

    private func refresh() {
        let on = pet.isEnabled && pet.state != nil
        if on, minuteTimer == nil {
            let t = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.minute() }
            }
            t.tolerance = 10
            RunLoop.main.add(t, forMode: .common)
            minuteTimer = t
            minute()
        } else if !on {
            minuteTimer?.invalidate()
            minuteTimer = nil
        }
        retime()
        if currentRate == 0, !screenAsleep { hide() } // layar tidur: cukup berhenti menggambar
    }

    private func retime() {
        let visible = pet.isEnabled && !screenAsleep && (pet.isOut || pet.isPeeking || pet.isDragging || pet.motion?.toy != nil)
        var busy = pet.isDragging || pet.isPeeking
        var asleep = false
        if let m = pet.motion {
            let mouse = NSEvent.mouseLocation
            // kursornya mendekat → siap dipegang
            let toyBusy = m.toy.map { $0.held || hypot($0.vel.dx, $0.vel.dy) > 2 || hypot(mouse.x - $0.pos.x, mouse.y - $0.pos.y) < 150 } ?? false
            busy = busy || toyBusy || (pet.isOut && ([.walk, .run, .pounce].contains(m.pose) || m.isPlaying || m.isPetting
                || hypot(mouse.x - m.pos.x, mouse.y - m.pos.y - 50) < 150))
            asleep = m.pose == .sleep || !pet.isOut
        }
        let rate = Self.rate(visible: visible, busy: busy, asleep: asleep)
        guard rate != currentRate else { return }
        timer?.invalidate()
        timer = nil
        currentRate = rate
        guard rate > 0 else { return }
        lastTick = Date()
        let t = Timer(timeInterval: 1 / rate, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func minute() {
        let any = CGEventType(rawValue: ~0)! // semua jenis input; cuma lamanya, bukan isinya
        pet.minuteTick(music: music(), idle: CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any))
    }

    // MARK: Tiap langkah

    private func tick() {
        let now = Date()
        let dt = min(0.3, max(0, now.timeIntervalSince(lastTick)))
        lastTick = now
        time += dt
        let mouse = NSEvent.mouseLocation
        let down = NSEvent.pressedMouseButtons & 1 != 0

        if pet.isDragging {
            if down { pet.drag(to: mouse) }
            else { pet.drop(at: mouse, inNotch: notchFrame().insetBy(dx: -20, dy: -20).contains(mouse)) }
        }
        let typing = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown) < 3
        pet.frame(dt, input: PetInput(cursor: mouse, buttonDown: down, typing: typing))
        draw(mouse: mouse)
        retime()
    }

    private func draw(mouse: CGPoint) {
        guard let state = pet.state, let sprites = pet.sprites else { return hide() }

        if pet.isOut || pet.isPeeking {
            let m = pet.motion
            let pose = pet.isPeeking ? .peek : m?.pose ?? .sit
            let want = Drawn(pose: pose, frame: frames.frame(pose, at: time), flip: m?.flip ?? false, look: state.look, breed: state.breed, duck: m?.stay?.duck)
            let panel = catPanel ?? PetPanel(size: Self.catSize) { [weak self] in self?.pet.grabCat(at: NSEvent.mouseLocation) }
            catPanel = panel
            if want != drawn {
                drawn = want
                catImage = want.duck.map { sprites.boxed(pose, frame: want.frame, flip: want.flip, look: want.look, duck: $0) }
                    ?? sprites.image(pose, frame: want.frame, flip: want.flip, look: want.look)
                panel.show(catImage)
            }
            if pet.isPeeking {
                let notch = notchFrame()
                // baris 27 = bibir notch di gambar ngintip
                panel.move(to: CGPoint(x: notch.midX - Self.catSize / 2, y: notch.minY - 106))
            } else if let m {
                panel.move(to: CGPoint(x: m.pos.x - Self.catSize / 2, y: m.pos.y - Self.feet))
            }
            let local = CGPoint(x: mouse.x - panel.frame.minX, y: mouse.y - panel.frame.minY)
            let grab = pet.isOut && m?.passesClicks != true && catImage.map { Self.isDrawn($0, at: local, panel: Self.catSize) } == true
            panel.setGrabbable(grab)
            panel.setLevel(m?.dragged == true ? Self.dragLevel : Self.level)
            panel.appear()
        } else {
            closeCat()
        }

        // di dalam kardus → kardusnya sudah ada di gambar kucingnya
        if let toy = pet.motion?.toy, pet.motion?.stay == nil {
            let look = toy.look(at: time)
            let panel = toyPanel ?? PetPanel(size: Self.toySize) { [weak self] in
                guard let self, let toy = self.pet.motion?.toy else { return }
                self.pet.grabToy(toy.kind, at: NSEvent.mouseLocation)
            }
            toyPanel = panel
            if look != drawnToy {
                drawnToy = look
                panel.show(PetToyArt.image(look))
            }
            panel.turn(toy.angle, scale: toy.kind == .ball ? 1.3 : 1)
            panel.move(to: CGPoint(x: toy.anchor.x - Self.toySize / 2, y: toy.anchor.y - Self.toySize / 2))
            panel.setGrabbable(toy.held || toy.grip.contains(mouse))
            panel.setLevel(toy.held ? Self.dragLevel : Self.level)
            panel.appear()
            // kardus di belakang kucing, mainan lain di depannya
            let now = Stack(behind: toy.kind == .box, held: toy.held, cat: catPanel != nil && pet.motion?.dragged != true)
            if now != stack {
                stack = now
                if now.cat, !now.held, let cat = catPanel { panel.order(now.behind ? .below : .above, relativeTo: cat.windowNumber) }
            }
        } else {
            closeToy()
        }
    }

    private func hide() {
        closeCat()
        closeToy()
    }

    private func closeCat() {
        catPanel?.close()
        catPanel = nil
        drawn = nil
    }

    private func closeToy() {
        toyPanel?.close()
        toyPanel = nil
        drawnToy = nil
        stack = nil
    }
}

// MARK: - Panel kecil

final class PetPanel: NSPanel {
    private let art = CALayer()

    init(size: CGFloat, onDrag: @escaping () -> Void) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: size, height: size),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        // tanpa .fullScreenAuxiliary → nggak ikut ke app fullscreen
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        let view = PetDragView(onDrag: onDrag)
        view.frame = NSRect(x: 0, y: 0, width: size, height: size)
        view.wantsLayer = true
        contentView = view
        art.frame = view.bounds
        art.magnificationFilter = .nearest
        art.minificationFilter = .nearest
        view.layer?.addSublayer(art)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    private func still(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }

    func show(_ image: CGImage?) { still { art.contents = image } }

    func turn(_ angle: CGFloat, scale: CGFloat) {
        let t = CGAffineTransform(rotationAngle: angle).scaledBy(x: scale, y: scale)
        if art.affineTransform() != t { still { art.setAffineTransform(t) } }
    }

    func move(to p: CGPoint) { if frame.origin != p { setFrameOrigin(p) } }
    func setGrabbable(_ on: Bool) { if ignoresMouseEvents == on { ignoresMouseEvents = !on } }
    func setLevel(_ l: NSWindow.Level) { if level != l { level = l } }
    func appear() { if !isVisible { orderFrontRegardless() } }
}

/// Seret mulai setelah 4 pt; klik biasa nggak ngapa-ngapain
private final class PetDragView: NSView {
    private let onDrag: () -> Void
    private var start: CGPoint?

    init(onDrag: @escaping () -> Void) {
        self.onDrag = onDrag
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { start = NSEvent.mouseLocation }
    override func mouseUp(with event: NSEvent) { start = nil }
    override func mouseDragged(with event: NSEvent) {
        guard let s = start else { return }
        let p = NSEvent.mouseLocation
        guard hypot(p.x - s.x, p.y - s.y) > 4 else { return }
        start = nil
        onDrag()
    }
}
