import SwiftUI
import AVFoundation
import EventKit
import UniformTypeIdentifiers

// MARK: - Root

struct NotchRootView: View {
    @EnvironmentObject var vm: NotchViewModel
    @EnvironmentObject var nowPlaying: NowPlayingManager
    @EnvironmentObject var battery: BatteryManager
    @EnvironmentObject var shelf: ShelfStore

    var body: some View {
        let size = vm.isExpanded ? vm.expandedSize : vm.closedBodySize
        let top: CGFloat = vm.isExpanded ? 14 : 6
        let bottom: CGFloat = vm.isExpanded ? 28 : 10
        let shadowOn = vm.isExpanded && vm.showContent && vm.settings.showShadow

        ZStack(alignment: .top) {
            NotchShape(topRadius: top, bottomRadius: bottom)
                .fill(Color.black)
                .frame(width: size.width + top * 2, height: size.height)
                // Bayangan: muncul pelan waktu buka, langsung hilang waktu nutup (biar nggak ninggalin jejak)
                .animation(shadowOn ? .easeIn(duration: 0.25).delay(0.15) : .linear(duration: 0.06)) { content in
                    content.shadow(color: .black.opacity(shadowOn ? 0.45 : 0),
                                   radius: shadowOn ? 14 : 0,
                                   x: 0, y: shadowOn ? 6 : 0)
                }
                .opacity(vm.hideIdleIsland ? 0 : 1)

            ZStack(alignment: .top) {
                // Isi expanded: ukurannya DIKUNCI di ukuran penuh (nggak reflow tiap frame),
                // cuma "dibuka" sama bentuk notch yang lagi beranimasi.
                if vm.contentMounted {
                    let full = vm.expandedSize
                    ExpandedView()
                        .frame(width: full.width, height: full.height)
                        .compositingGroup()
                        .opacity(vm.showContent ? 1 : 0)
                        .blur(radius: vm.showContent ? 0 : 8)
                        .scaleEffect(vm.showContent ? 1 : 0.94, anchor: .top)
                        .allowsHitTesting(vm.showContent)
                        .transition(.identity)
                }

                if !vm.isExpanded {
                    let closed = vm.closedBodySize
                    ClosedActivityView()
                        .frame(width: closed.width, height: closed.height)
                        .transition(.asymmetric(
                            insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.15)),
                            removal: .opacity.animation(.easeOut(duration: 0.08))
                        ))
                }
            }
            .frame(width: size.width, height: size.height, alignment: .top)
            .clipShape(NotchShape(topRadius: 0, bottomRadius: bottom))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .onDrop(of: [UTType.fileURL], isTargeted: $vm.isDropTargeted, perform: handleDrop)
        .onChange(of: vm.isDropTargeted) { _, targeted in
            if targeted && vm.settings.showShelf {
                vm.tab = .shelf
                vm.setExpanded(true)
            }
        }
        // Buka/tutup dianimasiin dari NotchViewModel (satu sumber), di sini cuma live activity
        .animation(.spring(response: 0.4, dampingFraction: 0.78), value: vm.activity)
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard vm.settings.showShelf else { return false }
        let files = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !files.isEmpty else { return false }
        let shelf = self.shelf
        let vm = self.vm
        for provider in files {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in
                    shelf.add([url])
                    vm.tab = .shelf
                }
            }
        }
        return true
    }
}

// MARK: - Closed state (live activity)

struct ClosedActivityView: View {
    @EnvironmentObject var vm: NotchViewModel
    @EnvironmentObject var np: NowPlayingManager
    @EnvironmentObject var battery: BatteryManager

    var body: some View {
        HStack(spacing: 0) {
            switch vm.activity {
            case .charging:
                Image(systemName: "bolt.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.green)
                Spacer(minLength: 0)
                Text("\(battery.percent)%")
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.green)
            case .music:
                ArtworkView(image: np.artwork, size: 20, corner: 5)
                Spacer(minLength: 0)
                EqualizerView(playing: np.isPlaying)
            case .file:
                if let flash = vm.fileFlash {
                    FileThumbnail(url: flash.url, size: 22)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    Spacer(minLength: 0)
                    Image(systemName: flash.kind == .download ? "arrow.down.circle.fill" : "camera.viewfinder")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(flash.kind == .download ? Color.green : Color.white)
                }
            case .none:
                EmptyView()
            }
        }
        .padding(.horizontal, 12)
    }
}

// MARK: - Expanded

struct ExpandedView: View {
    @EnvironmentObject var vm: NotchViewModel
    @EnvironmentObject var battery: BatteryManager

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 0) {
                HStack(spacing: 6) {
                    if vm.visibleTabs.count > 1 {
                        ForEach(vm.visibleTabs, id: \.self) { tab in
                            TabButton(tab: tab)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Color.clear.frame(width: vm.notchSize.width)

                HStack(spacing: 8) {
                    if battery.hasBattery {
                        if vm.settings.showBatteryPercent {
                            Text("\(battery.percent)%")
                                .font(.system(size: 11, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(.white.opacity(0.8))
                        }
                        BatteryIcon(percent: battery.percent, charging: battery.isPluggedIn)
                    }
                    Button {
                        vm.openSettings?()
                    } label: {
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.7))
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(Color.white.opacity(0.1)))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Pengaturan")
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .frame(height: vm.notchSize.height)

            Group {
                if vm.visibleTabs.isEmpty {
                    VStack(spacing: 6) {
                        Text("Semua fitur lagi dimatiin")
                            .font(.system(size: 13, weight: .semibold))
                        Button("Buka Pengaturan") { vm.openSettings?() }
                            .buttonStyle(.plain)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.blue)
                    }
                } else {
                    switch vm.tab {
                    case .home: HomeView()
                    case .shelf: ShelfView()
                    case .clipboard: ClipboardView()
                    case .reminders: RemindersView()
                    case .mirror: MirrorView()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 16)
        .onChange(of: vm.visibleTabs) { _, tabs in
            if !tabs.contains(vm.tab), let first = tabs.first { vm.tab = first }
        }
    }
}

struct TabButton: View {
    let tab: NotchViewModel.Tab
    @EnvironmentObject var vm: NotchViewModel
    @EnvironmentObject var settings: AppSettings
    @State private var hover = false
    @State private var hoverTask: Task<Void, Never>?

    var body: some View {
        let selected = vm.tab == tab
        Button {
            select()
        } label: {
            Image(systemName: tab.icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(selected ? Color.black : Color.white.opacity(0.8))
                .frame(width: 28, height: 22)
                .background(Capsule().fill(selected ? Color.white : Color.white.opacity(hover ? 0.22 : 0.1)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            hover = inside
            hoverTask?.cancel()
            // Ganti tab cukup di-hover. Ada jeda dikit biar nggak ke-ganti waktu kursor cuma lewat.
            guard inside, settings.hoverSwitchTabs, vm.tab != tab else { return }
            hoverTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(settings.tabHoverDelay * 1_000_000_000))
                guard !Task.isCancelled, hover else { return }
                select()
            }
        }
        .help(tab.title)
    }

    private func select() {
        guard vm.tab != tab else { return }
        withAnimation(.easeInOut(duration: 0.2)) { vm.tab = tab }
    }
}

// MARK: - Home: Now Playing + Kalender

struct HomeView: View {
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        let m = settings.notchSize.home
        HStack(spacing: m.cardSpacing) {
            if settings.showNowPlaying {
                NowPlayingCard()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            let showAgenda = settings.showCalendar || settings.showReminders
            if settings.showNowPlaying && showAgenda {
                Rectangle()
                    .fill(Color.white.opacity(0.1))
                    .frame(width: 1)
                    .padding(.vertical, 6)
            }
            if showAgenda {
                CalendarCard()
                    .frame(width: settings.showNowPlaying ? m.calendarWidth : nil, alignment: .leading)
                    .frame(maxWidth: settings.showNowPlaying ? nil : .infinity, alignment: .leading)
            }
        }
    }
}

struct NowPlayingCard: View {
    @EnvironmentObject var np: NowPlayingManager
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var vm: NotchViewModel
    @State private var hoverSong = false

    private var appName: String {
        switch np.source {
        case .spotify: return "Spotify"
        case .music: return "Music"
        case .none: return ""
        }
    }

    /// Klik cover / judul → buka app musiknya di lagu yang lagi jalan, notch ditutup
    private func openSong() {
        guard np.source != .none else { return }
        np.openPlayer()
        vm.setExpanded(false)
    }

    var body: some View {
        let m = settings.notchSize.home
        HStack(spacing: m.cardSpacing - 2) {
            ArtworkView(image: np.artwork, size: m.artwork, corner: m.artwork * 0.14)
                .shadow(color: .black.opacity(0.4), radius: 6, x: 0, y: 3)
                .overlay {
                    if hoverSong && np.source != .none {
                        RoundedRectangle(cornerRadius: m.artwork * 0.14, style: .continuous)
                            .fill(Color.black.opacity(0.45))
                        Image(systemName: "arrow.up.forward.app.fill")
                            .font(.system(size: m.artwork * 0.24, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }
                .scaleEffect(hoverSong && np.source != .none ? 1.03 : 1)
                .animation(.easeOut(duration: 0.15), value: hoverSong)
                .contentShape(Rectangle())
                .onHover { hoverSong = $0 }
                .onTapGesture { openSong() }
                .help(np.source == .none ? "" : "Buka di \(appName)")

            VStack(alignment: .leading, spacing: 7) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(np.title.isEmpty ? "Lagi nggak ada musik" : np.title)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                        .underline(hoverSong && np.source != .none, color: .white.opacity(0.6))
                    Text(np.artist.isEmpty ? "Putar sesuatu di Spotify / Music" : np.artist)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }
                .contentShape(Rectangle())
                .onHover { hoverSong = $0 }
                .onTapGesture { openSong() }
                .help(np.source == .none ? "" : "Buka di \(appName)")

                TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                    SeekBar(position: np.currentPosition(at: ctx.date),
                            duration: np.duration,
                            enabled: np.source != .none) { np.seek(to: $0) }
                }

                HStack(spacing: m.controlSpacing) {
                    ControlButton(icon: "backward.fill", size: 14) { np.previousTrack() }
                    ControlButton(icon: np.isPlaying ? "pause.fill" : "play.fill", size: 20) { np.playPause() }
                    ControlButton(icon: "forward.fill", size: 14) { np.nextTrack() }
                    Spacer(minLength: 4)
                    VolumeSlider(value: np.volume) { np.setVolume($0) }
                        .frame(minWidth: 52, maxWidth: 92)
                }
                .disabled(np.source == .none)
                .opacity(np.source == .none ? 0.35 : 1)
            }
        }
    }

    static func format(_ seconds: Double) -> String {
        let t = Int(seconds.rounded(.down))
        return String(format: "%d:%02d", t / 60, t % 60)
    }
}

struct CalendarCard: View {
    @EnvironmentObject var cal: CalendarManager
    @EnvironmentObject var rem: RemindersManager
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                VStack(alignment: .leading, spacing: 0) {
                    Text(ctx.date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)))
                        .font(.system(size: settings.notchSize.home.clockFont, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text(ctx.date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }

            AgendaList(maxItems: settings.notchSize.home.agendaItems,
                       showMoreLabel: settings.notchSize.home.showMoreLabel)
            Spacer(minLength: 0)
        }
        .onAppear {
            cal.refresh()
            rem.refresh()
        }
    }
}

struct EventRow: View {
    let event: EKEvent

    var body: some View {
        HStack(spacing: 7) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(Color(nsColor: event.calendar?.color ?? .systemBlue))
                .frame(width: 3, height: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title ?? "Tanpa judul")
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                Text(timeText)
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.55))
            }
        }
    }

    private var timeText: String {
        if event.isAllDay { return "Seharian" }
        let s = event.startDate.formatted(date: .omitted, time: .shortened)
        let e = event.endDate.formatted(date: .omitted, time: .shortened)
        return "\(s) – \(e)"
    }
}

// MARK: - Shelf

struct ShelfView: View {
    @EnvironmentObject var shelf: ShelfStore
    @EnvironmentObject var vm: NotchViewModel

    var body: some View {
        HStack(spacing: 8) {
            shelfContent
            AirDropZone(urls: shelf.items)
        }
    }

    @ViewBuilder
    private var shelfContent: some View {
        if shelf.items.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "tray.and.arrow.down.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(.white.opacity(vm.isDropTargeted ? 0.9 : 0.4))
                Text("Drag file ke sini buat disimpen sementara")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(Color.white.opacity(vm.isDropTargeted ? 0.6 : 0.2),
                                  style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
            )
        } else {
            HStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(shelf.items, id: \.self) { url in
                            ShelfItemView(url: url)
                        }
                    }
                    .padding(.horizontal, 6)
                    .frame(maxHeight: .infinity)
                }
                VStack {
                    ControlButton(icon: "trash", size: 13) { shelf.clear() }
                        .help("Kosongin shelf")
                }
                .padding(.trailing, 6)
            }
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(Color.white.opacity(vm.isDropTargeted ? 0.12 : 0.05))
            )
        }
    }
}

struct ShelfItemView: View {
    let url: URL
    @EnvironmentObject var shelf: ShelfStore
    @State private var hover = false

    var body: some View {
        VStack(spacing: 4) {
            FileThumbnail(url: url, size: 54)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            Text(url.lastPathComponent)
                .font(.system(size: 10, weight: .medium))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: 76)
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(hover ? 0.1 : 0)))
        .overlay(alignment: .topTrailing) {
            if hover {
                Button { shelf.remove(url) } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.white, .gray)
                }
                .buttonStyle(.plain)
            }
        }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture(count: 2) { NSWorkspace.shared.open(url) }
        .onDrag {
            // Kirim sebagai file URL biasa → Finder nyalin file aslinya (nama & isi tetap sama)
            let provider = NSItemProvider(object: url as NSURL)
            provider.suggestedName = url.lastPathComponent
            return provider
        }
        .contextMenu {
            Button("Buka") { NSWorkspace.shared.open(url) }
            Button("Tampilkan di Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Button("Kirim via AirDrop") { AirDrop.send([url]) }
            Divider()
            Button("Copy path") { FileActions.copyPath(url) }
            Button("Kompres jadi ZIP") {
                Task { if let out = await FileActions.zip(url) { shelf.add([out]) } }
            }
            if FileActions.isImage(url) {
                let ext = url.pathExtension.lowercased()
                if ext != "jpg" && ext != "jpeg" {
                    Button("Ubah ke JPG") {
                        Task { if let out = await FileActions.convertImage(url, to: .jpeg) { shelf.add([out]) } }
                    }
                }
                if ext != "png" {
                    Button("Ubah ke PNG") {
                        Task { if let out = await FileActions.convertImage(url, to: .png) { shelf.add([out]) } }
                    }
                }
            }
            Divider()
            Button("Hapus dari Shelf") { shelf.remove(url) }
        }
        .help(url.path)
    }
}

// MARK: - Mirror

struct MirrorView: View {
    @EnvironmentObject var camera: CameraManager
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16).fill(Color.white.opacity(0.05))
            switch camera.status {
            case .denied:
                VStack(spacing: 6) {
                    Image(systemName: "video.slash.fill").font(.system(size: 22))
                    Text("Akses kamera ditolak").font(.system(size: 12, weight: .medium))
                    Button("Buka Pengaturan") {
                        openSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.blue)
                }
                .foregroundStyle(.white.opacity(0.7))
            case .noCamera:
                Text("Kamera nggak ketemu").font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
            case .idle, .running:
                CameraPreview(session: camera.session, cornerRadius: 16,
                              running: camera.status == .running, mirrored: settings.mirrorFlip)
            }
        }
        .frame(maxWidth: 300)
        .frame(maxWidth: .infinity)
        .onAppear { camera.start() }
        .onDisappear { camera.stop() }
    }
}

struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession
    var cornerRadius: CGFloat
    var running: Bool
    var mirrored: Bool

    func makeNSView(context: Context) -> PreviewNSView {
        let v = PreviewNSView(session: session, cornerRadius: cornerRadius)
        v.mirrored = mirrored
        return v
    }

    func updateNSView(_ nsView: PreviewNSView, context: Context) {
        nsView.mirrored = mirrored
        nsView.applyMirroring()
    }
}

final class PreviewNSView: NSView {
    private let previewLayer: AVCaptureVideoPreviewLayer
    var mirrored = true

    init(session: AVCaptureSession, cornerRadius: CGFloat) {
        previewLayer = AVCaptureVideoPreviewLayer(session: session)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor.black.cgColor
        previewLayer.videoGravity = .resizeAspectFill
        layer?.addSublayer(previewLayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        previewLayer.frame = bounds
        CATransaction.commit()
        applyMirroring()
    }

    /// Biar kayak ngaca beneran (kiri-kanan dibalik)
    func applyMirroring() {
        guard let c = previewLayer.connection, c.isVideoMirroringSupported else { return }
        if c.automaticallyAdjustsVideoMirroring { c.automaticallyAdjustsVideoMirroring = false }
        if c.isVideoMirrored != mirrored { c.isVideoMirrored = mirrored }
    }
}

// MARK: - Komponen kecil

struct ArtworkView: View {
    var image: NSImage?
    var size: CGFloat
    var corner: CGFloat

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Color.white.opacity(0.1)
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.4))
                        .foregroundStyle(.white.opacity(0.5))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }
}

struct EqualizerView: View {
    var playing: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.1, paused: !playing)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 2) {
                ForEach(0..<4, id: \.self) { i in
                    Capsule()
                        .fill(Color.white)
                        .frame(width: 3, height: playing ? CGFloat(4 + 10 * abs(sin(t * 3.2 + Double(i) * 1.3))) : 3)
                }
            }
            .frame(height: 14)
            .animation(.easeInOut(duration: 0.1), value: t)
        }
    }
}

struct BatteryIcon: View {
    var percent: Int
    var charging: Bool

    var body: some View {
        HStack(spacing: 1) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3)
                    .stroke(Color.white.opacity(0.5), lineWidth: 1)
                    .frame(width: 24, height: 12)
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(fillColor)
                    .frame(width: max(2, 20 * CGFloat(percent) / 100), height: 8)
                    .padding(.leading, 2)
                if charging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.white)
                        .shadow(color: .black, radius: 1)
                        .frame(width: 24)
                }
            }
            RoundedRectangle(cornerRadius: 1)
                .fill(Color.white.opacity(0.5))
                .frame(width: 2, height: 4)
        }
    }

    private var fillColor: Color {
        if charging { return .green }
        return percent <= 20 ? .red : .white
    }
}

struct ControlButton: View {
    let icon: String
    let size: CGFloat
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size, weight: .semibold))
                .frame(width: 32, height: 32)
                .background(Circle().fill(Color.white.opacity(hover ? 0.14 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

private func openSettings(_ urlString: String) {
    if let url = URL(string: urlString) { NSWorkspace.shared.open(url) }
}

// MARK: - Progress bar yang bisa diklik / digeser

struct SeekBar: View {
    let position: Double
    let duration: Double
    let enabled: Bool
    let onSeek: (Double) -> Void

    @State private var dragFraction: Double?
    @State private var hover = false

    var body: some View {
        let fraction = dragFraction ?? (duration > 0 ? min(position / duration, 1) : 0)
        let shown = dragFraction.map { $0 * duration } ?? position
        let active = hover || dragFraction != nil

        VStack(spacing: 3) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.15))
                    Capsule().fill(Color.white)
                        .frame(width: max(0, geo.size.width * CGFloat(fraction)))
                    if active && enabled {
                        Circle()
                            .fill(Color.white)
                            .frame(width: 10, height: 10)
                            .offset(x: geo.size.width * CGFloat(fraction) - 5)
                    }
                }
                .frame(height: active && enabled ? 6 : 4)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { v in
                            guard enabled, duration > 0 else { return }
                            dragFraction = min(max(Double(v.location.x / geo.size.width), 0), 1)
                        }
                        .onEnded { v in
                            guard enabled, duration > 0 else { return }
                            let f = min(max(Double(v.location.x / geo.size.width), 0), 1)
                            onSeek(f * duration)
                            dragFraction = nil
                        }
                )
            }
            .frame(height: 12)
            .onHover { hover = $0 }
            .animation(.easeOut(duration: 0.12), value: active)

            HStack {
                Text(NowPlayingCard.format(shown))
                Spacer()
                Text("-" + NowPlayingCard.format(max(duration - shown, 0)))
            }
            .font(.system(size: 9, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(.white.opacity(0.5))
        }
    }
}

// MARK: - Slider volume (gaya tipis kayak progress bar)

struct VolumeSlider: View {
    let value: Double          // 0–100
    let onChange: (Double) -> Void

    @State private var dragValue: Double?

    var body: some View {
        let v = dragValue ?? value
        HStack(spacing: 5) {
            Image(systemName: v < 1 ? "speaker.slash.fill" : (v < 50 ? "speaker.wave.1.fill" : "speaker.wave.2.fill"))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.6))
                .frame(width: 16)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.15))
                    Capsule().fill(Color.white.opacity(0.85))
                        .frame(width: max(0, geo.size.width * CGFloat(v / 100)))
                }
                .frame(height: dragValue != nil ? 6 : 4)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { g in
                            let nv = min(max(Double(g.location.x / geo.size.width) * 100, 0), 100)
                            dragValue = nv
                            onChange(nv)
                        }
                        .onEnded { _ in dragValue = nil }
                )
            }
            .frame(height: 14)
        }
        .help("Volume \(Int(v.rounded()))%")
        .animation(.easeOut(duration: 0.12), value: dragValue != nil)
    }
}
