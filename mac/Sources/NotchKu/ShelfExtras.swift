import AppKit
import ImageIO
import UniformTypeIdentifiers

// MARK: - Pantau folder Downloads

/// Ngasih tau waktu ada file baru yang selesai di-download ke ~/Downloads.
/// File yang masih proses (.crdownload, .download, .part, dll.) ditunggu sampai selesai.
@MainActor
final class DownloadsWatcher {
    var onNewFile: ((URL) -> Void)?

    private let folder: URL?
    private let read: @Sendable (URL) -> (names: [String], fd: Int32)
    private var source: DispatchSourceFileSystemObject?
    /// Ada selama foldernya masih dibuka di belakang
    private var opening: UUID?
    private var known = Set<String>()
    private var checking = Set<String>()
    private var ignored: [String: Date] = [:]

    init(folder: URL? = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first,
         read: @escaping @Sendable (URL) -> (names: [String], fd: Int32) = DownloadsWatcher.read) {
        self.folder = folder
        self.read = read
    }

    @Sendable nonisolated static func read(_ dir: URL) -> (names: [String], fd: Int32) { (listing(dir), open(dir.path, O_EVTONLY)) }

    /// Abaikan file/folder tertentu untuk sementara (dipakai Media Downloader biar nggak dobel notif/Shelf)
    func ignore(_ name: String, for seconds: TimeInterval = 15, now: Date = Date()) {
        ignored[name] = now.addingTimeInterval(seconds)
    }

    func shouldIgnore(_ name: String, now: Date = Date()) -> Bool {
        guard let expiry = ignored[name] else { return false }
        if expiry > now { return true }
        ignored.removeValue(forKey: name)
        return false
    }

    private static let partialExtensions: Set<String> = [
        "crdownload", "download", "part", "partial", "tmp", "opdownload", "filepart", "aria2",
    ]

    func setEnabled(_ on: Bool) {
        if on { start() } else { stop() }
    }

    private func start() {
        guard source == nil, opening == nil, let folder else { return }
        let id = UUID(), read = read
        opening = id
        // selama izin Downloads belum dijawab, macOS menahan yang membaca → jangan sampai notch-nya ikut ketahan
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let (names, fd) = read(folder)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.opening == id else { // keburu dimatikan
                        if fd >= 0 { close(fd) }
                        return
                    }
                    self.opening = nil
                    self.known = Set(names)
                    self.watch(fd)
                }
            }
        }
    }

    private func watch(_ fd: Int32) {
        guard fd >= 0 else {
            NSLog("NotchKu: nggak bisa mantau folder Downloads (izin?)")
            return
        }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .link],
                                                            queue: .main)
        src.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.scan() }
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        source = src
    }

    private func stop() {
        opening = nil
        source?.cancel()
        source = nil
    }

    nonisolated private static func listing(_ dir: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { !$0.hasPrefix(".") }
    }

    private func isPartial(_ name: String) -> Bool {
        Self.partialExtensions.contains((name as NSString).pathExtension.lowercased())
    }

    private func scan() {
        guard let folder else { return }
        let now = Date()
        ignored = ignored.filter { $0.value > now }
        let names = Self.listing(folder)
        for name in names where !known.contains(name) && !checking.contains(name) && !isPartial(name) {
            if shouldIgnore(name, now: now) {
                known.insert(name)
                continue
            }
            checking.insert(name)
            waitUntilStable(folder.appendingPathComponent(name), name: name, lastSize: -1, tries: 0)
        }
        // nama yang hilang/di-rename dilupain, biar kalau muncul lagi kedeteksi
        known = known.intersection(names).union(names.filter { isPartial($0) })
    }

    /// Tunggu ukuran file berhenti berubah (download beneran selesai)
    private func waitUntilStable(_ url: URL, name: String, lastSize: Int64, tries: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
                guard let size = (attrs?[.size] as? NSNumber)?.int64Value else {
                    self.checking.remove(name) // file-nya udah nggak ada
                    return
                }
                if size == lastSize || tries >= 30 {
                    self.checking.remove(name)
                    self.known.insert(name)
                    self.onNewFile?(url)
                } else {
                    self.waitUntilStable(url, name: name, lastSize: size, tries: tries + 1)
                }
            }
        }
    }
}

// MARK: - Aksi cepat file di Shelf

enum FileActions {
    static func isImage(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .image)
    }

    static func copyPath(_ url: URL) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(url.path, forType: .string)
    }

    /// Kompres jadi ZIP di folder yang sama (atau Downloads kalau folder-nya nggak bisa ditulis)
    static func zip(_ url: URL) async -> URL? {
        let dest = uniqueURL(in: outputFolder(for: url), name: url.lastPathComponent, ext: "zip")
        return await Task.detached(priority: .userInitiated) { () -> URL? in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            p.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", url.path, dest.path]
            do {
                try p.run()
                p.waitUntilExit()
                return p.terminationStatus == 0 ? dest : nil
            } catch {
                return nil
            }
        }.value
    }

    /// Ubah gambar ke JPG / PNG (file asli nggak diubah, hasilnya file baru di sebelahnya)
    static func convertImage(_ url: URL, to type: UTType) async -> URL? {
        let ext = type == .jpeg ? "jpg" : (type.preferredFilenameExtension ?? "png")
        let base = url.deletingPathExtension().lastPathComponent
        let dest = uniqueURL(in: outputFolder(for: url), name: base, ext: ext)
        return await Task.detached(priority: .userInitiated) { () -> URL? in
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                  var image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
            // JPG nggak punya transparansi → tempel di atas latar putih
            if type == .jpeg, let flat = flatten(image) { image = flat }
            guard let out = CGImageDestinationCreateWithURL(dest as CFURL, type.identifier as CFString, 1, nil)
            else { return nil }
            let props: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.9]
            CGImageDestinationAddImage(out, image, props as CFDictionary)
            return CGImageDestinationFinalize(out) ? dest : nil
        }.value
    }

    private static func flatten(_ image: CGImage) -> CGImage? {
        let w = image.width, h = image.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    private static func outputFolder(for url: URL) -> URL {
        let dir = url.deletingLastPathComponent()
        if FileManager.default.isWritableFile(atPath: dir.path) { return dir }
        return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? dir
    }

    /// "foto.jpg" udah ada → "foto 2.jpg", dst.
    private static func uniqueURL(in dir: URL, name: String, ext: String) -> URL {
        var candidate = dir.appendingPathComponent(name).appendingPathExtension(ext)
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(name) \(n)").appendingPathExtension(ext)
            n += 1
        }
        return candidate
    }
}
