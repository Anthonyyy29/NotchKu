import Foundation
import Testing
@testable import NotchKu

private final class LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: T
    init(_ value: T) { _value = value }
    func get() -> T { lock.withLock { _value } }
    func set(_ value: T) { lock.withLock { _value = value } }
}

private final class MockRunningProcess: RunningProcess, @unchecked Sendable {
    private let lock = NSLock()
    private var _terminated = false
    private let onTerminate: (() -> Void)?

    init(onTerminate: (() -> Void)? = nil) {
        self.onTerminate = onTerminate
    }

    var terminated: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _terminated
    }

    func terminate() {
        lock.lock()
        let already = _terminated
        _terminated = true
        lock.unlock()
        if !already { onTerminate?() }
    }
}

private final class MockProcessRunner: ProcessRunning, @unchecked Sendable {
    typealias Handler = @Sendable (URL, [String], @escaping @Sendable (String) -> Void, @escaping @Sendable (RunningProcess) -> Void) async throws -> ProcessResult
    private let handler: Handler

    init(_ handler: @escaping Handler) {
        self.handler = handler
    }

    func run(
        executable: URL,
        arguments: [String],
        onLine: @escaping @Sendable (String) -> Void,
        onStarted: @escaping @Sendable (RunningProcess) -> Void
    ) async throws -> ProcessResult {
        try await handler(executable, arguments, onLine, onStarted)
    }
}

private final class MockNetworkFetcher: DownloaderNetworkFetching, @unchecked Sendable {
    private let handler: @Sendable (URL) async throws -> Data

    init(_ handler: @escaping @Sendable (URL) async throws -> Data) {
        self.handler = handler
    }

    func fetchData(from url: URL) async throws -> Data {
        try await handler(url)
    }
}

private func waitUntil(timeout: TimeInterval = 3.0, _ condition: @MainActor () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if await condition() { return true }
        try? await Task.sleep(nanoseconds: 15_000_000)
    }
    return await condition()
}

private func argValue(_ flag: String, in args: [String]) -> String? {
    guard let idx = args.firstIndex(of: flag), idx + 1 < args.count else { return nil }
    return args[idx + 1]
}

struct DownloaderManagerTests {
    private static let fakeTools = ResolvedTools(
        ytDlp: URL(fileURLWithPath: "/opt/homebrew/bin/yt-dlp"),
        galleryDl: URL(fileURLWithPath: "/opt/homebrew/bin/gallery-dl"),
        ffmpeg: URL(fileURLWithPath: "/opt/homebrew/bin/ffmpeg")
    )

    @Test @MainActor func downloadsWatcherIgnoresRegisteredNameBeforeAndAfterScan() {
        let watcher = DownloadsWatcher()
        let base = Date(timeIntervalSince1970: 1_000)
        watcher.ignore("lagu.mp3", for: 10, now: base)
        #expect(watcher.shouldIgnore("lagu.mp3", now: base.addingTimeInterval(5)) == true)
        #expect(watcher.shouldIgnore("lain.mp3", now: base.addingTimeInterval(5)) == false)
        #expect(watcher.shouldIgnore("lagu.mp3", now: base.addingTimeInterval(11)) == false)
    }

    @Test @MainActor func submitYouTubeSingleVideoRunsAndCallsHooksInOrder() async throws {
        let fm = FileManager.default
        let downloadsDir = fm.temporaryDirectory.appendingPathComponent("notchku-dm-yt-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: downloadsDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: downloadsDir) }

        let runner = MockProcessRunner { _, args, onLine, onStarted in
            onStarted(MockRunningProcess())
            onLine("notchku:50.0%")
            if let template = argValue("-o", in: args) {
                let dir = URL(fileURLWithPath: template).deletingLastPathComponent()
                let out = dir.appendingPathComponent("Video Keren.mp4")
                try Data("mp4bytes".utf8).write(to: out)
            }
            onLine("notchku:100.0%")
            return ProcessResult(exitCode: 0, stdout: "", stderr: "")
        }

        let manager = DownloaderManager(
            tools: Self.fakeTools,
            runner: runner,
            network: MockNetworkFetcher { _ in Data() },
            downloadsDirectory: downloadsDir
        )

        var willPlaceEvents: [(name: String, existedAlready: Bool)] = []
        var completedURLs: [URL] = []
        manager.onWillPlaceFile = { name in
            let exists = fm.fileExists(atPath: downloadsDir.appendingPathComponent(name).path)
            willPlaceEvents.append((name, exists))
        }
        manager.onCompleted = { urls in
            completedURLs.append(contentsOf: urls)
        }

        manager.submit("https://www.youtube.com/watch?v=abc123", format: .video)

        let finished = await waitUntil {
            if case .completed = manager.items.first?.status { return true }
            return false
        }
        #expect(finished)
        #expect(willPlaceEvents.count == 1)
        #expect(willPlaceEvents[0].name == "Video Keren.mp4")
        #expect(willPlaceEvents[0].existedAlready == false)
        #expect(completedURLs.count == 1)
        #expect(completedURLs[0].lastPathComponent == "Video Keren.mp4")
        #expect(fm.fileExists(atPath: completedURLs[0].path))
    }

    @Test @MainActor func submitYouTubeWatchWithListShowsPromptAndRespectsChoice() async throws {
        let fm = FileManager.default
        let downloadsDir = fm.temporaryDirectory.appendingPathComponent("notchku-dm-pl-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: downloadsDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: downloadsDir) }

        let playlistJSON = """
        {"title":"Daftar Putar Tes","entries":[
          {"id":"vid1","title":"Video Satu"},
          {"id":"vid2","title":"Video Dua"},
          {"id":"vid3","title":"Video Tiga"}
        ]}
        """
        let runner = MockProcessRunner { _, args, _, onStarted in
            onStarted(MockRunningProcess())
            if args.contains("--flat-playlist") {
                return ProcessResult(exitCode: 0, stdout: playlistJSON, stderr: "")
            }
            if let template = argValue("-o", in: args) {
                let dir = URL(fileURLWithPath: template).deletingLastPathComponent()
                let name = (args.last ?? "v").replacingOccurrences(of: "/", with: "_") + ".mp4"
                try Data("v".utf8).write(to: dir.appendingPathComponent(name))
            }
            return ProcessResult(exitCode: 0, stdout: "", stderr: "")
        }

        let manager = DownloaderManager(
            tools: Self.fakeTools,
            runner: runner,
            network: MockNetworkFetcher { _ in Data() },
            downloadsDirectory: downloadsDir
        )

        // 1) Choose single video only
        manager.submit("https://www.youtube.com/watch?v=vid1&list=PL123", format: .video)
        let promptShown = await waitUntil { manager.pendingPrompt != nil }
        #expect(promptShown)
        #expect(manager.pendingPrompt?.canDownloadSingleVideo == true)
        #expect(manager.pendingPrompt?.itemCount == 3)
        #expect(manager.pendingPrompt?.title == "Daftar Putar Tes")

        manager.confirmPlaylist(downloadAll: false)
        #expect(manager.pendingPrompt == nil)
        let singleDone = await waitUntil {
            manager.items.count == 1 && { if case .completed = manager.items[0].status { return true }; return false }()
        }
        #expect(singleDone)

        // 2) Choose all playlist items
        manager.clearFinished()
        manager.submit("https://www.youtube.com/watch?v=vid1&list=PL123", format: .audio)
        let promptShown2 = await waitUntil { manager.pendingPrompt != nil }
        #expect(promptShown2)
        manager.confirmPlaylist(downloadAll: true)
        let allDone = await waitUntil {
            manager.items.count == 3 && manager.items.allSatisfy {
                if case .completed = $0.status { return true }
                return false
            }
        }
        #expect(allDone)
    }

    @Test @MainActor func submitYouTubeRadioMixSkipsPrompt() async throws {
        let fm = FileManager.default
        let downloadsDir = fm.temporaryDirectory.appendingPathComponent("notchku-dm-mix-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: downloadsDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: downloadsDir) }

        let runner = MockProcessRunner { _, args, _, onStarted in
            onStarted(MockRunningProcess())
            if let template = argValue("-o", in: args) {
                let dir = URL(fileURLWithPath: template).deletingLastPathComponent()
                try Data("mix".utf8).write(to: dir.appendingPathComponent("MixTrack.mp4"))
            }
            return ProcessResult(exitCode: 0, stdout: "", stderr: "")
        }

        let manager = DownloaderManager(
            tools: Self.fakeTools,
            runner: runner,
            network: MockNetworkFetcher { _ in Data() },
            downloadsDirectory: downloadsDir
        )
        manager.submit("https://www.youtube.com/watch?v=abc&list=RDxyz", format: .video)
        #expect(manager.pendingPrompt == nil)
        let done = await waitUntil {
            if case .completed = manager.items.first?.status { return true }
            return false
        }
        #expect(done)
        #expect(manager.pendingPrompt == nil)
        #expect(manager.items.count == 1)
    }

    @Test @MainActor func submitSpotifyPlaylistShowsPromptWith100CapAndDownloadsTrack() async throws {
        let fm = FileManager.default
        let downloadsDir = fm.temporaryDirectory.appendingPathComponent("notchku-dm-sp-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: downloadsDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: downloadsDir) }

        let hundredItems = (1...100).map { #"{"title":"Song \#($0)","subtitle":"Singer","duration":180000}"# }.joined(separator: ",")
        let bigPlaylistHTML = """
        <script id="__NEXT_DATA__" type="application/json">
        {"props":{"pageProps":{"state":{"data":{"entity":{"name":"Mega Mix","trackList":[\(hundredItems)]}}}}}}
        </script>
        """
        let oEmbedData = Data(#"{"title":"Bintang - Sheila","thumbnail_url":"https://i.scdn.co/image/cov"}"#.utf8)

        let network = MockNetworkFetcher { url in
            if url.absoluteString.contains("/embed/playlist/") {
                return Data(bigPlaylistHTML.utf8)
            }
            if url.absoluteString.contains("/embed/track/") {
                throw URLError(.fileDoesNotExist) // trigger fallback to oEmbed
            }
            if url.absoluteString.contains("/oembed") {
                return oEmbedData
            }
            return Data("jpgbytes".utf8)
        }

        let ffmpegInvoked = LockedBox(false)
        let runner = MockProcessRunner { exec, args, _, onStarted in
            onStarted(MockRunningProcess())
            if exec.lastPathComponent == "yt-dlp", let template = argValue("-o", in: args) {
                let dir = URL(fileURLWithPath: template).deletingLastPathComponent()
                try Data("rawmp3".utf8).write(to: dir.appendingPathComponent("raw.mp3"))
                return ProcessResult(exitCode: 0, stdout: "", stderr: "")
            }
            if exec.lastPathComponent == "ffmpeg", let outPath = args.last {
                ffmpegInvoked.set(true)
                try Data("taggedmp3".utf8).write(to: URL(fileURLWithPath: outPath))
                return ProcessResult(exitCode: 0, stdout: "", stderr: "")
            }
            return ProcessResult(exitCode: 0, stdout: "", stderr: "")
        }

        let manager = DownloaderManager(
            tools: Self.fakeTools,
            runner: runner,
            network: network,
            downloadsDirectory: downloadsDir
        )

        // 1) Playlist 100 tracks shows truncated prompt
        manager.submit("https://open.spotify.com/playlist/big100")
        let shown = await waitUntil { manager.pendingPrompt != nil }
        #expect(shown)
        #expect(manager.pendingPrompt?.itemCount == 100)
        #expect(manager.pendingPrompt?.truncatedAt100 == true)
        #expect(manager.pendingPrompt?.canDownloadSingleVideo == false)
        manager.cancelPlaylistPrompt()

        // 2) Single track falls back to oEmbed, runs yt-dlp + ffmpeg
        manager.submit("https://open.spotify.com/track/trk1")
        let trackDone = await waitUntil {
            if case .completed = manager.items.first?.status { return true }
            return false
        }
        #expect(trackDone)
        #expect(ffmpegInvoked.get() == true)
        if case .completed(let urls) = manager.items.first?.status {
            #expect(urls.first?.pathExtension == "mp3")
            #expect(urls.first?.lastPathComponent.contains("Bintang") == true)
        } else {
            Issue.record("Expected completed Spotify track")
        }
    }

    @Test @MainActor func instagramFallsBackToGalleryDlOnNoVideoAndSurfacesAuthError() async throws {
        let fm = FileManager.default
        let downloadsDir = fm.temporaryDirectory.appendingPathComponent("notchku-dm-ig-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: downloadsDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: downloadsDir) }

        let runner = MockProcessRunner { exec, args, _, onStarted in
            onStarted(MockRunningProcess())
            let urlArg = args.last ?? ""
            if urlArg.contains("photoPost") {
                if exec.lastPathComponent == "yt-dlp" {
                    return ProcessResult(exitCode: 1, stdout: "", stderr: "ERROR: [Instagram] photoPost: There is no video in this post")
                }
                if exec.lastPathComponent == "gallery-dl", let outDir = argValue("-D", in: args) {
                    let dir = URL(fileURLWithPath: outDir)
                    try Data("1".utf8).write(to: dir.appendingPathComponent("slide1.jpg"))
                    try Data("2".utf8).write(to: dir.appendingPathComponent("slide2.jpg"))
                    return ProcessResult(exitCode: 0, stdout: "", stderr: "")
                }
            }
            if urlArg.contains("privatePost") {
                return ProcessResult(exitCode: 1, stdout: "", stderr: "ERROR: Requested content is not available, rate-limit reached or login required")
            }
            return ProcessResult(exitCode: 1, stdout: "", stderr: "unknown")
        }

        let manager = DownloaderManager(
            tools: Self.fakeTools,
            runner: runner,
            network: MockNetworkFetcher { _ in Data() },
            downloadsDirectory: downloadsDir
        )

        manager.submit("https://www.instagram.com/p/photoPost/")
        let photoDone = await waitUntil {
            if case .completed = manager.items.first?.status { return true }
            return false
        }
        #expect(photoDone)
        if case .completed(let urls) = manager.items.first?.status {
            #expect(urls.count == 2)
        }

        manager.submit("https://www.instagram.com/p/privatePost/")
        let authFailed = await waitUntil {
            manager.items.contains {
                if case .failed = $0.status { return true }
                return false
            }
        }
        #expect(authFailed)
        let failMsg = manager.items.compactMap { item -> String? in
            if case .failed(let m) = item.status { return m }
            return nil
        }.first ?? ""
        #expect(failMsg.lowercased().contains("cookies.txt"))
    }

    @Test @MainActor func cancelAndShutdownTerminateRunningProcessAndCleanStaging() async throws {
        let fm = FileManager.default
        let downloadsDir = fm.temporaryDirectory.appendingPathComponent("notchku-dm-cancel-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: downloadsDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: downloadsDir) }

        let capturedProcess = LockedBox<MockRunningProcess?>(nil)
        let capturedStagingDir = LockedBox<URL?>(nil)

        let runner = MockProcessRunner { _, args, _, onStarted in
            if let template = argValue("-o", in: args) {
                capturedStagingDir.set(URL(fileURLWithPath: template).deletingLastPathComponent())
            }
            return await withCheckedContinuation { cont in
                let proc = MockRunningProcess {
                    cont.resume(returning: ProcessResult(exitCode: 15, stdout: "", stderr: "terminated"))
                }
                capturedProcess.set(proc)
                onStarted(proc)
            }
        }

        let manager = DownloaderManager(
            tools: Self.fakeTools,
            runner: runner,
            network: MockNetworkFetcher { _ in Data() },
            downloadsDirectory: downloadsDir
        )

        manager.submit("https://www.youtube.com/watch?v=longvideo", format: .video)
        let started = await waitUntil { capturedProcess.get() != nil }
        #expect(started)

        let id = try #require(manager.items.first?.id)
        manager.cancel(id)

        let cleaned = await waitUntil { !manager.isActive }
        #expect(cleaned)
        #expect(capturedProcess.get()?.terminated == true)
        if let stagingDir = capturedStagingDir.get() {
            #expect(!fm.fileExists(atPath: stagingDir.path))
        }

        // Now verify shutdown() on a second active download
        capturedProcess.set(nil)
        capturedStagingDir.set(nil)
        manager.submit("https://www.youtube.com/watch?v=longvideo2", format: .video)
        let started2 = await waitUntil { capturedProcess.get() != nil }
        #expect(started2)

        manager.shutdown()
        let cleaned2 = await waitUntil { !manager.isActive }
        #expect(cleaned2)
        #expect(capturedProcess.get()?.terminated == true)
        if let stagingDir2 = capturedStagingDir.get() {
            #expect(!fm.fileExists(atPath: stagingDir2.path))
        }
    }

    @Test @MainActor func concurrentPlaylistInspectionDoesNotClobberActiveDownloadProcess() async throws {
        let fm = FileManager.default
        let downloadsDir = fm.temporaryDirectory.appendingPathComponent("notchku-dm-race-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: downloadsDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: downloadsDir) }

        let downloadProc = LockedBox<MockRunningProcess?>(nil)
        let runner = MockProcessRunner { _, args, _, onStarted in
            if args.contains("--flat-playlist") {
                onStarted(MockRunningProcess())
                return ProcessResult(exitCode: 0, stdout: #"{"title":"PL","entries":[{"id":"p1","title":"P1"}]}"#, stderr: "")
            }
            return await withCheckedContinuation { cont in
                let proc = MockRunningProcess {
                    cont.resume(returning: ProcessResult(exitCode: 15, stdout: "", stderr: "terminated"))
                }
                downloadProc.set(proc)
                onStarted(proc)
            }
        }

        let manager = DownloaderManager(
            tools: Self.fakeTools,
            runner: runner,
            network: MockNetworkFetcher { _ in Data() },
            downloadsDirectory: downloadsDir
        )

        manager.submit("https://www.youtube.com/watch?v=active1", format: .video)
        let started = await waitUntil { downloadProc.get() != nil }
        #expect(started)

        // Submit a playlist while download is running; inspection completes and must NOT clobber currentProcess
        manager.submit("https://www.youtube.com/playlist?list=PLrace", format: .video)
        let promptShown = await waitUntil { manager.pendingPrompt != nil }
        #expect(promptShown)

        let activeID = try #require(manager.items.first?.id)
        manager.cancel(activeID)

        let terminated = await waitUntil { downloadProc.get()?.terminated == true }
        #expect(terminated)
    }

    @Test @MainActor func cancelDuringSpotifyFFmpegDoesNotPlaceRawFile() async throws {
        let fm = FileManager.default
        let downloadsDir = fm.temporaryDirectory.appendingPathComponent("notchku-dm-ffcancel-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: downloadsDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: downloadsDir) }

        let ffmpegProc = LockedBox<MockRunningProcess?>(nil)
        let network = MockNetworkFetcher { url in
            if url.absoluteString.contains("/oembed") {
                return Data(#"{"title":"Song - Artist","thumbnail_url":"https://i.scdn.co/image/c"}"#.utf8)
            }
            throw URLError(.fileDoesNotExist)
        }
        let runner = MockProcessRunner { exec, args, _, onStarted in
            if exec.lastPathComponent == "yt-dlp", let template = argValue("-o", in: args) {
                onStarted(MockRunningProcess())
                let dir = URL(fileURLWithPath: template).deletingLastPathComponent()
                try Data("rawmp3".utf8).write(to: dir.appendingPathComponent("raw.mp3"))
                return ProcessResult(exitCode: 0, stdout: "", stderr: "")
            }
            return await withCheckedContinuation { cont in
                let proc = MockRunningProcess {
                    cont.resume(returning: ProcessResult(exitCode: 15, stdout: "", stderr: "terminated"))
                }
                ffmpegProc.set(proc)
                onStarted(proc)
            }
        }

        let manager = DownloaderManager(
            tools: Self.fakeTools,
            runner: runner,
            network: network,
            downloadsDirectory: downloadsDir
        )
        var placedAny = false
        manager.onWillPlaceFile = { _ in placedAny = true }

        manager.submit("https://open.spotify.com/track/cancelff")
        let inFFmpeg = await waitUntil { ffmpegProc.get() != nil }
        #expect(inFFmpeg)

        let id = try #require(manager.items.first?.id)
        manager.cancel(id)
        let stopped = await waitUntil { !manager.isActive }
        #expect(stopped)

        let contents = (try? fm.contentsOfDirectory(atPath: downloadsDir.path)) ?? []
        #expect(contents.isEmpty)
        #expect(placedAny == false)
    }

    @Test @MainActor func playlistItemsDownloadInFIFOOrderAndNotifyBatchFolderOnce() async throws {
        let fm = FileManager.default
        let downloadsDir = fm.temporaryDirectory.appendingPathComponent("notchku-dm-fifo-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: downloadsDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: downloadsDir) }

        let playlistJSON = """
        {"title":"Urutan Tes","entries":[
          {"id":"vid1","title":"Satu"},
          {"id":"vid2","title":"Dua"},
          {"id":"vid3","title":"Tiga"}
        ]}
        """
        let executed = LockedBox<[String]>([])
        let runner = MockProcessRunner { _, args, _, onStarted in
            onStarted(MockRunningProcess())
            if args.contains("--flat-playlist") {
                return ProcessResult(exitCode: 0, stdout: playlistJSON, stderr: "")
            }
            let target = args.last ?? ""
            if let vid = URLComponents(string: target)?.queryItems?.first(where: { $0.name == "v" })?.value {
                var arr = executed.get()
                arr.append(vid)
                executed.set(arr)
                if let template = argValue("-o", in: args) {
                    let dir = URL(fileURLWithPath: template).deletingLastPathComponent()
                    try Data("v".utf8).write(to: dir.appendingPathComponent("\(vid).mp4"))
                }
            }
            return ProcessResult(exitCode: 0, stdout: "", stderr: "")
        }

        let manager = DownloaderManager(
            tools: Self.fakeTools,
            runner: runner,
            network: MockNetworkFetcher { _ in Data() },
            downloadsDirectory: downloadsDir
        )
        var completedBatches: [[URL]] = []
        manager.onCompleted = { urls in completedBatches.append(urls) }

        manager.submit("https://www.youtube.com/playlist?list=PLfifo", format: .video)
        let shown = await waitUntil { manager.pendingPrompt != nil }
        #expect(shown)
        manager.confirmPlaylist(downloadAll: true)

        let done = await waitUntil {
            manager.items.count == 3 && manager.items.allSatisfy {
                if case .completed = $0.status { return true }
                return false
            }
        }
        #expect(done)
        #expect(executed.get() == ["vid1", "vid2", "vid3"])
        // Single Shelf notification for the whole playlist batch folder
        #expect(completedBatches.count == 1)
        #expect(completedBatches[0].count == 1)
        #expect(completedBatches[0][0].lastPathComponent == "Urutan Tes")
    }

    @Test @MainActor func galleryDlAuthErrorOnStdoutAndPlaylistAuthErrorSurfaceCookiesHint() async throws {
        let fm = FileManager.default
        let downloadsDir = fm.temporaryDirectory.appendingPathComponent("notchku-dm-gdlauth-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: downloadsDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: downloadsDir) }

        let runner = MockProcessRunner { exec, args, _, onStarted in
            onStarted(MockRunningProcess())
            if args.contains("--flat-playlist") {
                return ProcessResult(exitCode: 1, stdout: "", stderr: "ERROR: Sign in to confirm your age or private playlist")
            }
            if exec.lastPathComponent == "yt-dlp" {
                return ProcessResult(exitCode: 1, stdout: "", stderr: "ERROR: There is no video in this post")
            }
            // gallery-dl emits warning on stderr and auth error on stdout
            return ProcessResult(exitCode: 1, stdout: "[instagram][error] HttpError: '401 Unauthorized' (redirected to accounts/login)", stderr: "[instagram][warning] retrying")
        }

        let manager = DownloaderManager(
            tools: Self.fakeTools,
            runner: runner,
            network: MockNetworkFetcher { _ in Data() },
            downloadsDirectory: downloadsDir
        )

        manager.submit("https://www.youtube.com/playlist?list=PLpriv", format: .video)
        let plErr = await waitUntil { manager.inputError != nil }
        #expect(plErr)
        #expect(manager.inputError?.lowercased().contains("cookies.txt") == true)

        manager.submit("https://www.instagram.com/p/authSlide/")
        let igFailed = await waitUntil {
            manager.items.contains { if case .failed = $0.status { return true }; return false }
        }
        #expect(igFailed)
        if case .failed(let msg) = manager.items.first?.status {
            #expect(msg.lowercased().contains("cookies.txt"))
        } else {
            Issue.record("Expected failed IG item")
        }
    }

    @Test func systemProcessRunnerKillsChildProcessGroupCleanly() async throws {
        let runner = SystemProcessRunner()
        let childPID = LockedBox<Int32?>(nil)
        let procBox = LockedBox<RunningProcess?>(nil)

        let task = Task {
            try await runner.run(
                executable: URL(fileURLWithPath: "/bin/sh"),
                arguments: ["-c", "sleep 30 & echo CHILD:$!; wait"],
                onLine: { line in
                    if line.hasPrefix("CHILD:"), let pid = Int32(line.dropFirst(6).trimmingCharacters(in: .whitespaces)) {
                        childPID.set(pid)
                    }
                },
                onStarted: { proc in
                    procBox.set(proc)
                }
            )
        }

        let gotChild = await waitUntil { childPID.get() != nil && procBox.get() != nil }
        #expect(gotChild)
        let pid = try #require(childPID.get())

        procBox.get()?.terminate()
        _ = try? await task.value

        // Give OS a tiny moment to reap the child in the terminated process group
        let childGone = await waitUntil(timeout: 2.0) {
            kill(pid, 0) != 0
        }
        #expect(childGone)
    }

    @Test func collapseGuardOnlyHoldsOpenWhenOnDownloaderTab() {
        #expect(NotchViewModel.shouldHoldOpenForDownloader(tab: .downloader, isConfirming: true, isEditingInput: false) == true)
        #expect(NotchViewModel.shouldHoldOpenForDownloader(tab: .downloader, isConfirming: false, isEditingInput: true) == true)
        #expect(NotchViewModel.shouldHoldOpenForDownloader(tab: .downloader, isConfirming: false, isEditingInput: false) == false)
        #expect(NotchViewModel.shouldHoldOpenForDownloader(tab: .home, isConfirming: true, isEditingInput: true) == false)
        #expect(NotchViewModel.shouldHoldOpenForDownloader(tab: .shelf, isConfirming: true, isEditingInput: false) == false)
    }
}
