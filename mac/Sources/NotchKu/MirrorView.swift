import AppKit
import SwiftUI

// MARK: - Tab Mirror: kaca + foto / video / GIF

struct MirrorView: View {
    @EnvironmentObject var camera: CameraManager
    @State private var flashOpacity = 0.0

    var body: some View {
        let ink: Color = camera.ringLight ? .black : .white

        ZStack {
            // Ring light: area di sekitar kaca nyala putih terang buat nerangin muka
            if camera.ringLight {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.white)
                    .shadow(color: .white.opacity(0.9), radius: 22)
                    .transition(.opacity)
            }

            HStack(spacing: 10) {
                leftTools(ink: ink)
                    .frame(width: 118, alignment: .leading)
                preview
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                rightTools(ink: ink)
                    .frame(width: 84)
            }
            .padding(camera.ringLight ? 8 : 0)
        }
        .animation(.easeInOut(duration: 0.25), value: camera.ringLight)
        .onAppear {
            camera.previewVisible = true
            camera.start()
        }
        .onDisappear {
            camera.previewVisible = false
            camera.stop() // nggak bakal mati kalau lagi ngerekam
        }
        .onChange(of: camera.flashToken) { _, _ in
            flashOpacity = 1
            withAnimation(.easeOut(duration: 0.45)) { flashOpacity = 0 }
        }
    }

    // MARK: Kaca

    private var preview: some View {
        ZStack {
            CameraLayerView(layer: camera.previewLayer)

            switch camera.status {
            case .denied:
                message(icon: "video.slash.fill", text: "Akses kamera ditolak", pane: "Privacy_Camera")
            case .noCamera:
                message(icon: "video.slash", text: "Kamera nggak ketemu", pane: nil)
            case .idle:
                ProgressView().controlSize(.small)
            case .running:
                EmptyView()
            }

            // Hitung mundur
            if let n = camera.countdown {
                Text("\(n)")
                    .font(.system(size: 64, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.6), radius: 8)
                    .id(n)
                    .transition(.scale(scale: 1.6).combined(with: .opacity))
            }

            // Lagi rekam: titik merah + durasi
            if camera.isRecording, let start = camera.recordingStart {
                VStack {
                    HStack(spacing: 5) {
                        Circle().fill(Color.red).frame(width: 8, height: 8)
                            .modifier(Pulse())
                        TimelineView(.periodic(from: .now, by: 1)) { ctx in
                            Text(Self.duration(ctx.date.timeIntervalSince(start)))
                                .font(.system(size: 11, weight: .semibold))
                                .monospacedDigit()
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.black.opacity(0.55)))
                    .padding(6)
                    Spacer()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            // Lagi ambil GIF: progress bar
            if let p = camera.gifProgress {
                VStack {
                    Spacer()
                    GeometryReader { geo in
                        Capsule().fill(Color.white)
                            .frame(width: geo.size.width * CGFloat(p), height: 3)
                    }
                    .frame(height: 3)
                    .padding(8)
                }
            }

            // Kilatan putih waktu jepret
            Color.white.opacity(flashOpacity).allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: camera.countdown)
    }

    private func message(icon: String, text: String, pane: String?) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 20))
            Text(text).font(.system(size: 11, weight: .medium))
            if let pane {
                Button("Buka Pengaturan") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.blue)
            }
        }
        .foregroundStyle(.white.opacity(0.7))
    }

    // MARK: Kiri: filter, zoom, timer, ring light, mic

    private func leftTools(ink: Color) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Menu {
                ForEach(CameraManager.Filter.allCases) { f in
                    Button {
                        camera.filter = f
                    } label: {
                        if camera.filter == f {
                            Label(f.label, systemImage: "checkmark")
                        } else {
                            Text(f.label)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "camera.filters")
                    Text(camera.filter.label).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold))
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(ink)
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(Capsule().fill(ink.opacity(0.12)))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Filter")

            HStack(spacing: 4) {
                Image(systemName: "minus.magnifyingglass")
                ZoomSlider(value: $camera.zoom, ink: ink)
                Image(systemName: "plus.magnifyingglass")
            }
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(ink.opacity(0.7))
            .help(String(format: "Zoom %.1fx", camera.zoom))

            HStack(spacing: 5) {
                TimerButton(ink: ink)
                ToolToggle(on: camera.ringLight, icon: "lightbulb.fill", ink: ink, help: "Ring light") {
                    camera.ringLight.toggle()
                }
                if camera.mode == .video {
                    ToolToggle(on: camera.recordAudio, icon: camera.recordAudio ? "mic.fill" : "mic.slash.fill",
                               ink: ink, help: camera.recordAudio ? "Rekam dengan suara" : "Rekam tanpa suara") {
                        camera.recordAudio.toggle()
                    }
                    .disabled(camera.isRecording)
                }
            }
        }
    }

    // MARK: Kanan: mode + tombol jepret

    private func rightTools(ink: Color) -> some View {
        VStack(spacing: 6) {
            VStack(spacing: 3) {
                ForEach(CameraManager.Mode.allCases) { m in
                    Button {
                        camera.mode = m
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: m.icon).font(.system(size: 9, weight: .bold))
                            Text(m.label).font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundStyle(camera.mode == m ? (camera.ringLight ? Color.white : Color.black) : ink.opacity(0.8))
                        .frame(maxWidth: .infinity)
                        .frame(height: 18)
                        .background(Capsule().fill(camera.mode == m ? ink : ink.opacity(0.1)))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .disabled(camera.isRecording || camera.busy)

            ShutterButton(ink: ink)
        }
    }

    static func duration(_ s: TimeInterval) -> String {
        let t = max(0, Int(s))
        return String(format: "%d:%02d", t / 60, t % 60)
    }
}

// MARK: - Tombol jepret

struct ShutterButton: View {
    @EnvironmentObject var camera: CameraManager
    let ink: Color
    @State private var pressed = false

    var body: some View {
        Button { camera.shutter() } label: {
            ZStack {
                Circle()
                    .strokeBorder(ink.opacity(0.9), lineWidth: 2.5)
                    .frame(width: 42, height: 42)
                switch camera.mode {
                case .photo:
                    Circle().fill(ink).frame(width: 32, height: 32)
                case .video:
                    if camera.isRecording {
                        RoundedRectangle(cornerRadius: 4).fill(Color.red).frame(width: 16, height: 16)
                    } else {
                        Circle().fill(Color.red).frame(width: 32, height: 32)
                    }
                case .gif:
                    Circle().fill(ink).frame(width: 32, height: 32)
                    Text("GIF")
                        .font(.system(size: 9, weight: .heavy))
                        .foregroundStyle(camera.ringLight ? Color.white : Color.black)
                }
            }
            .scaleEffect(pressed ? 0.9 : 1)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(camera.status != .running || (camera.busy && !camera.isRecording))
        .opacity(camera.status != .running ? 0.4 : 1)
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in pressed = true }
                .onEnded { _ in pressed = false }
        )
        .animation(.easeOut(duration: 0.12), value: pressed)
        .animation(.easeInOut(duration: 0.2), value: camera.isRecording)
        .help(helpText)
    }

    private var helpText: String {
        switch camera.mode {
        case .photo: return "Ambil foto"
        case .video: return camera.isRecording ? "Stop rekam" : "Mulai rekam"
        case .gif: return "Bikin GIF boomerang (3 detik)"
        }
    }
}

// MARK: - Komponen kecil

/// Tombol timer: klik buat ganti Mati → 3 → 5 → 10 detik, klik kanan buat pilih langsung
struct TimerButton: View {
    @EnvironmentObject var camera: CameraManager
    let ink: Color

    var body: some View {
        let on = camera.timerSeconds > 0
        Button { camera.cycleTimer() } label: {
            HStack(spacing: 2) {
                Image(systemName: "timer")
                    .font(.system(size: 11, weight: .semibold))
                if on {
                    Text("\(camera.timerSeconds)")
                        .font(.system(size: 10, weight: .heavy))
                        .monospacedDigit()
                }
            }
            .foregroundStyle(on ? (ink == .white ? Color.black : Color.white) : ink.opacity(0.8))
            .padding(.horizontal, on ? 6 : 0)
            .frame(minWidth: 28)
            .frame(height: 22)
            .background(Capsule().fill(on ? ink : ink.opacity(0.12)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.15), value: camera.timerSeconds)
        .contextMenu {
            ForEach(CameraManager.timerOptions, id: \.self) { s in
                Button(s == 0 ? "Timer mati" : "\(s) detik") { camera.timerSeconds = s }
            }
        }
        .help(on ? "Timer \(camera.timerSeconds) detik — klik buat ganti" : "Timer mati — klik buat nyalain")
        .disabled(camera.busy || camera.isRecording)
    }
}

struct ToolToggle: View {
    let on: Bool
    let icon: String
    let ink: Color
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(on ? (ink == .white ? Color.black : Color.white) : ink.opacity(0.8))
                .frame(width: 28, height: 22)
                .background(Capsule().fill(on ? ink : ink.opacity(0.12)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// Slider tipis buat zoom 1x–3x
struct ZoomSlider: View {
    @Binding var value: Double
    let ink: Color

    var body: some View {
        GeometryReader { geo in
            let fraction = (value - 1) / 2
            ZStack(alignment: .leading) {
                Capsule().fill(ink.opacity(0.18))
                Capsule().fill(ink.opacity(0.85))
                    .frame(width: max(4, geo.size.width * CGFloat(fraction)))
            }
            .frame(height: 4)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        let f = min(max(Double(g.location.x / geo.size.width), 0), 1)
                        value = 1 + f * 2
                    }
            )
            .onTapGesture(count: 2) { value = 1 }
        }
        .frame(height: 14)
    }
}

/// Titik merah kedip-kedip
struct Pulse: ViewModifier {
    @State private var dim = false
    func body(content: Content) -> some View {
        content
            .opacity(dim ? 0.3 : 1)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) { dim = true }
            }
    }
}

/// Nampilin CALayer preview kamera di SwiftUI
struct CameraLayerView: NSViewRepresentable {
    let layer: CALayer

    func makeNSView(context: Context) -> LayerHostView {
        LayerHostView(hosted: layer)
    }

    func updateNSView(_ nsView: LayerHostView, context: Context) {}
}

final class LayerHostView: NSView {
    private let hosted: CALayer

    init(hosted: CALayer) {
        self.hosted = hosted
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        hosted.removeFromSuperlayer()
        layer?.addSublayer(hosted)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        hosted.frame = bounds
        CATransaction.commit()
    }
}
