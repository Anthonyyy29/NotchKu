import Foundation
import Testing
@testable import NotchKu

struct DownloaderCoreTests {

    @Test func parsesYouTubeSingleVideoAndShortsAndMusic() throws {
        let samples = [
            "https://www.youtube.com/watch?v=abc123XYZ",
            "  https://youtu.be/abc123XYZ?si=foo  \n",
            "https://youtube.com/shorts/abc123XYZ",
            "https://music.youtube.com/watch?v=abc123XYZ",
        ]
        for raw in samples {
            let parsed = try #require(DownloadURLParser.parse(raw), "Failed for \(raw)")
            #expect(parsed.platform == .youtube)
            #expect(parsed.youtubeVideoID == "abc123XYZ")
            #expect(parsed.youtubePlaylistID == nil)
            #expect(parsed.isYouTubeRadioMix == false)
        }
    }

    @Test func distinguishesYouTubePlaylistFromRadioMix() throws {
        let radio = try #require(DownloadURLParser.parse("https://www.youtube.com/watch?v=abc&list=RDxyz123"))
        #expect(radio.platform == .youtube)
        #expect(radio.youtubeVideoID == "abc")
        #expect(radio.youtubePlaylistID == nil)
        #expect(radio.isYouTubeRadioMix == true)

        let musicMix = try #require(DownloadURLParser.parse("https://music.youtube.com/watch?v=abc&list=RDAMVMabc"))
        #expect(musicMix.youtubePlaylistID == nil)
        #expect(musicMix.isYouTubeRadioMix == true)

        let watchList = try #require(DownloadURLParser.parse("https://www.youtube.com/watch?v=abc&list=PL12345"))
        #expect(watchList.youtubeVideoID == "abc")
        #expect(watchList.youtubePlaylistID == "PL12345")
        #expect(watchList.isYouTubeRadioMix == false)

        let pureList = try #require(DownloadURLParser.parse("https://www.youtube.com/playlist?list=PL12345"))
        #expect(pureList.youtubeVideoID == nil)
        #expect(pureList.youtubePlaylistID == "PL12345")
        #expect(pureList.isYouTubeRadioMix == false)
    }

    @Test func parsesSpotifyAndInstagramAndRejectsUnsupportedURLs() throws {
        let spTrack = try #require(DownloadURLParser.parse("https://open.spotify.com/track/4cOdK2wGLETKBW3PvgPWqT?si=abc"))
        #expect(spTrack.platform == .spotify)
        #expect(spTrack.spotifyKind == .track)
        #expect(spTrack.spotifyID == "4cOdK2wGLETKBW3PvgPWqT")

        let spAlbum = try #require(DownloadURLParser.parse("https://open.spotify.com/intl-id/album/456xyz"))
        #expect(spAlbum.platform == .spotify)
        #expect(spAlbum.spotifyKind == .album)
        #expect(spAlbum.spotifyID == "456xyz")

        let spPlaylist = try #require(DownloadURLParser.parse("https://open.spotify.com/playlist/789abc"))
        #expect(spPlaylist.platform == .spotify)
        #expect(spPlaylist.spotifyKind == .playlist)
        #expect(spPlaylist.spotifyID == "789abc")

        let igReel = try #require(DownloadURLParser.parse("https://www.instagram.com/reel/CxYz123/"))
        #expect(igReel.platform == .instagram)
        #expect(igReel.instagramKind == .reel)

        let igPost = try #require(DownloadURLParser.parse("https://instagram.com/p/AbC987/?igsh=123"))
        #expect(igPost.platform == .instagram)
        #expect(igPost.instagramKind == .post)

        let igTV = try #require(DownloadURLParser.parse("https://www.instagram.com/tv/TvId42/"))
        #expect(igTV.platform == .instagram)
        #expect(igTV.instagramKind == .tv)

        #expect(DownloadURLParser.parse("https://example.com/watch?v=123") == nil)
        #expect(DownloadURLParser.parse("bukan url sama sekali") == nil)
        #expect(DownloadURLParser.parse("") == nil)
    }

    @Test func parsesSpotifyEmbedTrackAndPlaylistAndFlags100TrackCap() throws {
        let trackHTML = """
        <html><body>
        <script id="__NEXT_DATA__" type="application/json">
        {"props":{"pageProps":{"state":{"data":{"entity":{
          "name":"Hati-Hati di Jalan",
          "artists":[{"name":"Tulus"}],
          "duration":242000,
          "visualIdentity":{"image":[{"url":"https://i.scdn.co/image/small","maxWidth":64},{"url":"https://i.scdn.co/image/big","maxWidth":640}]}
        }}}}}}
        </script>
        </body></html>
        """
        let trackMeta = try #require(SpotifyEmbedParser.parseEmbedHTML(trackHTML, kind: .track))
        #expect(trackMeta.kind == .track)
        #expect(trackMeta.title == "Hati-Hati di Jalan")
        #expect(trackMeta.truncatedAt100 == false)
        #expect(trackMeta.tracks.count == 1)
        #expect(trackMeta.tracks[0].title == "Hati-Hati di Jalan")
        #expect(trackMeta.tracks[0].artist == "Tulus")
        #expect(trackMeta.tracks[0].durationSeconds == 242)
        #expect(trackMeta.tracks[0].coverURL?.absoluteString == "https://i.scdn.co/image/big")

        let smallItems = (1...3).map { #"{"title":"Lagu \#($0)","subtitle":"Artis \#($0)","duration":180000}"# }.joined(separator: ",")
        let smallPlaylistHTML = """
        <script id="__NEXT_DATA__" type="application/json">
        {"props":{"pageProps":{"state":{"data":{"entity":{
          "name":"Santai Sore",
          "coverArt":{"sources":[{"url":"https://i.scdn.co/image/pl"}]},
          "trackList":[\(smallItems)]
        }}}}}}
        </script>
        """
        let smallPl = try #require(SpotifyEmbedParser.parseEmbedHTML(smallPlaylistHTML, kind: .playlist))
        #expect(smallPl.tracks.count == 3)
        #expect(smallPl.truncatedAt100 == false)
        #expect(smallPl.title == "Santai Sore")

        let hundredItems = (1...100).map { #"{"title":"Track \#($0)","subtitle":"Artist","duration":200000}"# }.joined(separator: ",")
        let bigPlaylistHTML = """
        <script id="__NEXT_DATA__" type="application/json">
        {"props":{"pageProps":{"state":{"data":{"entity":{"name":"Big PL","trackList":[\(hundredItems)]}}}}}}
        </script>
        """
        let bigPl = try #require(SpotifyEmbedParser.parseEmbedHTML(bigPlaylistHTML, kind: .playlist))
        #expect(bigPl.tracks.count == 100)
        #expect(bigPl.truncatedAt100 == true)
    }

    @Test func parsesSpotifyOEmbedFallbackJSON() throws {
        let json = Data(#"{"title":"Lagu Indah - Penyanyi Keren","thumbnail_url":"https://i.scdn.co/image/thumb"}"#.utf8)
        let meta = try #require(SpotifyEmbedParser.parseOEmbedJSON(json))
        #expect(meta.kind == .track)
        #expect(meta.tracks.count == 1)
        #expect(meta.tracks[0].title == "Lagu Indah")
        #expect(meta.tracks[0].artist == "Penyanyi Keren")
        #expect(meta.tracks[0].coverURL?.absoluteString == "https://i.scdn.co/image/thumb")
    }

    @Test func toolLocatorFindsExecutablesInCustomDirs() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("notchku-tools-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        for bin in ["yt-dlp", "ffmpeg"] {
            let p = dir.appendingPathComponent(bin)
            try Data("#!/bin/sh\n".utf8).write(to: p)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: p.path)
        }
        // non-executable gallery-dl should not count
        let g = dir.appendingPathComponent("gallery-dl")
        try Data("not exec".utf8).write(to: g)
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: g.path)

        let resolved = ToolLocator.resolve(searchDirs: [dir.path], fileManager: fm)
        #expect(resolved.ytDlp?.path == dir.appendingPathComponent("yt-dlp").path)
        #expect(resolved.ffmpeg?.path == dir.appendingPathComponent("ffmpeg").path)
        #expect(resolved.galleryDl == nil)
    }

    @Test func cliArgBuilderProducesExpectedFlagsAndParsesProgress() {
        let url = URL(string: "https://www.youtube.com/watch?v=abc")!
        let videoArgs = CLIArgBuilder.ytDlpYouTube(
            url: url,
            format: .video,
            outputTemplate: "/tmp/%(title)s.%(ext)s",
            ffmpegDir: "/opt/homebrew/bin",
            cookiesPath: "/tmp/cookies.txt"
        )
        #expect(videoArgs.contains("--no-playlist"))
        #expect(videoArgs.contains("--merge-output-format"))
        #expect(videoArgs.contains("mp4"))
        #expect(videoArgs.contains("--newline"))
        #expect(videoArgs.contains("--cookies"))
        #expect(videoArgs.contains("/tmp/cookies.txt"))

        let audioArgs = CLIArgBuilder.ytDlpYouTube(
            url: url,
            format: .audio,
            outputTemplate: "/tmp/%(title)s.%(ext)s",
            ffmpegDir: "/opt/homebrew/bin",
            cookiesPath: nil
        )
        #expect(audioArgs.contains("-x"))
        #expect(audioArgs.contains("--audio-format"))
        #expect(audioArgs.contains("mp3"))
        #expect(!audioArgs.contains("--cookies"))

        // Instagram: H.264 dulu; default yt-dlp memilih VP9 yang tak bisa diputar QuickTime
        let igArgs = CLIArgBuilder.ytDlpInstagram(
            url: url,
            outputTemplate: "/tmp/%(id)s.%(ext)s",
            ffmpegDir: nil,
            cookiesPath: nil
        )
        let formatIdx = igArgs.firstIndex(of: "-f")
        #expect(formatIdx.map { igArgs[$0 + 1] } == "bv*[vcodec^=avc1]+ba/b/bv*+ba/bv*")

        #expect(CLIArgBuilder.parseProgress(line: "notchku:42.5%") == 0.425)
        #expect(CLIArgBuilder.parseProgress(line: "[download]  62.3% of 10.5MiB at 2.0MiB/s") == 0.623)
        #expect(CLIArgBuilder.parseProgress(line: "random log line") == nil)

        #expect(CLIArgBuilder.looksLikeNoVideoError("ERROR: [Instagram] Abc: There is no video in this post"))
        #expect(!CLIArgBuilder.looksLikeNoVideoError("ERROR: network timeout"))

        #expect(CLIArgBuilder.looksLikeAuthError("ERROR: Requested content is not available, rate-limit reached or login required"))
        #expect(CLIArgBuilder.looksLikeAuthError("Instagram sent an empty media response. Use --cookies"))
        #expect(!CLIArgBuilder.looksLikeAuthError("ERROR: video unavailable"))
    }

    @Test func filePlacerAvoidsCollisionsAndCreatesBatchSubfolder() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("notchku-placer-\(UUID().uuidString)", isDirectory: true)
        let staging = root.appendingPathComponent("staging", isDirectory: true)
        let downloads = root.appendingPathComponent("downloads", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        try fm.createDirectory(at: downloads, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        // Existing file in downloads causes collision
        let existing = downloads.appendingPathComponent("lagu.mp3")
        try Data("old".utf8).write(to: existing)

        let stagedFile = staging.appendingPathComponent("lagu.mp3")
        try Data("new".utf8).write(to: stagedFile)

        var notifiedBeforeMove: [String] = []
        var existedAtCallback = true
        let placed = try DownloadFilePlacer.moveFiles(
            from: [stagedFile],
            to: downloads,
            batchSubfolderName: nil,
            beforePlace: { name in
                notifiedBeforeMove.append(name)
                existedAtCallback = fm.fileExists(atPath: downloads.appendingPathComponent(name).path)
            },
            fileManager: fm
        )
        #expect(placed.count == 1)
        #expect(placed[0].lastPathComponent == "lagu (2).mp3")
        #expect(notifiedBeforeMove == ["lagu (2).mp3"])
        #expect(existedAtCallback == false)
        #expect(try Data(contentsOf: existing) == Data("old".utf8))
        #expect(try Data(contentsOf: placed[0]) == Data("new".utf8))

        // Batch subfolder
        let s1 = staging.appendingPathComponent("01.jpg")
        let s2 = staging.appendingPathComponent("02.jpg")
        try Data("1".utf8).write(to: s1)
        try Data("2".utf8).write(to: s2)
        var batchNotified: [String] = []
        let batchPlaced = try DownloadFilePlacer.moveFiles(
            from: [s1, s2],
            to: downloads,
            batchSubfolderName: "Album: Keren/2026",
            beforePlace: { batchNotified.append($0) },
            fileManager: fm
        )
        #expect(batchPlaced.count == 2)
        #expect(batchNotified.count == 1)
        #expect(!batchNotified[0].contains("/"))
        #expect(batchPlaced[0].deletingLastPathComponent().lastPathComponent == batchNotified[0])
    }

    @Test func parsesInstagramUsernamePrefixedURLs() throws {
        let userReel = try #require(DownloadURLParser.parse("https://www.instagram.com/someuser/reel/CxYz123/"))
        #expect(userReel.platform == .instagram)
        #expect(userReel.instagramKind == .reel)
        #expect(userReel.canonicalURL.absoluteString == "https://www.instagram.com/reel/CxYz123/")

        let userPost = try #require(DownloadURLParser.parse("https://instagram.com/someuser/p/AbC987/?igsh=1"))
        #expect(userPost.platform == .instagram)
        #expect(userPost.instagramKind == .post)
        #expect(userPost.canonicalURL.absoluteString == "https://www.instagram.com/p/AbC987/")
    }

    @Test func detectsGalleryDlAuthPhrases() {
        #expect(CLIArgBuilder.looksLikeAuthError("[instagram][error] HttpError: '401 Unauthorized'"))
        #expect(CLIArgBuilder.looksLikeAuthError("[instagram][error] Redirected to accounts/login"))
        #expect(CLIArgBuilder.looksLikeAuthError("403 Forbidden"))
        #expect(CLIArgBuilder.looksLikeAuthError("Redirected to login page"))
    }

    @Test func adaptiveTabBarFitsInsideSmallNotchForSixAndSevenTabs() {
        for notchWidth: CGFloat in [190, 200] {
            let available = (560.0 - 44.0 - notchWidth) / 2.0
            for count in [5, 6, 7] {
                let layout = ExpandedView.tabLayout(count: count, expandedWidth: 560, notchWidth: notchWidth)
                let total = CGFloat(count) * layout.width + CGFloat(max(0, count - 1)) * layout.spacing
                #expect(total <= available, "Overflow for count=\(count) notch=\(notchWidth): \(total) > \(available)")
                #expect(layout.width >= 18)
            }
        }
    }
}
