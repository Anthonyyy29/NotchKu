import AppKit
import Combine

// MARK: - Kucing & bola di layar: dua panel kecil tembus klik yang ngikutin mereka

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
    private static let ballSize: CGFloat = 26
    /// Kaki kucing ada di baris 69 dari 80
    private static let feet: CGFloat = 22
    /// Di bawah panel notch, biar dia kelihatan keluar dari balik notch
    private static let level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
    private static let dragLevel = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 4)

    private let pet: PetManager
    private let notchFrame: () -> CGRect
    private let music: () -> Bool
    private lazy var catPanel = PetPanel(size: Self.catSize) { [weak self] in self?.pet.grabCat(at: NSEvent.mouseLocation) }
    private lazy var ballPanel = PetPanel(size: Self.ballSize) { [weak self] in self?.pet.grabBall(at: NSEvent.mouseLocation) }

    private var timer: Timer?
    private var currentRate = 0.0
    private var minuteTimer: Timer?
    private var lastTick = Date()
    private var time: TimeInterval = 0
    private var screenAsleep = false
    private var cancellables = Set<AnyCancellable>()

    private struct Drawn: Equatable { var pose: PetPose; var frame: Int; var flip: Bool; var look: PetLook; var breed: PetBreed }
    private var drawn: Drawn?
    private var frames = PetFrameClock()
    private var catImage: CGImage?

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

    private var ballOut: Bool { pet.motion?.ball != nil }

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
        if currentRate == 0 { hide() }
    }

    private func retime() {
        let visible = pet.isEnabled && !screenAsleep && (pet.isOut || pet.isPeeking || pet.isDragging || ballOut)
        var busy = pet.isDragging || pet.isPeeking
        var asleep = false
        if let m = pet.motion {
            let mouse = NSEvent.mouseLocation
            let ballMoves = m.ball.map { $0.held || hypot($0.vel.dx, $0.vel.dy) > 2 || (pet.isOut && $0.hits < 6) } ?? false
            busy = busy || ballMoves || (pet.isOut && ([.walk, .run, .pounce].contains(m.pose) || m.isPetting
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
            let want = Drawn(pose: pose, frame: frames.frame(pose, at: time), flip: m?.flip ?? false, look: state.look, breed: state.breed)
            if want != drawn {
                drawn = want
                catImage = sprites.image(pose, frame: want.frame, flip: want.flip, look: want.look)
                catPanel.show(catImage)
            }
            if pet.isPeeking {
                let notch = notchFrame()
                // baris 27 = bibir notch di gambar ngintip
                catPanel.move(to: CGPoint(x: notch.midX - Self.catSize / 2, y: notch.minY - 106))
            } else if let m {
                catPanel.move(to: CGPoint(x: m.pos.x - Self.catSize / 2, y: m.pos.y - Self.feet))
            }
            let local = CGPoint(x: mouse.x - catPanel.frame.minX, y: mouse.y - catPanel.frame.minY)
            let grab = pet.isOut && catImage.map { Self.isDrawn($0, at: local, panel: Self.catSize) } == true
            catPanel.setGrabbable(grab)
            catPanel.setLevel(m?.dragged == true ? Self.dragLevel : Self.level)
            catPanel.appear()
        } else {
            catPanel.vanish()
            drawn = nil
        }

        if let ball = pet.motion?.ball {
            ballPanel.showBall(angle: ball.angle)
            ballPanel.move(to: CGPoint(x: ball.pos.x - Self.ballSize / 2, y: ball.pos.y - Self.ballSize / 2))
            ballPanel.setGrabbable(hypot(mouse.x - ball.pos.x, mouse.y - ball.pos.y) <= Self.ballSize / 2)
            ballPanel.setLevel(ball.held ? Self.dragLevel : Self.level)
            ballPanel.appear()
        } else {
            ballPanel.vanish()
        }
    }

    private func hide() {
        catPanel.vanish()
        ballPanel.vanish()
        drawn = nil
    }
}

// MARK: - Panel kecil

private final class PetPanel: NSPanel {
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

    func showBall(angle: CGFloat) {
        still {
            if art.contents == nil { art.contents = Self.ballImage }
            art.setAffineTransform(CGAffineTransform(rotationAngle: angle))
        }
    }

    func move(to p: CGPoint) { if frame.origin != p { setFrameOrigin(p) } }
    func setGrabbable(_ on: Bool) { if ignoresMouseEvents == on { ignoresMouseEvents = !on } }
    func setLevel(_ l: NSWindow.Level) { if level != l { level = l } }
    func appear() { if !isVisible { orderFrontRegardless() } }
    func vanish() { if isVisible { orderOut(nil) } }

    /// Bola 10×10 piksel dari contoh
    private static let ballImage: CGImage? = {
        guard let c = CGContext(data: nil, width: 10, height: 10, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        func q(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ rgb: Int) {
            c.setFillColor(CGColor(srgbRed: CGFloat(rgb >> 16 & 255) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                                   blue: CGFloat(rgb & 255) / 255, alpha: 1))
            c.fill(CGRect(x: x, y: 10 - y - h, width: w, height: h))
        }
        q(3, 0, 4, 10, 0x7c2438); q(1, 1, 8, 8, 0x7c2438); q(0, 3, 10, 4, 0x7c2438)
        q(3, 1, 4, 8, 0xd9536a); q(2, 2, 6, 6, 0xd9536a); q(1, 3, 8, 4, 0xd9536a)
        q(3, 3, 4, 1, 0xa93349); q(4, 5, 4, 1, 0xa93349); q(3, 2, 2, 1, 0xf09aa8)
        return c.makeImage()
    }()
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
