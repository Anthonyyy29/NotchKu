import AppKit
import SwiftUI
import LocalAuthentication
import UniformTypeIdentifiers

// MARK: - Vault foto (opsional, mati dari awal). File disembunyikan & dikunci Touch ID di app, TIDAK dienkripsi

@MainActor
final class VaultStore: ObservableObject {
    /// Terbaru dulu
    @Published private(set) var photos: [URL] = []
    @Published private(set) var isUnlocked = false
    /// true selama dialog Touch ID/password kebuka → notch nggak auto-nutup
    @Published private(set) var isAuthenticating = false
    /// Tulisan di bawah foto, key = nama file
    @Published private(set) var captions: [String: String] = [:]

    let root: URL
    private let authenticate: () async -> Bool
    /// Naik tiap lock() → hasil Touch ID yang telat (notch udah nutup) diabaikan
    private var generation = 0

    nonisolated static var defaultRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NotchKu/.vault", isDirectory: true)
    }

    nonisolated static func touchID() async -> Bool {
        (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "buka Vault")) ?? false
    }

    init(root: URL = VaultStore.defaultRoot, authenticate: @escaping () async -> Bool = VaultStore.touchID) {
        self.root = root
        self.authenticate = authenticate
    }

    /// Dipanggil pas fiturnya dinyalain — selama mati, folder Vault nggak dibuat
    func activate() {
        prepareFolder()
        reload()
        captions = (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: captionsFile))) ?? [:]
    }

    private var captionsFile: URL { root.appendingPathComponent(".captions.json") }

    func caption(for url: URL) -> String { captions[url.lastPathComponent] ?? "" }

    func setCaption(_ text: String, for url: URL) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        captions[url.lastPathComponent] = text.isEmpty ? nil : text
        saveCaptions()
    }

    private func saveCaptions() {
        do {
            try JSONEncoder().encode(captions).write(to: captionsFile, options: .atomic)
        } catch {
            NSLog("NotchKu: gagal nyimpen tulisan Vault: \(error)")
        }
    }

    /// Folder cuma buat akun ini (700), flag hidden, & Spotlight nggak ngindeks
    private func prepareFolder() {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
            var dir = root
            var values = URLResourceValues()
            values.isHidden = true
            try dir.setResourceValues(values)
            let marker = root.appendingPathComponent(".metadata_never_index")
            if !fm.fileExists(atPath: marker.path) { fm.createFile(atPath: marker.path, contents: nil) }
        } catch {
            NSLog("NotchKu: gagal nyiapin folder Vault: \(error)")
        }
    }

    func reload() {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.creationDateKey], options: [.skipsHiddenFiles])) ?? []
        func created(_ url: URL) -> Date {
            (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
        }
        photos = files.sorted { created($0) > created($1) }
    }

    /// Salin gambar ke vault (file asli tetap). Yang bukan gambar diabaikan.
    func add(_ urls: [URL]) {
        for url in urls {
            guard let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image) else { continue }
            let dest = root.appendingPathComponent(UUID().uuidString).appendingPathExtension(url.pathExtension)
            do {
                try FileManager.default.copyItem(at: url, to: dest)
                // salinan bawa tanggal & flag file asli → set ulang biar "terbaru dulu" & nggak ketutup
                var copy = dest
                var values = URLResourceValues()
                values.creationDate = Date()
                values.isHidden = false
                try copy.setResourceValues(values)
            } catch {
                NSLog("NotchKu: gagal nyalin ke Vault: \(error)")
            }
        }
        reload()
    }

    /// Hapus permanen — sengaja bukan ke Trash biar fotonya nggak nongol di sana
    func delete(_ url: URL) {
        guard url.deletingLastPathComponent().standardizedFileURL == root.standardizedFileURL else { return }
        do {
            try FileManager.default.removeItem(at: url)
            if captions.removeValue(forKey: url.lastPathComponent) != nil { saveCaptions() }
        } catch {
            NSLog("NotchKu: gagal hapus dari Vault: \(error)")
        }
        reload()
    }

    func unlock() async {
        guard !isAuthenticating else { return }
        isAuthenticating = true
        defer { isAuthenticating = false }
        let started = generation
        let ok = await authenticate()
        if ok && started == generation { isUnlocked = true }
    }

    func lock() {
        generation += 1
        isUnlocked = false
    }
}

// MARK: - Tab Vault (polaroid)

struct VaultView: View {
    @EnvironmentObject var vault: VaultStore
    @EnvironmentObject var vm: NotchViewModel
    @State private var opened: URL?

    var body: some View {
        if !vault.isUnlocked {
            VStack(spacing: 8) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
                Button { Task { await vault.unlock() } } label: {
                    Label("Buka pakai Touch ID", systemImage: "touchid")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 12)
                        .frame(height: 26)
                        .background(Capsule().fill(Color.white.opacity(0.12)))
                }
                .buttonStyle(.plain)
                .disabled(vault.isAuthenticating)
            }
            .onAppear {
                opened = nil
                // langsung minta Touch ID — tapi jangan pas notch lagi animasi nutup
                if vm.isExpanded { Task { await vault.unlock() } }
            }
        } else if let opened {
            VaultInspect(url: opened) { self.opened = nil }
                .id(opened)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(Array(vault.photos.enumerated()), id: \.element) { i, url in
                        PolaroidCard(url: url, tilt: i.isMultiple(of: 2) ? -2.5 : 2) { opened = url }
                    }
                    addButton
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxHeight: .infinity)
            }
        }
    }

    private var addButton: some View {
        Button(action: pickPhotos) {
            Image(systemName: "plus")
                .font(.system(size: 13, weight: .bold))
                .frame(width: 30, height: 30)
                .background(Circle().fill(Color.white.opacity(0.14)))
        }
        .buttonStyle(.plain)
        .help("Tambah foto")
    }

    private func pickPhotos() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.prompt = "Simpen ke Vault"
        NSApp.activate() // biar pemilih file muncul di depan
        let vault = self.vault
        panel.begin { response in
            if response == .OK { vault.add(panel.urls) }
        }
    }
}

/// Foto berbingkai putih di deretan. Klik = buka, klik kanan = hapus.
private struct PolaroidCard: View {
    let url: URL
    let tilt: Double
    let open: () -> Void
    @EnvironmentObject var vault: VaultStore

    var body: some View {
        VaultImage(url: url, maxPixels: 400, fill: true)
            .frame(width: 104, height: 104)
            .clipped()
            .padding([.horizontal, .top], 6)
            .padding(.bottom, 20)
            .background(RoundedRectangle(cornerRadius: 3).fill(Color(white: 0.97)))
            .shadow(color: .black.opacity(0.5), radius: 4, y: 2)
            .rotationEffect(.degrees(tilt))
            .contentShape(Rectangle())
            .onTapGesture(perform: open)
            .contextMenu {
                Button("Hapus", role: .destructive) { vault.delete(url) }
            }
    }
}

/// Foto besar: latar blur dari foto itu sendiri, polaroid yang bisa di-zoom, tulisan di sampingnya
private struct VaultInspect: View {
    let url: URL
    let close: () -> Void
    @EnvironmentObject var vault: VaultStore
    @State private var draft = ""
    // Selalu TextField (bukan Text yang berubah): panel notch cuma jadi key kalau yang diklik kolom teks
    @FocusState private var focused: Bool
    @State private var zoom: CGFloat = 1
    @State private var zoomMonitor: Any?
    @State private var pan: CGSize = .zero
    @GestureState private var dragging: CGSize = .zero

    private var added: String {
        let date = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
        return date.formatted(.dateTime.day().month(.abbreviated).year())
    }

    var body: some View {
        GeometryReader { geo in
            let photoHeight = max(60, geo.size.height - 40)
            ZStack {
                VaultImage(url: url, maxPixels: 200, fill: true)
                    .blur(radius: 28)
                    .opacity(0.55)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                    .contentShape(Rectangle())
                    .onTapGesture(perform: close)

                // sedikit pink biar hangat
                RadialGradient(colors: [Color.pink.opacity(0.28), .clear], center: .bottomLeading,
                               startRadius: 10, endRadius: geo.size.width * 0.6)
                    .allowsHitTesting(false)

                HStack(spacing: 22) {
                    photo
                        .frame(maxHeight: photoHeight) // lebar ngikutin foto, bingkai nggak melar
                        .padding([.horizontal, .top], 5)
                        .padding(.bottom, 12)
                        .background(RoundedRectangle(cornerRadius: 2).fill(Color(white: 0.97)))
                        .overlay(alignment: .top) { tape.offset(y: -7) }
                        .shadow(color: .black.opacity(0.6), radius: 8, y: 3)
                        .rotationEffect(.degrees(-2))
                    VStack(alignment: .leading, spacing: 6) {
                        TextField("", text: $draft, axis: .vertical)
                            .textFieldStyle(.plain)
                            .font(.custom("Bradley Hand", size: 19).bold())
                            .lineLimit(1...4)
                            .focused($focused)
                            .onChange(of: focused) { _, now in if !now { vault.setCaption(draft, for: url) } }
                        HStack(spacing: 6) {
                            Image(systemName: "heart.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(Color.pink)
                            Text(added)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.white.opacity(0.45))
                        }
                    }
                    .frame(maxWidth: min(240, geo.size.width * 0.38), alignment: .leading)
                    .overlay(alignment: .topTrailing) {
                        Image(systemName: "sparkle")
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.7))
                            .offset(x: 10, y: -10)
                            .allowsHitTesting(false)
                    }
                }
                .frame(maxWidth: .infinity)

                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.black.opacity(0.35)))
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(8)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .onAppear {
            draft = vault.caption(for: url)
            // MagnifyGesture SwiftUI nggak kebagian event cubit di panel notch → tangkep langsung dari AppKit.
            // Cubit = zoom; geser dua jari atas/bawah = zoom juga (cadangan).
            zoomMonitor = NSEvent.addLocalMonitorForEvents(matching: [.magnify, .scrollWheel]) { event in
                let factor = event.type == .magnify
                    ? 1 + event.magnification
                    : 1 - event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.01 : 0.1)
                setZoom(zoom * factor)
                return nil
            }
        }
        .onDisappear {
            if let zoomMonitor { NSEvent.removeMonitor(zoomMonitor) }
            vault.setCaption(draft, for: url) // notch nutup waktu lagi ngetik → tetap kesimpen
        }
    }

    /// Selotip washi di atas polaroid
    private var tape: some View {
        Rectangle()
            .fill(Color.pink.opacity(0.55))
            .overlay(Rectangle().stroke(Color.white.opacity(0.25), lineWidth: 0.5))
            .frame(width: 48, height: 14)
            .rotationEffect(.degrees(-6))
            .allowsHitTesting(false)
    }

    private func setZoom(_ value: CGFloat) {
        zoom = min(max(value, 1), 5)
        if zoom == 1 { pan = .zero }
    }

    /// Klik dua kali buat zoom, geser kalau lagi di-zoom (cubit/scroll lewat monitor di atas)
    private var photo: some View {
        VaultImage(url: url, maxPixels: nil, fill: false)
            .scaleEffect(zoom)
            .offset(x: pan.width + dragging.width, y: pan.height + dragging.height)
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                    zoom = zoom > 1 ? 1 : 2.5
                    pan = .zero
                }
            }
            .gesture(
                DragGesture()
                    .updating($dragging) { value, state, _ in if zoom > 1 { state = value.translation } }
                    .onEnded { value in
                        if zoom > 1 { pan.width += value.translation.width; pan.height += value.translation.height }
                    }
            )
    }
}

/// Gambar dari file, dibaca di background. maxPixels nil = ukuran penuh. fill false = pas di bingkai, tanpa latar.
private struct VaultImage: View {
    let url: URL
    let maxPixels: CGFloat?
    let fill: Bool
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            if fill { Color.black.opacity(0.08) }
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: fill ? .fill : .fit)
            }
        }
        .task(id: url) {
            let url = url
            guard let data = await Task.detached(operation: { try? Data(contentsOf: url) }).value else { return }
            image = maxPixels.map { ClipboardManager.thumbnail(from: data, maxPixels: $0) } ?? NSImage(data: data)
        }
    }
}
