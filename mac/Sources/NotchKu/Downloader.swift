import Darwin
import Foundation
import SwiftUI

// MARK: - Abstraksi proses CLI & jaringan (biar bisa di-unit-test)

protocol RunningProcess: AnyObject, Sendable {
    func terminate()
    func terminateImmediately()
}

extension RunningProcess {
    func terminateImmediately() { terminate() }
}

struct ProcessResult: Sendable {
    let exitCode: Int32
    let stdout: String
    let stderr: String
}

protocol ProcessRunning: Sendable {
    func run(
        executable: URL,
        arguments: [String],
        onLine: @escaping @Sendable (String) -> Void,
        onStarted: @escaping @Sendable (RunningProcess) -> Void
    ) async throws -> ProcessResult
}

protocol DownloaderNetworkFetching: Sendable {
    func fetchData(from url: URL) async throws -> Data
}

private final class SystemProcessHandle: RunningProcess, @unchecked Sendable {
    private let pid: pid_t
    private let lock = NSLock()
    private var finished = false
    private var killed = false

    init(pid: pid_t) {
        self.pid = pid
    }

    func markFinished() {
        lock.withLock { finished = true }
    }

    func terminate() {
        let shouldSignal = lock.withLock { () -> Bool in
            guard !finished, !killed else { return false }
            killed = true
            return true
        }
        guard shouldSignal, pid > 0 else { return }
        // Kirim ke seluruh process group (yt-dlp + anak ffmpeg)
        _ = Darwin.kill(-pid, SIGTERM)
        let pgid = pid
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self else { return }
            let stillAlive = self.lock.withLock { !self.finished }
            if stillAlive {
                _ = Darwin.kill(-pgid, SIGKILL)
            }
        }
    }

    func terminateImmediately() {
        let stillAlive = lock.withLock { () -> Bool in
            guard !finished else { return false }
            killed = true
            return true
        }
        guard stillAlive, pid > 0 else { return }
        _ = Darwin.kill(-pid, SIGTERM)
        _ = Darwin.kill(-pid, SIGKILL)
    }
}

private final class LineBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()
    private var full = Data()
    private let onLine: @Sendable (String) -> Void

    init(onLine: @escaping @Sendable (String) -> Void) {
        self.onLine = onLine
    }

    func append(_ data: Data) {
        guard !data.isEmpty else { return }
        var lines: [String] = []
        lock.lock()
        full.append(data)
        buffer.append(data)
        while let idx = buffer.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
            let chunk = buffer.prefix(upTo: idx)
            buffer.removeSubrange(...idx)
            if let s = String(data: chunk, encoding: .utf8), !s.isEmpty {
                lines.append(s)
            }
        }
        lock.unlock()
        for line in lines { onLine(line) }
    }

    func finish() -> String {
        lock.lock()
        let leftover = buffer
        buffer.removeAll()
        let all = full
        lock.unlock()
        if !leftover.isEmpty, let s = String(data: leftover, encoding: .utf8), !s.isEmpty {
            onLine(s)
        }
        return String(data: all, encoding: .utf8) ?? ""
    }
}

struct SystemProcessRunner: ProcessRunning {
    func run(
        executable: URL,
        arguments: [String],
        onLine: @escaping @Sendable (String) -> Void,
        onStarted: @escaping @Sendable (RunningProcess) -> Void
    ) async throws -> ProcessResult {
        try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                var outFds: [Int32] = [-1, -1]
                var errFds: [Int32] = [-1, -1]
                guard Darwin.pipe(&outFds) == 0 else {
                    cont.resume(throwing: POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO))
                    return
                }
                guard Darwin.pipe(&errFds) == 0 else {
                    Darwin.close(outFds[0]); Darwin.close(outFds[1])
                    cont.resume(throwing: POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO))
                    return
                }

                var fileActions: posix_spawn_file_actions_t?
                posix_spawn_file_actions_init(&fileActions)
                posix_spawn_file_actions_adddup2(&fileActions, outFds[1], STDOUT_FILENO)
                posix_spawn_file_actions_adddup2(&fileActions, errFds[1], STDERR_FILENO)
                posix_spawn_file_actions_addclose(&fileActions, outFds[0])
                posix_spawn_file_actions_addclose(&fileActions, outFds[1])
                posix_spawn_file_actions_addclose(&fileActions, errFds[0])
                posix_spawn_file_actions_addclose(&fileActions, errFds[1])

                var attrs: posix_spawnattr_t?
                posix_spawnattr_init(&attrs)
                // Jalankan anak di process group sendiri (pgid == pid) biar kill(-pid, ...) ikut bersihin anak ffmpeg
                posix_spawnattr_setflags(&attrs, Int16(POSIX_SPAWN_SETPGROUP))
                posix_spawnattr_setpgroup(&attrs, 0)

                var env = ProcessInfo.processInfo.environment
                let extra = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
                env["PATH"] = env["PATH"].map { "\(extra):\($0)" } ?? extra
                env["PYTHONUNBUFFERED"] = "1"

                let argvStrings = [executable.path] + arguments
                let envStrings = env.map { "\($0.key)=\($0.value)" }
                var argv: [UnsafeMutablePointer<CChar>?] = argvStrings.map { strdup($0) } + [nil]
                var envp: [UnsafeMutablePointer<CChar>?] = envStrings.map { strdup($0) } + [nil]

                var pid: pid_t = 0
                let spawnStatus = posix_spawn(&pid, executable.path, &fileActions, &attrs, &argv, &envp)

                for ptr in argv where ptr != nil { free(ptr) }
                for ptr in envp where ptr != nil { free(ptr) }
                posix_spawn_file_actions_destroy(&fileActions)
                posix_spawnattr_destroy(&attrs)

                Darwin.close(outFds[1])
                Darwin.close(errFds[1])

                guard spawnStatus == 0 else {
                    Darwin.close(outFds[0])
                    Darwin.close(errFds[0])
                    cont.resume(throwing: POSIXError(POSIXErrorCode(rawValue: spawnStatus) ?? .ENOENT))
                    return
                }

                let handle = SystemProcessHandle(pid: pid)
                onStarted(handle)

                let outBuf = LineBuffer(onLine: onLine)
                let errBuf = LineBuffer(onLine: onLine)
                let readGroup = DispatchGroup()

                func drain(fd: Int32, into buf: LineBuffer) {
                    readGroup.enter()
                    DispatchQueue.global(qos: .userInitiated).async {
                        var chunk = [UInt8](repeating: 0, count: 4096)
                        while true {
                            let n = Darwin.read(fd, &chunk, chunk.count)
                            if n > 0 {
                                buf.append(Data(chunk[0..<n]))
                            } else if n < 0 && errno == EINTR {
                                continue
                            } else {
                                break
                            }
                        }
                        Darwin.close(fd)
                        readGroup.leave()
                    }
                }

                drain(fd: outFds[0], into: outBuf)
                drain(fd: errFds[0], into: errBuf)

                var status: Int32 = 0
                while Darwin.waitpid(pid, &status, 0) < 0 && errno == EINTR {}
                handle.markFinished()
                readGroup.wait()

                let exitCode: Int32
                if (status & 0x7f) == 0 {
                    exitCode = (status >> 8) & 0xff
                } else {
                    exitCode = 128 + (status & 0x7f)
                }

                let stdout = outBuf.finish()
                let stderr = errBuf.finish()
                cont.resume(returning: ProcessResult(exitCode: exitCode, stdout: stdout, stderr: stderr))
            }
        }
    }
}

struct SystemNetworkFetcher: DownloaderNetworkFetching {
    func fetchData(from url: URL) async throws -> Data {
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko)", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        return data
    }
}

// MARK: - Model item & prompt playlist

struct DownloadItem: Identifiable, Equatable {
    enum Status: Equatable {
        case queued
        case preparing
        case downloading(Double?)
        case processing
        case completed([URL])
        case failed(String)

        var isRunning: Bool {
            switch self {
            case .preparing, .downloading, .processing: return true
            default: return false
            }
        }

        var isFinished: Bool {
            switch self {
            case .completed, .failed: return true
            default: return false
            }
        }
    }

    let id: UUID
    let platform: DownloadPlatform
    let sourceURL: URL
    var title: String
    var subtitle: String
    let format: YouTubeFormat
    var status: Status
    let batchFolderName: String?
    let spotifyMeta: SpotifyTrackMeta?

    init(
        id: UUID = UUID(),
        platform: DownloadPlatform,
        sourceURL: URL,
        title: String,
        subtitle: String = "",
        format: YouTubeFormat = .video,
        status: Status = .queued,
        batchFolderName: String? = nil,
        spotifyMeta: SpotifyTrackMeta? = nil
    ) {
        self.id = id
        self.platform = platform
        self.sourceURL = sourceURL
        self.title = title
        self.subtitle = subtitle
        self.format = format
        self.status = status
        self.batchFolderName = batchFolderName
        self.spotifyMeta = spotifyMeta
    }
}

struct PendingPlaylistPrompt: Identifiable, Equatable {
    let id: UUID
    let platform: DownloadPlatform
    let title: String
    let itemCount: Int
    let truncatedAt100: Bool
    let canDownloadSingleVideo: Bool
}

// MARK: - Manager utama Media Downloader

@MainActor
final class DownloaderManager: ObservableObject {
    @Published private(set) var items: [DownloadItem] = []
    @Published private(set) var pendingPrompt: PendingPlaylistPrompt?
    @Published private(set) var isInspectingLink = false
    @Published private(set) var inputError: String?
    @Published private(set) var tools: ResolvedTools
    @Published var selectedYouTubeFormat: YouTubeFormat = .video
    @Published var isEditingInput = false

    var cookiesPath: String = ""
    var downloadsDirectory: URL
    var onWillPlaceFile: ((String) -> Void)?
    var onCompleted: (([URL]) -> Void)?

    private struct PromptPayload {
        let prompt: PendingPlaylistPrompt
        let singleItem: DownloadItem?
        let playlistItems: [DownloadItem]
    }

    private let runner: ProcessRunning
    private let network: DownloaderNetworkFetching
    private var promptPayload: PromptPayload?
    private var inspectTask: Task<Void, Never>?
    private var inspectProcess: RunningProcess?
    private var inspectGeneration = 0
    private var workerTask: Task<Void, Never>?
    private var currentItemID: UUID?
    private var currentProcess: RunningProcess?
    private var currentStagingDir: URL?
    private var cancelledIDs = Set<UUID>()
    private var batchResolvedFolders: [String: URL] = [:]
    private var notifiedBatchKeys = Set<String>()

    init(
        tools: ResolvedTools? = nil,
        runner: ProcessRunning = SystemProcessRunner(),
        network: DownloaderNetworkFetching = SystemNetworkFetcher(),
        downloadsDirectory: URL? = nil
    ) {
        self.tools = tools ?? ToolLocator.resolve()
        self.runner = runner
        self.network = network
        self.downloadsDirectory = downloadsDirectory
            ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Downloads", isDirectory: true)
    }

    var isConfirming: Bool { pendingPrompt != nil }

    var isActive: Bool {
        isInspectingLink || items.contains(where: { $0.status.isRunning })
    }

    var activeItem: DownloadItem? {
        items.first(where: { $0.status.isRunning })
    }

    var activeProgress: Double? {
        guard let item = activeItem else { return nil }
        if case .downloading(let p) = item.status { return p }
        return nil
    }

    var pendingCount: Int {
        items.filter { !$0.status.isFinished }.count
    }

    var hasFinishedItems: Bool {
        items.contains(where: { $0.status.isFinished })
    }

    func refreshTools() {
        tools = ToolLocator.resolve()
    }

    func clearError() {
        inputError = nil
    }

    func submit(_ raw: String, format: YouTubeFormat? = nil) {
        inputError = nil
        guard let parsed = DownloadURLParser.parse(raw) else {
            inputError = "Link harus dari Spotify, YouTube, atau Instagram."
            return
        }
        guard tools.ytDlp != nil else {
            inputError = "yt-dlp belum terpasang. Jalankan: brew install yt-dlp gallery-dl"
            return
        }

        let ytFormat = format ?? selectedYouTubeFormat

        switch parsed.platform {
        case .youtube:
            if let playlistID = parsed.youtubePlaylistID, !parsed.isYouTubeRadioMix {
                inspectYouTubePlaylist(parsed: parsed, playlistID: playlistID, format: ytFormat)
            } else {
                let title = parsed.youtubeVideoID.map { "YouTube (\($0))" } ?? "Video YouTube"
                let item = DownloadItem(
                    platform: .youtube,
                    sourceURL: parsed.canonicalURL,
                    title: title,
                    subtitle: ytFormat.shortLabel,
                    format: ytFormat
                )
                enqueue([item])
            }

        case .spotify:
            guard let kind = parsed.spotifyKind, let id = parsed.spotifyID else {
                inputError = "Link Spotify tidak dikenali."
                return
            }
            if kind == .track {
                let item = DownloadItem(
                    platform: .spotify,
                    sourceURL: parsed.canonicalURL,
                    title: "Lagu Spotify",
                    subtitle: "MP3",
                    format: .audio
                )
                enqueue([item])
            } else {
                inspectSpotifyCollection(parsed: parsed, kind: kind, id: id)
            }

        case .instagram:
            let label = parsed.instagramKind == .reel ? "Reels Instagram" : "Postingan Instagram"
            let item = DownloadItem(
                platform: .instagram,
                sourceURL: parsed.canonicalURL,
                title: label,
                subtitle: "Instagram",
                format: .video
            )
            enqueue([item])
        }
    }

    func confirmPlaylist(downloadAll: Bool) {
        guard let payload = promptPayload else { return }
        promptPayload = nil
        pendingPrompt = nil
        if downloadAll {
            enqueue(payload.playlistItems)
        } else if let single = payload.singleItem {
            enqueue([single])
        }
    }

    func cancelPlaylistPrompt() {
        promptPayload = nil
        pendingPrompt = nil
    }

    func cancel(_ id: UUID) {
        cancelledIDs.insert(id)
        if currentItemID == id {
            currentProcess?.terminate()
            currentProcess = nil
            cleanupCurrentStaging()
        }
        items.removeAll { $0.id == id }
    }

    func retry(_ id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        cancelledIDs.remove(id)
        items[idx].status = .queued
        processQueueIfNeeded()
    }

    func remove(_ id: UUID) {
        if currentItemID == id {
            cancel(id)
        } else {
            items.removeAll { $0.id == id }
        }
    }

    func clearFinished() {
        items.removeAll { $0.status.isFinished }
    }

    func shutdown() {
        inspectGeneration += 1
        inspectTask?.cancel()
        inspectTask = nil
        inspectProcess?.terminateImmediately()
        inspectProcess = nil
        isInspectingLink = false
        promptPayload = nil
        pendingPrompt = nil
        if let id = currentItemID {
            cancelledIDs.insert(id)
        }
        workerTask?.cancel()
        workerTask = nil
        currentProcess?.terminateImmediately()
        currentProcess = nil
        cleanupCurrentStaging()
        currentItemID = nil
        for i in items.indices where items[i].status.isRunning {
            items[i].status = .failed("Dibatalkan")
        }
    }

    // MARK: - Inspeksi playlist/album (sebelum modal konfirmasi)

    private func inspectYouTubePlaylist(parsed: ParsedDownloadURL, playlistID: String, format: YouTubeFormat) {
        inspectGeneration += 1
        let gen = inspectGeneration
        inspectTask?.cancel()
        inspectProcess?.terminate()
        inspectProcess = nil
        isInspectingLink = true
        let cookies = activeCookiesPath()
        guard let ytDlp = tools.ytDlp else {
            isInspectingLink = false
            return
        }
        let playlistURL = URL(string: "https://www.youtube.com/playlist?list=\(playlistID)") ?? parsed.canonicalURL
        let singleURL = parsed.youtubeVideoID.flatMap { URL(string: "https://www.youtube.com/watch?v=\($0)") }

        inspectTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.inspectGeneration == gen {
                    self.isInspectingLink = false
                    self.inspectProcess = nil
                }
            }
            do {
                let args = CLIArgBuilder.ytDlpPlaylistInspect(url: playlistURL, cookiesPath: cookies)
                let res = try await self.runner.run(
                    executable: ytDlp,
                    arguments: args,
                    onLine: { _ in },
                    onStarted: { [weak self] proc in
                        Task { @MainActor [weak self] in
                            guard let self else {
                                proc.terminate()
                                return
                            }
                            if self.inspectGeneration != gen || Task.isCancelled {
                                proc.terminate()
                            } else {
                                self.inspectProcess = proc
                            }
                        }
                    }
                )
                guard !Task.isCancelled, self.inspectGeneration == gen else { return }

                let entries = Self.parseYouTubeFlatPlaylist(res.stdout)
                guard res.exitCode == 0, let entries, !entries.items.isEmpty else {
                    if let singleURL {
                        self.enqueue([DownloadItem(
                            platform: .youtube,
                            sourceURL: singleURL,
                            title: "Video YouTube",
                            subtitle: format.shortLabel,
                            format: format
                        )])
                    } else {
                        self.inputError = self.friendlyCLIError("\(res.stderr)\n\(res.stdout)", platform: .youtube)
                    }
                    return
                }

                let batchKey = "\(DownloadFilePlacer.sanitizedName(entries.title)) [\(UUID().uuidString.prefix(4))]"
                let folderTitle = DownloadFilePlacer.sanitizedName(entries.title)
                let playlistItems = entries.items.map { entry in
                    DownloadItem(
                        platform: .youtube,
                        sourceURL: entry.url,
                        title: entry.title,
                        subtitle: format.shortLabel,
                        format: format,
                        batchFolderName: "\(folderTitle)::\(batchKey)"
                    )
                }
                let singleItem = singleURL.map {
                    DownloadItem(
                        platform: .youtube,
                        sourceURL: $0,
                        title: "Video YouTube",
                        subtitle: format.shortLabel,
                        format: format
                    )
                }
                let prompt = PendingPlaylistPrompt(
                    id: UUID(),
                    platform: .youtube,
                    title: entries.title,
                    itemCount: playlistItems.count,
                    truncatedAt100: false,
                    canDownloadSingleVideo: singleItem != nil
                )
                self.promptPayload = PromptPayload(prompt: prompt, singleItem: singleItem, playlistItems: playlistItems)
                self.pendingPrompt = prompt
            } catch {
                self.currentProcess = nil
                if !Task.isCancelled {
                    self.inputError = "Gagal memeriksa playlist YouTube."
                }
            }
        }
    }

    private func inspectSpotifyCollection(parsed: ParsedDownloadURL, kind: SpotifyKind, id: String) {
        inspectGeneration += 1
        let gen = inspectGeneration
        inspectTask?.cancel()
        inspectProcess?.terminate()
        inspectProcess = nil
        isInspectingLink = true
        inspectTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.inspectGeneration == gen {
                    self.isInspectingLink = false
                }
            }
            guard let meta = await self.fetchSpotifyMetadata(kind: kind, id: id, canonicalURL: parsed.canonicalURL) else {
                if !Task.isCancelled && self.inspectGeneration == gen {
                    self.inputError = "Gagal baca \(kind == .album ? "album" : "playlist") Spotify (pastikan publik)."
                }
                return
            }
            guard !Task.isCancelled, self.inspectGeneration == gen else { return }
            let batchKey = "\(DownloadFilePlacer.sanitizedName(meta.title)) [\(UUID().uuidString.prefix(4))]"
            let folderTitle = DownloadFilePlacer.sanitizedName(meta.title)
            let queued = meta.tracks.map { track in
                DownloadItem(
                    platform: .spotify,
                    sourceURL: parsed.canonicalURL,
                    title: track.title,
                    subtitle: track.artist.isEmpty ? "MP3" : track.artist,
                    format: .audio,
                    batchFolderName: "\(folderTitle)::\(batchKey)",
                    spotifyMeta: track
                )
            }
            let prompt = PendingPlaylistPrompt(
                id: UUID(),
                platform: .spotify,
                title: meta.title,
                itemCount: queued.count,
                truncatedAt100: meta.truncatedAt100,
                canDownloadSingleVideo: false
            )
            self.promptPayload = PromptPayload(prompt: prompt, singleItem: nil, playlistItems: queued)
            self.pendingPrompt = prompt
        }
    }

    // MARK: - Antrean & eksekusi

    private func enqueue(_ newItems: [DownloadItem]) {
        // Sisipkan terbalik supaya `items.last(where: { .queued })` mengambil urutan FIFO (track 1 dulu)
        items.insert(contentsOf: newItems.reversed(), at: 0)
        // Batasi riwayat selesai/gagal agar memori tetap ringan
        var finishedSeen = 0
        items.removeAll { item in
            if item.status.isFinished {
                finishedSeen += 1
                return finishedSeen > 20
            }
            return false
        }
        processQueueIfNeeded()
    }

    private func processQueueIfNeeded() {
        guard workerTask == nil else { return }
        workerTask = Task { [weak self] in
            guard let self else { return }
            defer { self.workerTask = nil }
            while !Task.isCancelled {
                // Ambil item .queued paling lama (urutan FIFO untuk playlist)
                guard let next = self.items.last(where: { $0.status == .queued }) else { break }
                await self.execute(itemID: next.id)
            }
        }
    }

    private func execute(itemID: UUID) async {
        guard let item = item(for: itemID), !cancelledIDs.contains(itemID) else { return }
        currentItemID = itemID

        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("NotchKuDownloader-\(itemID.uuidString)", isDirectory: true)
        currentStagingDir = staging

        defer {
            if currentItemID == itemID {
                currentProcess = nil
                currentItemID = nil
            }
            cleanupDir(staging)
            if currentStagingDir == staging { currentStagingDir = nil }
        }

        do {
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            updateItem(itemID) { $0.status = .preparing }

            let placed: [URL]
            switch item.platform {
            case .youtube:
                placed = try await runYouTube(item: item, staging: staging)
            case .spotify:
                placed = try await runSpotify(item: item, staging: staging)
            case .instagram:
                placed = try await runInstagram(item: item, staging: staging)
            }

            if cancelledIDs.contains(itemID) || Task.isCancelled { return }
            guard !placed.isEmpty else {
                updateItem(itemID) { $0.status = .failed("Tidak ada file yang dihasilkan.") }
                return
            }

            updateItem(itemID) {
                $0.status = .completed(placed)
                if let first = placed.first, ($0.title.hasPrefix("YouTube (") || $0.title == "Video YouTube" || $0.title == "Reels Instagram" || $0.title == "Postingan Instagram") {
                    $0.title = first.deletingPathExtension().lastPathComponent
                }
            }

            // Untuk playlist/album (batchKey "::"), kirim folder batch ke Shelf 1x saja agar tidak membanjiri Shelf.
            if let batchSpec = item.batchFolderName, let sep = batchSpec.range(of: "::") {
                let batchKey = String(batchSpec[sep.upperBound...])
                if !notifiedBatchKeys.contains(batchKey), let parent = placed.first?.deletingLastPathComponent(), parent != downloadsDirectory {
                    notifiedBatchKeys.insert(batchKey)
                    onCompleted?([parent])
                }
            } else if placed.count >= 4, let parent = placed.first?.deletingLastPathComponent(), parent != downloadsDirectory {
                onCompleted?([parent])
            } else {
                onCompleted?(placed)
            }
        } catch let err as DownloadError {
            if !cancelledIDs.contains(itemID) && !Task.isCancelled {
                updateItem(itemID) { $0.status = .failed(err.message) }
            }
        } catch {
            if !cancelledIDs.contains(itemID) && !Task.isCancelled {
                updateItem(itemID) { $0.status = .failed(error.localizedDescription) }
            }
        }
    }

    // MARK: - Runner per platform

    private func runYouTube(item: DownloadItem, staging: URL) async throws -> [URL] {
        guard let ytDlp = tools.ytDlp else {
            throw DownloadError("yt-dlp belum terpasang (brew install yt-dlp)")
        }
        let template = staging.appendingPathComponent("%(title).100B.%(ext)s").path
        let args = CLIArgBuilder.ytDlpYouTube(
            url: item.sourceURL,
            format: item.format,
            outputTemplate: template,
            ffmpegDir: tools.ffmpeg?.deletingLastPathComponent().path,
            cookiesPath: activeCookiesPath()
        )
        updateItem(item.id) { $0.status = .downloading(nil) }
        let res = try await runTracked(executable: ytDlp, arguments: args, itemID: item.id)
        if cancelledIDs.contains(item.id) { return [] }
        guard res.exitCode == 0 else {
            throw DownloadError(friendlyCLIError(res.stderr, platform: .youtube))
        }
        updateItem(item.id) { $0.status = .processing }
        let files = collectFiles(in: staging)
        return try placeFiles(files, batchSpec: item.batchFolderName)
    }

    private func runSpotify(item: DownloadItem, staging: URL) async throws -> [URL] {
        guard let ytDlp = tools.ytDlp else {
            throw DownloadError("yt-dlp belum terpasang (brew install yt-dlp)")
        }

        let meta: SpotifyTrackMeta
        if let existing = item.spotifyMeta {
            meta = existing
        } else {
            let parsed = DownloadURLParser.parse(item.sourceURL.absoluteString)
            guard let id = parsed?.spotifyID,
                  let fetched = await fetchSpotifyMetadata(kind: .track, id: id, canonicalURL: item.sourceURL),
                  let first = fetched.tracks.first else {
                if cancelledIDs.contains(item.id) || Task.isCancelled { return [] }
                throw DownloadError("Gagal membaca info lagu Spotify.")
            }
            if cancelledIDs.contains(item.id) || Task.isCancelled { return [] }
            meta = first
            updateItem(item.id) {
                $0.title = meta.title
                $0.subtitle = meta.artist.isEmpty ? "MP3" : meta.artist
            }
        }

        let rawTemplate = staging.appendingPathComponent("raw.%(ext)s").path
        let args = CLIArgBuilder.ytDlpSpotifySearch(
            track: meta,
            outputTemplate: rawTemplate,
            ffmpegDir: tools.ffmpeg?.deletingLastPathComponent().path
        )
        updateItem(item.id) { $0.status = .downloading(nil) }
        let res = try await runTracked(executable: ytDlp, arguments: args, itemID: item.id)
        if cancelledIDs.contains(item.id) { return [] }
        guard res.exitCode == 0 else {
            throw DownloadError(friendlyCLIError(res.stderr, platform: .spotify))
        }

        updateItem(item.id) { $0.status = .processing }
        guard let downloadedAudio = collectFiles(in: staging).first else {
            throw DownloadError("Audio tidak ditemukan setelah diunduh.")
        }

        let baseName = [meta.artist, meta.title].filter { !$0.isEmpty }.joined(separator: " - ")
        let cleanFileName = DownloadFilePlacer.sanitizedName(baseName.isEmpty ? meta.title : baseName) + ".mp3"
        let taggedURL = staging.appendingPathComponent(cleanFileName)

        var finalFile = downloadedAudio
        if let ffmpeg = tools.ffmpeg {
            var coverURL: URL?
            if let remoteCover = meta.coverURL, let coverData = try? await network.fetchData(from: remoteCover), !coverData.isEmpty {
                if cancelledIDs.contains(item.id) || Task.isCancelled { return [] }
                let c = staging.appendingPathComponent("cover.jpg")
                try? coverData.write(to: c)
                coverURL = c
            }
            if cancelledIDs.contains(item.id) || Task.isCancelled { return [] }
            let ffArgs = CLIArgBuilder.ffmpegTagAudio(input: downloadedAudio, cover: coverURL, meta: meta, output: taggedURL)
            let ffRes = try await runTracked(executable: ffmpeg, arguments: ffArgs, itemID: item.id)
            if cancelledIDs.contains(item.id) || Task.isCancelled { return [] }
            if ffRes.exitCode == 0 && FileManager.default.fileExists(atPath: taggedURL.path) {
                finalFile = taggedURL
            }
        } else if downloadedAudio.lastPathComponent != cleanFileName {
            try? FileManager.default.moveItem(at: downloadedAudio, to: taggedURL)
            if FileManager.default.fileExists(atPath: taggedURL.path) {
                finalFile = taggedURL
            }
        }

        if cancelledIDs.contains(item.id) || Task.isCancelled { return [] }
        return try placeFiles([finalFile], batchSpec: item.batchFolderName)
    }

    private func runInstagram(item: DownloadItem, staging: URL) async throws -> [URL] {
        guard let ytDlp = tools.ytDlp else {
            throw DownloadError("yt-dlp belum terpasang (brew install yt-dlp gallery-dl)")
        }
        let cookies = activeCookiesPath()
        let template = staging.appendingPathComponent("%(uploader,channel|instagram)s - %(id)s.%(ext)s").path
        let args = CLIArgBuilder.ytDlpInstagram(
            url: item.sourceURL,
            outputTemplate: template,
            ffmpegDir: tools.ffmpeg?.deletingLastPathComponent().path,
            cookiesPath: cookies
        )
        updateItem(item.id) { $0.status = .downloading(nil) }
        let res = try await runTracked(executable: ytDlp, arguments: args, itemID: item.id)
        if cancelledIDs.contains(item.id) { return [] }

        if res.exitCode == 0 {
            let files = collectFiles(in: staging)
            if !files.isEmpty {
                let batch = files.count > 1 ? "Instagram \(item.sourceURL.lastPathComponent)" : nil
                return try placeFiles(files, batchSpec: batch)
            }
        }

        // Fallback otomatis ke gallery-dl untuk postingan foto / carousel
        if CLIArgBuilder.looksLikeNoVideoError(res.stderr) || res.exitCode == 0 {
            guard let galleryDl = tools.galleryDl else {
                throw DownloadError("Postingan foto/carousel IG butuh gallery-dl (brew install gallery-dl).")
            }
            let gDir = staging.appendingPathComponent("gallery", isDirectory: true)
            try FileManager.default.createDirectory(at: gDir, withIntermediateDirectories: true)
            let gArgs = CLIArgBuilder.galleryDlInstagram(url: item.sourceURL, outputDir: gDir.path, cookiesPath: cookies)
            let gRes = try await runTracked(executable: galleryDl, arguments: gArgs, itemID: item.id)
            if cancelledIDs.contains(item.id) { return [] }
            guard gRes.exitCode == 0 else {
                throw DownloadError(friendlyCLIError("\(gRes.stderr)\n\(gRes.stdout)", platform: .instagram))
            }
            let files = collectFiles(in: gDir, allowWebp: true)
            guard !files.isEmpty else {
                throw DownloadError("Tidak ada media yang berhasil diambil dari postingan IG.")
            }
            let batch = files.count > 1 ? "Instagram \(item.sourceURL.lastPathComponent)" : nil
            return try placeFiles(files, batchSpec: batch)
        }

        throw DownloadError(friendlyCLIError(res.stderr, platform: .instagram))
    }

    // MARK: - Helper

    private func runTracked(executable: URL, arguments: [String], itemID: UUID) async throws -> ProcessResult {
        try await runner.run(
            executable: executable,
            arguments: arguments,
            onLine: { [weak self] line in
                guard let progress = CLIArgBuilder.parseProgress(line: line) else { return }
                Task { @MainActor [weak self] in
                    self?.updateItem(itemID) {
                        if case .downloading = $0.status {
                            $0.status = .downloading(progress)
                        }
                    }
                }
            },
            onStarted: { [weak self] proc in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if self.cancelledIDs.contains(itemID) {
                        proc.terminate()
                    } else {
                        self.currentProcess = proc
                    }
                }
            }
        )
    }

    private func fetchSpotifyMetadata(kind: SpotifyKind, id: String, canonicalURL: URL) async -> SpotifyEmbedMetadata? {
        if let embedURL = URL(string: "https://open.spotify.com/embed/\(kind.rawValue)/\(id)"),
           let data = try? await network.fetchData(from: embedURL),
           let html = String(data: data, encoding: .utf8),
           let parsed = SpotifyEmbedParser.parseEmbedHTML(html, kind: kind) {
            return parsed
        }
        // Fallback oEmbed untuk lagu satuan bila struktur Embed berubah / 404
        if kind == .track,
           let encoded = canonicalURL.absoluteString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
           let oembedURL = URL(string: "https://open.spotify.com/oembed?url=\(encoded)"),
           let data = try? await network.fetchData(from: oembedURL),
           let parsed = SpotifyEmbedParser.parseOEmbedJSON(data) {
            return parsed
        }
        return nil
    }

    private func placeFiles(_ files: [URL], batchSpec: String?) throws -> [URL] {
        guard !files.isEmpty else { return [] }
        // Untuk playlist/album multi-item, simpan semua item dalam satu subfolder yang sama
        if let batchSpec, let sep = batchSpec.range(of: "::") {
            let folderTitle = String(batchSpec[..<sep.lowerBound])
            let batchKey = String(batchSpec[sep.upperBound...])
            if let existingFolder = batchResolvedFolders[batchKey], FileManager.default.fileExists(atPath: existingFolder.path) {
                return try DownloadFilePlacer.moveFiles(
                    from: files,
                    to: existingFolder,
                    batchSubfolderName: nil,
                    beforePlace: { _ in }
                )
            }
            let placed = try DownloadFilePlacer.moveFiles(
                from: files,
                to: downloadsDirectory,
                batchSubfolderName: folderTitle,
                beforePlace: { [weak self] name in self?.onWillPlaceFile?(name) }
            )
            if let folder = placed.first?.deletingLastPathComponent() {
                batchResolvedFolders[batchKey] = folder
            }
            return placed
        }

        return try DownloadFilePlacer.moveFiles(
            from: files,
            to: downloadsDirectory,
            batchSubfolderName: batchSpec,
            beforePlace: { [weak self] name in self?.onWillPlaceFile?(name) }
        )
    }

    private func collectFiles(in dir: URL, allowWebp: Bool = false) -> [URL] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: dir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        var result: [URL] = []
        var ignoredExts: Set<String> = ["part", "ytdl", "tmp", "json"]
        if !allowWebp { ignoredExts.insert("webp") }
        for case let url as URL in enumerator {
            let isFile = (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false
            guard isFile else { continue }
            if url.lastPathComponent == "cover.jpg" { continue }
            if ignoredExts.contains(url.pathExtension.lowercased()) { continue }
            result.append(url)
        }
        return result.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func activeCookiesPath() -> String? {
        let p = cookiesPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !p.isEmpty, FileManager.default.fileExists(atPath: p) else { return nil }
        return p
    }

    private func friendlyCLIError(_ stderr: String, platform: DownloadPlatform) -> String {
        if CLIArgBuilder.looksLikeAuthError(stderr) {
            if platform == .instagram {
                return "Butuh login Instagram — tambahkan file cookies.txt di Pengaturan."
            }
            return "Konten butuh login / dibatasi — coba tambahkan cookies.txt di Pengaturan."
        }
        let firstLine = stderr
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.hasPrefix("ERROR:") || $0.lowercased().contains("[error]") }
        if let firstLine {
            let stripped = firstLine
                .replacingOccurrences(of: "ERROR:", with: "")
                .trimmingCharacters(in: .whitespaces)
            return String(stripped.prefix(90))
        }
        return "Gagal mengunduh dari \(platform.label)."
    }

    private func item(for id: UUID) -> DownloadItem? {
        items.first { $0.id == id }
    }

    private func updateItem(_ id: UUID, _ mutate: (inout DownloadItem) -> Void) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        mutate(&items[idx])
    }

    private func cleanupCurrentStaging() {
        if let dir = currentStagingDir {
            cleanupDir(dir)
            currentStagingDir = nil
        }
    }

    private func cleanupDir(_ dir: URL) {
        try? FileManager.default.removeItem(at: dir)
    }

    private static func parseYouTubeFlatPlaylist(_ stdout: String) -> (title: String, items: [(title: String, url: URL)])? {
        guard let data = stdout.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = obj["entries"] as? [[String: Any]] else {
            return nil
        }
        let title = (obj["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Playlist YouTube"
        let items: [(String, URL)] = entries.compactMap { entry in
            let urlStr: String?
            if let u = entry["url"] as? String, u.hasPrefix("http") {
                urlStr = u
            } else if let id = entry["id"] as? String, !id.isEmpty {
                urlStr = "https://www.youtube.com/watch?v=\(id)"
            } else {
                urlStr = nil
            }
            guard let urlStr, let url = URL(string: urlStr) else { return nil }
            let t = (entry["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Video YouTube"
            return (t, url)
        }
        return (title.isEmpty ? "Playlist YouTube" : title, items)
    }
}

private struct DownloadError: Error {
    let message: String
    init(_ message: String) { self.message = message }
}
