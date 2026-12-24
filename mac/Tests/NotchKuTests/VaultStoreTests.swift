import Foundation
import Testing
@testable import NotchKu

@MainActor
struct VaultStoreTests {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("vault-test-\(UUID().uuidString)/.vault")

    private func makeFile(_ name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("vault-src-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: url)
        return url
    }

    private func store(auth: @escaping () async -> Bool = { true }) -> VaultStore {
        let s = VaultStore(root: root, authenticate: auth)
        s.activate()
        return s
    }

    @Test func noFolderUntilActivated() {
        let s = VaultStore(root: root, authenticate: { true })
        #expect(!FileManager.default.fileExists(atPath: root.path))
        s.activate()
        #expect(FileManager.default.fileExists(atPath: root.path))
    }

    @Test func setupMakesHiddenPrivateFolder() throws {
        _ = store()
        let attrs = try FileManager.default.attributesOfItem(atPath: root.path)
        #expect((attrs[.posixPermissions] as? Int) == 0o700)
        var st = stat()
        #expect(stat(root.path, &st) == 0)
        #expect(st.st_flags & UInt32(UF_HIDDEN) != 0) // flag hidden beneran, bukan cuma nama berawalan titik
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent(".metadata_never_index").path))
    }

    @Test func addCopiesImageAndKeepsOriginal() throws {
        let s = store()
        let png = try makeFile("foto.png")
        s.add([png])
        #expect(s.photos.count == 1)
        #expect(FileManager.default.fileExists(atPath: png.path))
    }

    @Test func addSkipsNonImages() throws {
        let s = store()
        s.add([try makeFile("catatan.txt")])
        #expect(s.photos.isEmpty)
    }

    @Test func addSameFileTwiceKeepsBoth() throws {
        let s = store()
        let png = try makeFile("foto.png")
        s.add([png])
        s.add([png])
        #expect(s.photos.count == 2)
    }

    @Test func deleteRemovesPermanently() throws {
        let s = store()
        s.add([try makeFile("foto.png")])
        let photo = try #require(s.photos.first)
        s.delete(photo)
        #expect(!FileManager.default.fileExists(atPath: photo.path))
        #expect(s.photos.isEmpty)
    }

    @Test func photosIgnoreHiddenFiles() throws {
        store().add([try makeFile("foto.png")])
        let reopened = store()
        #expect(reopened.photos.count == 1)
        #expect(reopened.photos.allSatisfy { !$0.lastPathComponent.hasPrefix(".") })
    }

    @Test func unlockFollowsAuthResult() async {
        let ok = store(auth: { true })
        await ok.unlock()
        #expect(ok.isUnlocked)
        let no = store(auth: { false })
        await no.unlock()
        #expect(!no.isUnlocked)
    }

    @Test func unlockMarksAuthenticatingAndIgnoresSecondTap() async {
        final class Gate { var resume: CheckedContinuation<Bool, Never>?; var calls = 0 }
        let gate = Gate()
        let s = store(auth: { gate.calls += 1; return await withCheckedContinuation { gate.resume = $0 } })
        let first = Task { await s.unlock() }
        while gate.resume == nil { await Task.yield() }
        #expect(s.isAuthenticating) // notch nggak boleh auto-nutup selama ini
        await s.unlock() // klik kedua waktu dialog masih kebuka
        #expect(gate.calls == 1)
        gate.resume?.resume(returning: true)
        await first.value
        #expect(!s.isAuthenticating)
        #expect(s.isUnlocked)
    }

    @Test func newlyAddedPhotoComesFirst() throws {
        let s = store()
        s.add([try makeFile("baru.png")])
        var old = try makeFile("lama.png")
        var values = URLResourceValues()
        values.creationDate = Date(timeIntervalSince1970: 946_684_800) // foto lama (2000)
        try old.setResourceValues(values)
        s.add([old])
        let first = try #require(s.photos.first)
        let firstAdded = try #require(s.photos.last)
        #expect(first != firstAdded)
        #expect(try first.resourceValues(forKeys: [.creationDateKey]).creationDate! > Date(timeIntervalSince1970: 946_684_800))
    }

    @Test func captionSurvivesReopen() throws {
        let s = store()
        s.add([try makeFile("foto.png")])
        let photo = try #require(s.photos.first)
        s.setCaption("  semangat 💛 ", for: photo)
        #expect(store().caption(for: photo) == "semangat 💛")
        #expect(store().photos.count == 1) // .captions.json bukan foto
    }

    @Test func deleteRemovesCaption() throws {
        let s = store()
        s.add([try makeFile("foto.png")])
        let photo = try #require(s.photos.first)
        s.setCaption("hai", for: photo)
        s.delete(photo)
        #expect(store().captions.isEmpty)
    }

    @Test func lateUnlockAfterLockStaysLocked() async {
        final class Gate { var resume: CheckedContinuation<Bool, Never>? }
        let gate = Gate()
        let s = store(auth: { await withCheckedContinuation { gate.resume = $0 } })
        let task = Task { await s.unlock() }
        while gate.resume == nil { await Task.yield() }
        s.lock() // notch nutup waktu dialog Touch ID masih kebuka
        gate.resume?.resume(returning: true)
        await task.value
        #expect(!s.isUnlocked)
    }
}
