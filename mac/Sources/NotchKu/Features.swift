import AppKit
import SwiftUI
import ImageIO
import QuickLookThumbnailing
import UniformTypeIdentifiers

// MARK: - Screenshot otomatis masuk Shelf

/// Mantau screenshot baru lewat Spotlight (atribut kMDItemIsScreenCapture).
@MainActor
final class ScreenshotWatcher: NSObject {
    var onNewScreenshot: ((URL) -> Void)?

    private var query: NSMetadataQuery?
    private var known = Set<String>()

    func setEnabled(_ on: Bool) {
        if on { start() } else { stop() }
    }

    private func start() {
        guard query == nil else { return }
        let q = NSMetadataQuery()
        // Cuma screenshot yang dibikin setelah fitur ini nyala
        q.predicate = NSPredicate(format: "kMDItemIsScreenCapture == 1 AND kMDItemFSCreationDate >= %@",
                                  Date() as NSDate)
        q.searchScopes = [NSMetadataQueryLocalComputerScope]
        NotificationCenter.default.addObserver(self, selector: #selector(didUpdate(_:)),
                                               name: .NSMetadataQueryDidUpdate, object: q)
        NotificationCenter.default.addObserver(self, selector: #selector(didGather(_:)),
                                               name: .NSMetadataQueryDidFinishGathering, object: q)
        query = q
        q.start()
    }

    private func stop() {
        guard let q = query else { return }
        q.stop()
        NotificationCenter.default.removeObserver(self, name: .NSMetadataQueryDidUpdate, object: q)
        NotificationCenter.default.removeObserver(self, name: .NSMetadataQueryDidFinishGathering, object: q)
        query = nil
    }

    @objc private func didGather(_ note: Notification) {
        guard let q = query else { return }
        q.disableUpdates()
        for case let item as NSMetadataItem in q.results {
            if let path = item.value(forAttribute: NSMetadataItemPathKey) as? String { known.insert(path) }
        }
        q.enableUpdates()
    }

    @objc private func didUpdate(_ note: Notification) {
        let info = note.userInfo ?? [:]
        let added = info[NSMetadataQueryUpdateAddedItemsKey] as? [NSMetadataItem] ?? []
        let changed = info[NSMetadataQueryUpdateChangedItemsKey] as? [NSMetadataItem] ?? []
        for item in added + changed {
            guard let path = item.value(forAttribute: NSMetadataItemPathKey) as? String,
                  !known.contains(path) else { continue }
            let url = URL(fileURLWithPath: path)
            // file sementara (".Screenshot…") dilewatin
            guard !url.lastPathComponent.hasPrefix("."),
                  FileManager.default.fileExists(atPath: path) else { continue }
            known.insert(path)
            onNewScreenshot?(url)
        }
    }
}

// MARK: - AirDrop

enum AirDrop {
    @MainActor
    @discardableResult
    static func send(_ urls: [URL]) -> Bool {
        guard !urls.isEmpty,
              let service = NSSharingService(named: .sendViaAirDrop),
              service.canPerform(withItems: urls) else { return false }
        NSApp.activate() // biar jendela AirDrop muncul di depan
        service.perform(withItems: urls)
        return true
    }
}

/// Tombol AirDrop di Shelf: klik = kirim semua file di shelf, atau drop file langsung ke sini
struct AirDropZone: View {
    let urls: [URL]
    @State private var targeted = false
    @State private var hover = false

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.system(size: 16, weight: .semibold))
            Text("AirDrop")
                .font(.system(size: 9, weight: .semibold))
        }
        .foregroundStyle(targeted ? Color.black : Color.white.opacity(urls.isEmpty ? 0.5 : 0.9))
        .frame(width: 64)
        .frame(maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(targeted ? Color(red: 0.2, green: 0.6, blue: 1.0) : Color.white.opacity(hover ? 0.14 : 0.08))
        )
        .scaleEffect(targeted ? 1.05 : 1)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: targeted)
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture { AirDrop.send(urls) }
        .onDrop(of: [UTType.fileURL], isTargeted: $targeted) { providers in
            Self.loadURLs(providers) { AirDrop.send($0) }
            return true
        }
        .help(urls.isEmpty ? "Drop file ke sini buat kirim via AirDrop" : "Kirim semua file di Shelf via AirDrop, atau drop file ke sini")
    }

    /// Penampung hasil dari beberapa thread (dikunci pakai NSLock)
    private final class Collector: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [URL] = []
        func add(_ url: URL) { lock.lock(); items.append(url); lock.unlock() }
        var urls: [URL] { lock.lock(); defer { lock.unlock() }; return items }
    }

    static func loadURLs(_ providers: [NSItemProvider], completion: @escaping @MainActor ([URL]) -> Void) {
        let group = DispatchGroup()
        let collector = Collector()
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            group.enter()
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                if let url { collector.add(ShelfStore.normalize(url)) }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            MainActor.assumeIsolated { completion(collector.urls) }
        }
    }
}

// MARK: - Thumbnail file (gambar beneran, bukan cuma ikon)

struct FileThumbnail: View {
    let url: URL
    let size: CGFloat
    @State private var thumb: NSImage?

    private static let cache = NSCache<NSURL, NSImage>()

    var body: some View {
        Group {
            if let thumb {
                Image(nsImage: thumb)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable()
            }
        }
        .frame(width: size, height: size)
        .task(id: url) {
            if let cached = Self.cache.object(forKey: url as NSURL) {
                thumb = cached
                return
            }
            let request = QLThumbnailGenerator.Request(
                fileAt: url,
                size: CGSize(width: size, height: size),
                scale: NSScreen.main?.backingScaleFactor ?? 2,
                representationTypes: .thumbnail
            )
            if let rep = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) {
                let image = rep.nsImage
                Self.cache.setObject(image, forKey: url as NSURL)
                thumb = image
            }
        }
    }
}
