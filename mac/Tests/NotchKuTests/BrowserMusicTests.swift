import AppKit
import Testing
@testable import NotchKu

/// Jawabannya persis bentuk yang dikirim pembacanya
struct BrowserSongTests {
    func song(app: String = "com.brave.Browser", artist: String = "Penyanyi", album: String = "", width: Int = 0, height: Int = 0) -> NowPlayingManager.Snapshot? {
        BrowserMusic.song(from: Data("""
        {"app":"\(app)","name":"Brave Browser","title":"Lagu","artist":"\(artist)","album":"\(album)","width":\(width),"height":\(height),
         "cover":"abc","playing":true,"duration":200.5,"position":12.25}
        """.utf8))
    }

    @Test func songWithAnAlbumIsShown() throws {
        let s = try #require(song(album: "Album", width: 150, height: 84))
        #expect(s.source == .browser && s.title == "Lagu" && s.artist == "Penyanyi" && s.state == "playing")
        #expect(s.duration == 200.5 && s.position == 12.25 && s.art == "abc")
        #expect(s.app == "com.brave.Browser" && s.appName == "Brave Browser")
    }

    /// Unggahan sendiri dan podcast: tanpa album, covernya tetap persegi
    @Test func squareCoverWithoutAnAlbumIsShown() { #expect(song(width: 120, height: 120) != nil) }

    @Test func ordinaryVideoIsNot() { #expect(song(width: 150, height: 84) == nil) }

    /// Halaman yang nggak ngasih info: judulnya judul tab, gambarnya ikon browser yang persegi
    @Test func pageWithoutAnArtistIsNot() { #expect(song(artist: "", width: 256, height: 256) == nil) }

    @Test func spotifyAndMusicKeepTheirOwnWay() {
        #expect(song(app: "com.spotify.client", album: "Album") == nil)
        #expect(song(app: "com.apple.Music", album: "Album") == nil)
    }

    @Test func nothingPlayingIsNoSong() {
        #expect(BrowserMusic.song(from: Data("{}".utf8)) == nil)
        #expect(BrowserMusic.song(from: Data("bukan json".utf8)) == nil)
    }

    /// Siaran langsung nggak punya durasi
    @Test func missingNumbersBecomeZero() throws {
        let s = try #require(BrowserMusic.song(from: Data(#"{"app":"x","title":"a","artist":"b","album":"c","duration":null}"#.utf8)))
        #expect(s.duration == 0 && s.position == 0 && s.state == "paused")
    }
}

/// Pembacanya diganti skrip kecil biar bisa dibikin mati atau macet
@Suite(.serialized)
struct BrowserReaderTests {
    let log = FileManager.default.temporaryDirectory.appendingPathComponent("pembaca-\(UUID().uuidString)")

    func reader(_ script: String, timeout: Double = 5) -> BrowserMusic {
        BrowserMusic(program: ["/bin/sh", "-c", "echo $$ >> '\(log.path)'\n" + script], timeout: timeout)
    }
    var launched: [pid_t] { ((try? String(contentsOf: log, encoding: .utf8)) ?? "").split(separator: "\n").compactMap { pid_t($0) } }
    func isGone(_ pid: pid_t) -> Bool {
        for _ in 0..<100 where kill(pid, 0) == 0 { usleep(20_000) }
        return kill(pid, 0) != 0
    }

    @Test func oneReaderAnswersEverything() {
        let r = reader("while read q; do echo \"$q\"; done")
        #expect((1...3).map { r.ask("tanya \($0)").map { String(decoding: $0, as: UTF8.self) } } == ["tanya 1\n", "tanya 2\n", "tanya 3\n"])
        #expect(launched.count == 1)
    }

    /// Cover jauh lebih panjang dari sekali baca
    @Test func longAnswerArrivesWhole() {
        let r = reader("while read q; do head -c 300000 /dev/zero | tr '\\0' a; echo; done")
        #expect(r.ask("cover")?.count == 300_001)
    }

    @Test func readerThatDiedIsReplaced() throws {
        let r = reader("read q; echo ya")
        #expect(r.ask("a") != nil)
        #expect(isGone(try #require(launched.first)))
        #expect(r.ask("b") != nil && launched.count == 2)
    }

    /// Nggak pernah bisa menjawab (macOS-nya beda) → jangan dinyalakan ulang tiap detik
    @Test func readerThatNeverAnswersIsNotRestartedRightAway() {
        let r = reader("exit 1")
        #expect((1...4).allSatisfy { _ in r.ask("a") == nil })
        #expect(launched.count == 1)
    }

    /// Menulis ke pembaca yang sudah menutup telinga: macOS biasanya langsung mematikan aplikasi yang menulis
    @Test func readerThatStopsListeningDoesNotCloseTheApp() {
        let r = reader("read q; echo ya; exec <&-; exec sleep 5")
        #expect(r.ask("a") != nil)
        usleep(200_000)
        #expect(r.ask("b") == nil)
    }

    @Test func stuckReaderIsGivenUp() throws {
        let r = reader("read q; exec sleep 30", timeout: 0.3), start = Date()
        #expect(r.ask("a") == nil)
        #expect(Date().timeIntervalSince(start) < 3)
        #expect(isGone(try #require(launched.first)))
    }

    @Test func stoppingEndsTheReaderAndAskingBringsItBack() throws {
        let r = reader("while read q; do echo ya; done")
        #expect(r.ask("a") != nil)
        r.stop()
        #expect(isGone(try #require(launched.first)))
        #expect(r.ask("b") != nil && launched.count == 2)
    }

    /// Yang asli. Isinya tergantung apa yang lagi diputar di Mac ini, yang penting jawabannya terbaca
    @Test func theRealReaderAnswers() throws {
        let answer = try #require(BrowserMusic().ask("song"))
        #expect(try JSONSerialization.jsonObject(with: answer) is [String: Any])
    }
}

@MainActor
struct SongPickingTests {
    func snap(_ source: NowPlayingManager.Source, _ state: String) -> NowPlayingManager.Snapshot {
        .init(source: source, state: state, title: "a", artist: "b", art: "", duration: 1, position: 0, volume: 50)
    }

    @Test func whateverIsPlayingWins() {
        #expect(NowPlayingManager.pick([snap(.spotify, "paused"), snap(.browser, "playing")], current: .spotify)?.source == .browser)
    }

    /// Spotify kebuka tapi diam, lagu di browser baru dijeda dari notch → tombol putarnya harus tetap buat yang di browser
    @Test func pausingKeepsTheSameSong() {
        let both = [snap(.spotify, "paused"), snap(.browser, "paused")]
        #expect(NowPlayingManager.pick(both, current: .browser)?.source == .browser)
        #expect(NowPlayingManager.pick(both, current: .none)?.source == .spotify)
        #expect(NowPlayingManager.pick([snap(.spotify, "paused")], current: .browser)?.source == .spotify)
    }
}

/// Dari pembaca sampai yang tampil di notch. Pembacanya pura-pura: lagunya selalu bilang lagi main di detik 10
@MainActor
@Suite(.serialized)
struct BrowserPlayerTests {
    let log = FileManager.default.temporaryDirectory.appendingPathComponent("tombol-\(UUID().uuidString)")
    let player: NowPlayingManager

    init() throws {
        let dot = NSImage(size: .init(width: 4, height: 4), flipped: false) { NSColor.red.setFill(); $0.fill(); return true }
        let cover = try #require(dot.tiffRepresentation).base64EncodedString()
        player = NowPlayingManager(preference: .browser, browser: BrowserMusic(program: ["/bin/sh", "-c", """
        echo $$ > '\(log.path).pid'
        while read q; do echo "$q" >> '\(log.path)'; case "$q" in
        song) echo '{"app":"com.brave.Browser","name":"Brave Browser","title":"Lagu","artist":"Penyanyi","album":"Album","cover":"1","playing":true,"duration":200,"position":10}';;
        cover) echo '"\(cover)"';; *) echo '{}';; esac; done
        """]))
    }

    func until(_ seconds: Double = 4, _ done: () -> Bool) async -> Bool {
        let end = Date() + seconds
        while !done(), Date() < end { try? await Task.sleep(for: .milliseconds(20)) }
        return done()
    }
    var asked: [String] { ((try? String(contentsOf: log, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init) }

    @Test func songAndCoverShowUp() async {
        #expect(await until { player.artwork != nil })
        #expect(player.source == .browser && player.title == "Lagu" && player.artist == "Penyanyi" && player.isPlaying)
        #expect(player.duration == 200 && player.browserName == "Brave Browser")
    }

    @Test func buttonsReachTheBrowser() async {
        #expect(await until { player.source == .browser })
        player.playPause(); player.nextTrack(); player.previousTrack(); player.seek(to: 50)
        #expect(await until { asked.contains("seek 50.0") })
        #expect(asked.filter { $0 != "song" && $0 != "cover" } == ["press 2", "press 4", "press 5", "seek 50.0"])
    }

    /// Browser baru melapor "berhenti" 0,1 detik dan posisi barunya 0,5 detik setelah disuruh
    @Test func lateReportDoesNotUndoTheButton() async {
        #expect(await until { player.isPlaying })
        player.playPause()
        #expect(await until(0.6) { player.isPlaying } == false)
        #expect(await until { player.isPlaying }) // setelah itu kata browsernya yang dipakai lagi
        player.seek(to: 150)
        #expect(await until(0.6) { player.currentPosition(at: Date()) < 100 } == false)
    }

    @Test func choosingAnotherSourceStopsTheReader() async throws {
        #expect(await until { player.source == .browser })
        let pid = try #require(pid_t(String(contentsOf: URL(fileURLWithPath: log.path + ".pid"), encoding: .utf8).trimmingCharacters(in: .newlines)))
        player.preference = .music
        #expect(await until { kill(pid, 0) != 0 })
    }
}

struct LyricsArtistTests {
    /// YT Music berbahasa Indonesia nulisnya "LAUV dan LANY"; LRCLIB cuma kenal penyanyi pertamanya
    @Test func onlyTheFirstArtistIsSearched() {
        #expect(LyricsManager.mainArtist("LAUV dan LANY") == "LAUV")
        #expect(LyricsManager.mainArtist("A, B & C") == "A")
        #expect(LyricsManager.mainArtist("Tame Impala") == "Tame Impala")
        #expect(LyricsManager.mainArtist("Dandelion") == "Dandelion")
    }
}
