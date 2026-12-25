import Foundation
import Testing
@testable import NotchKu

/// Skripnya nggak memanggil aplikasi apa pun. `n` cuma ikut naik kalau skrip yang sama dipakai lagi.
/// Berurutan seperti di aplikasinya: AppleScript suka gagal kalau pertama kali dinyalakan dari beberapa utas sekaligus
@Suite(.serialized)
struct ScriptRunnerTests {
    @Test func repeatedScriptIsReused() {
        let runner = NowPlayingManager.ScriptRunner()
        let source = "property n : 0\nset n to n + 1\nreturn n"
        #expect((1...3).map { _ in runner.run(source)?.int32Value } == [1, 2, 3])
    }

    @Test func failedScriptStartsOver() {
        let runner = NowPlayingManager.ScriptRunner()
        let source = "property n : 0\nset n to n + 1\nif n is 2 then error \"putus\"\nreturn n"
        #expect((1...3).map { _ in runner.run(source)?.int32Value } == [1, nil, 1])
    }

    /// Antreannya pindah-pindah utas
    @Test func survivesHoppingThreads() async {
        let runner = NowPlayingManager.ScriptRunner(), queue = DispatchQueue(label: "tes.skrip")
        let source = "property n : 0\nset n to n + 1\nreturn n"
        var threads = Set<UInt64>(), last: Int32?
        for _ in 0..<60 {
            let (t, n) = await withCheckedContinuation { c in
                queue.async {
                    var id: UInt64 = 0; pthread_threadid_np(nil, &id)
                    c.resume(returning: (id, runner.run(source)?.int32Value))
                }
            }
            threads.insert(t); last = n
            await Task.detached { _ = usleep(200) }.value
        }
        #expect(last == 60, "dipakai dari \(threads.count) utas")
    }
}

@MainActor
struct DownloadsWatcherTests {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("downloads-\(UUID().uuidString)")
    /// Selama izin Downloads belum dijawab, macOS menahan yang membaca foldernya
    let answer = DispatchSemaphore(value: 0)

    func watcher() throws -> DownloadsWatcher {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("lama".utf8).write(to: dir.appendingPathComponent("lama.txt"))
        return DownloadsWatcher(folder: dir, read: { [answer] in
            _ = answer.wait(timeout: .now() + 3)
            return DownloadsWatcher.read($0)
        })
    }

    @Test func launchDoesNotWaitForThePermission() async throws {
        let w = try watcher(); var found: [String] = []
        w.onNewFile = { found.append($0.lastPathComponent) }
        let start = Date()
        w.setEnabled(true)
        #expect(Date().timeIntervalSince(start) < 1)
        answer.signal()
        try await Task.sleep(for: .milliseconds(400))
        try Data("baru".utf8).write(to: dir.appendingPathComponent("baru.txt"))
        for _ in 0..<80 where found.isEmpty { try await Task.sleep(for: .milliseconds(100)) }
        #expect(found == ["baru.txt"])
    }

    @Test func turnedOffWhileWaitingStaysOff() async throws {
        let w = try watcher(); var found = 0
        w.onNewFile = { _ in found += 1 }
        w.setEnabled(true); w.setEnabled(false)
        answer.signal()
        try await Task.sleep(for: .milliseconds(400))
        try Data("baru".utf8).write(to: dir.appendingPathComponent("baru.txt"))
        try await Task.sleep(for: .seconds(3))
        #expect(found == 0)
    }
}
