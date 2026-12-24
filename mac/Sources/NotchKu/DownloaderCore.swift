import Foundation

// MARK: - Tipe dasar Media Downloader

enum DownloadPlatform: String, Codable, Equatable, Sendable {
    case youtube, spotify, instagram

    var label: String {
        switch self {
        case .youtube: return "YouTube"
        case .spotify: return "Spotify"
        case .instagram: return "Instagram"
        }
    }

    var icon: String {
        switch self {
        case .youtube: return "play.rectangle.fill"
        case .spotify: return "music.note"
        case .instagram: return "camera.aperture"
        }
    }
}

enum YouTubeFormat: String, CaseIterable, Identifiable, Codable, Sendable {
    case video, audio

    var id: String { rawValue }

    var label: String {
        switch self {
        case .video: return "Video (MP4)"
        case .audio: return "Audio (MP3)"
        }
    }

    var shortLabel: String {
        switch self {
        case .video: return "MP4"
        case .audio: return "MP3"
        }
    }
}

enum SpotifyKind: String, Equatable, Sendable {
    case track, album, playlist
}

enum InstagramKind: String, Equatable, Sendable {
    case reel, post, tv
}

struct ParsedDownloadURL: Equatable, Sendable {
    let platform: DownloadPlatform
    let canonicalURL: URL
    let youtubeVideoID: String?
    let youtubePlaylistID: String?
    let isYouTubeRadioMix: Bool
    let spotifyKind: SpotifyKind?
    let spotifyID: String?
    let instagramKind: InstagramKind?
}

// MARK: - Parser URL (YouTube, Spotify, Instagram)

enum DownloadURLParser {
    static func parse(_ raw: String) -> ParsedDownloadURL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let rawHost = url.host?.lowercased() else {
            return nil
        }

        let host = rawHost.hasPrefix("www.") ? String(rawHost.dropFirst(4)) : rawHost
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let pathParts = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }

        if host == "youtu.be" || host == "youtube.com" || host == "m.youtube.com" || host == "music.youtube.com" {
            return parseYouTube(url: url, host: host, components: components, pathParts: pathParts)
        }
        if host == "open.spotify.com" || host == "play.spotify.com" {
            return parseSpotify(url: url, pathParts: pathParts)
        }
        if host == "instagram.com" || host == "m.instagram.com" || host == "instagr.am" {
            return parseInstagram(url: url, pathParts: pathParts)
        }
        return nil
    }

    private static func parseYouTube(
        url: URL,
        host: String,
        components: URLComponents?,
        pathParts: [String]
    ) -> ParsedDownloadURL? {
        let queryItems = components?.queryItems ?? []
        let queryMap = Dictionary(queryItems.compactMap { item -> (String, String)? in
            guard let v = item.value, !v.isEmpty else { return nil }
            return (item.name, v)
        }, uniquingKeysWith: { first, _ in first })

        var videoID: String?
        if host == "youtu.be" {
            videoID = pathParts.first
        } else if pathParts.first == "watch" {
            videoID = queryMap["v"]
        } else if let first = pathParts.first, ["shorts", "live", "embed", "v"].contains(first), pathParts.count >= 2 {
            videoID = pathParts[1]
        }

        let rawList = queryMap["list"]
        let isRadioMix = rawList.map { $0.hasPrefix("RD") } ?? false
        let playlistID = isRadioMix ? nil : rawList

        // Pure playlist page: /playlist?list=...
        if videoID == nil && playlistID == nil {
            return nil
        }

        return ParsedDownloadURL(
            platform: .youtube,
            canonicalURL: url,
            youtubeVideoID: videoID,
            youtubePlaylistID: playlistID,
            isYouTubeRadioMix: isRadioMix,
            spotifyKind: nil,
            spotifyID: nil,
            instagramKind: nil
        )
    }

    private static func parseSpotify(url: URL, pathParts: [String]) -> ParsedDownloadURL? {
        var parts = pathParts
        if let first = parts.first, first.hasPrefix("intl-") {
            parts.removeFirst()
        }
        if parts.first == "embed" {
            parts.removeFirst()
        }
        guard parts.count >= 2 else { return nil }
        let kind: SpotifyKind
        switch parts[0].lowercased() {
        case "track": kind = .track
        case "album": kind = .album
        case "playlist": kind = .playlist
        default: return nil
        }
        let id = parts[1]
        guard !id.isEmpty else { return nil }
        let canonical = URL(string: "https://open.spotify.com/\(kind.rawValue)/\(id)") ?? url
        return ParsedDownloadURL(
            platform: .spotify,
            canonicalURL: canonical,
            youtubeVideoID: nil,
            youtubePlaylistID: nil,
            isYouTubeRadioMix: false,
            spotifyKind: kind,
            spotifyID: id,
            instagramKind: nil
        )
    }

    private static func parseInstagram(url: URL, pathParts: [String]) -> ParsedDownloadURL? {
        guard pathParts.count >= 2 else { return nil }
        // Dukung /reel/<code>, /p/<code>, /tv/<code> dan /<username>/reel/<code>, /<username>/p/<code>
        let kindStr: String
        let code: String
        if ["reel", "reels", "p", "tv"].contains(pathParts[0].lowercased()) {
            kindStr = pathParts[0].lowercased()
            code = pathParts[1]
        } else if pathParts.count >= 3, ["reel", "reels", "p", "tv"].contains(pathParts[1].lowercased()) {
            kindStr = pathParts[1].lowercased()
            code = pathParts[2]
        } else {
            return nil
        }
        let kind: InstagramKind
        switch kindStr {
        case "reel", "reels": kind = .reel
        case "p": kind = .post
        case "tv": kind = .tv
        default: return nil
        }
        guard !code.isEmpty else { return nil }
        let canonicalPath: String
        switch kind {
        case .reel: canonicalPath = "reel"
        case .post: canonicalPath = "p"
        case .tv: canonicalPath = "tv"
        }
        let canonical = URL(string: "https://www.instagram.com/\(canonicalPath)/\(code)/") ?? url
        return ParsedDownloadURL(
            platform: .instagram,
            canonicalURL: canonical,
            youtubeVideoID: nil,
            youtubePlaylistID: nil,
            isYouTubeRadioMix: false,
            spotifyKind: nil,
            spotifyID: nil,
            instagramKind: kind
        )
    }
}

// MARK: - Parser Embed & oEmbed Spotify (tanpa API key)

struct SpotifyTrackMeta: Equatable, Sendable {
    let title: String
    let artist: String
    let album: String?
    let durationSeconds: Int?
    let coverURL: URL?
}

struct SpotifyEmbedMetadata: Equatable, Sendable {
    let kind: SpotifyKind
    let title: String
    let tracks: [SpotifyTrackMeta]
    let truncatedAt100: Bool
}

enum SpotifyEmbedParser {
    static func parseEmbedHTML(_ html: String, kind: SpotifyKind) -> SpotifyEmbedMetadata? {
        guard let jsonString = extractNextDataJSON(from: html),
              let data = jsonString.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let props = root["props"] as? [String: Any],
              let pageProps = props["pageProps"] as? [String: Any],
              let state = pageProps["state"] as? [String: Any],
              let stateData = state["data"] as? [String: Any],
              let entity = stateData["entity"] as? [String: Any] else {
            return nil
        }

        let entityName = (entity["name"] as? String ?? entity["title"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let entityCover = bestCoverURL(in: entity)

        switch kind {
        case .track:
            guard !entityName.isEmpty else { return nil }
            let artist = extractArtists(from: entity)
            let durationSec = durationSeconds(from: entity["duration"])
            let album = (entity["album"] as? [String: Any])?["name"] as? String
            let track = SpotifyTrackMeta(
                title: entityName,
                artist: artist,
                album: album,
                durationSeconds: durationSec,
                coverURL: entityCover
            )
            return SpotifyEmbedMetadata(kind: .track, title: entityName, tracks: [track], truncatedAt100: false)

        case .album, .playlist:
            guard let rawList = entity["trackList"] as? [[String: Any]], !rawList.isEmpty else {
                return nil
            }
            let albumName = kind == .album ? (entityName.isEmpty ? nil : entityName) : nil
            let tracks: [SpotifyTrackMeta] = rawList.compactMap { item in
                let t = (item["title"] as? String ?? item["name"] as? String ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !t.isEmpty else { return nil }
                let subtitle = (item["subtitle"] as? String ?? extractArtists(from: item))
                    .replacingOccurrences(of: "\u{00A0}", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let dur = durationSeconds(from: item["duration"])
                let cover = bestCoverURL(in: item) ?? entityCover
                return SpotifyTrackMeta(
                    title: t,
                    artist: subtitle,
                    album: albumName,
                    durationSeconds: dur,
                    coverURL: cover
                )
            }
            guard !tracks.isEmpty else { return nil }
            let displayTitle = entityName.isEmpty ? (kind == .album ? "Album Spotify" : "Playlist Spotify") : entityName
            let truncated = (kind == .playlist && tracks.count >= 100)
            return SpotifyEmbedMetadata(kind: kind, title: displayTitle, tracks: tracks, truncatedAt100: truncated)
        }
    }

    static func parseOEmbedJSON(_ data: Data) -> SpotifyEmbedMetadata? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawTitle = obj["title"] as? String else {
            return nil
        }
        let cleaned = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }

        let parts = cleaned.components(separatedBy: " - ")
        let title: String
        let artist: String
        if parts.count >= 2 {
            title = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
            artist = parts.dropFirst().joined(separator: " - ").trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            title = cleaned
            artist = (obj["author_name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let cover = (obj["thumbnail_url"] as? String).flatMap(URL.init(string:))
        let track = SpotifyTrackMeta(title: title, artist: artist, album: nil, durationSeconds: nil, coverURL: cover)
        return SpotifyEmbedMetadata(kind: .track, title: title, tracks: [track], truncatedAt100: false)
    }

    private static func extractNextDataJSON(from html: String) -> String? {
        guard let idRange = html.range(of: "id=\"__NEXT_DATA__\"")
            ?? html.range(of: "id='__NEXT_DATA__'") else {
            return nil
        }
        guard let openEnd = html.range(of: ">", range: idRange.upperBound..<html.endIndex),
              let closeStart = html.range(of: "</script>", range: openEnd.upperBound..<html.endIndex) else {
            return nil
        }
        return String(html[openEnd.upperBound..<closeStart.lowerBound])
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func extractArtists(from dict: [String: Any]) -> String {
        if let artists = dict["artists"] as? [[String: Any]] {
            let names = artists.compactMap { $0["name"] as? String }.filter { !$0.isEmpty }
            if !names.isEmpty { return names.joined(separator: ", ") }
        }
        if let subtitle = dict["subtitle"] as? String, !subtitle.isEmpty {
            return subtitle.replacingOccurrences(of: "\u{00A0}", with: " ")
        }
        return ""
    }

    private static func durationSeconds(from raw: Any?) -> Int? {
        let ms: Int?
        if let i = raw as? Int { ms = i }
        else if let d = raw as? Double { ms = Int(d) }
        else { ms = nil }
        guard let ms, ms > 0 else { return nil }
        return max(1, Int((Double(ms) / 1000.0).rounded()))
    }

    private static func bestCoverURL(in dict: [String: Any]) -> URL? {
        var candidates: [(url: String, size: Int)] = []
        if let vi = dict["visualIdentity"] as? [String: Any],
           let images = vi["image"] as? [[String: Any]] {
            for img in images {
                if let u = img["url"] as? String {
                    let w = (img["maxWidth"] as? Int) ?? (img["width"] as? Int) ?? 0
                    candidates.append((u, w))
                }
            }
        }
        if let ca = dict["coverArt"] as? [String: Any],
           let sources = ca["sources"] as? [[String: Any]] {
            for src in sources {
                if let u = src["url"] as? String {
                    let w = (src["width"] as? Int) ?? 0
                    candidates.append((u, w))
                }
            }
        }
        if let best = candidates.max(by: { $0.size < $1.size }) {
            return URL(string: best.url)
        }
        return nil
    }
}

// MARK: - Pencari binary CLI (GUI macOS tidak mewarisi PATH Homebrew)

struct ResolvedTools: Equatable, Sendable {
    let ytDlp: URL?
    let galleryDl: URL?
    let ffmpeg: URL?
}

enum ToolLocator {
    static var defaultSearchDirs: [String] {
        var dirs = [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
        ]
        if let envPath = ProcessInfo.processInfo.environment["PATH"] {
            for p in envPath.split(separator: ":").map(String.init) where !p.isEmpty && !dirs.contains(p) {
                dirs.append(p)
            }
        }
        return dirs
    }

    static func resolve(
        searchDirs: [String] = defaultSearchDirs,
        fileManager: FileManager = .default
    ) -> ResolvedTools {
        ResolvedTools(
            ytDlp: find("yt-dlp", in: searchDirs, fm: fileManager),
            galleryDl: find("gallery-dl", in: searchDirs, fm: fileManager),
            ffmpeg: find("ffmpeg", in: searchDirs, fm: fileManager)
        )
    }

    private static func find(_ name: String, in dirs: [String], fm: FileManager) -> URL? {
        for dir in dirs {
            let path = URL(fileURLWithPath: dir).appendingPathComponent(name).path
            if fm.isExecutableFile(atPath: path) {
                return URL(fileURLWithPath: path)
            }
        }
        return nil
    }
}

// MARK: - Pembuat argumen CLI & parser progres / error

enum CLIArgBuilder {
    static func ytDlpYouTube(
        url: URL,
        format: YouTubeFormat,
        outputTemplate: String,
        ffmpegDir: String?,
        cookiesPath: String?
    ) -> [String] {
        var args = [
            "--no-playlist",
            "--newline",
            "--no-colors",
            "--progress-template", "download:notchku:%(progress._percent_str)s",
            "-o", outputTemplate,
        ]
        if let ffmpegDir, !ffmpegDir.isEmpty {
            args += ["--ffmpeg-location", ffmpegDir]
        }
        if let cookiesPath, !cookiesPath.isEmpty {
            args += ["--cookies", cookiesPath]
        }
        switch format {
        case .video:
            args += [
                "-f", "bv*[ext=mp4]+ba[ext=m4a]/b[ext=mp4]/bv*+ba/b",
                "--merge-output-format", "mp4",
            ]
        case .audio:
            args += [
                "-x",
                "--audio-format", "mp3",
                "--audio-quality", "0",
                "--embed-thumbnail",
                "--add-metadata",
            ]
        }
        args.append(url.absoluteString)
        return args
    }

    static func ytDlpPlaylistInspect(url: URL, cookiesPath: String?) -> [String] {
        var args = [
            "--flat-playlist",
            "--dump-single-json",
            "--no-warnings",
        ]
        if let cookiesPath, !cookiesPath.isEmpty {
            args += ["--cookies", cookiesPath]
        }
        args.append(url.absoluteString)
        return args
    }

    static func ytDlpSpotifySearch(
        track: SpotifyTrackMeta,
        outputTemplate: String,
        ffmpegDir: String?
    ) -> [String] {
        let queryParts = [track.artist, track.title].filter { !$0.isEmpty }.joined(separator: " - ")
        let query = "ytsearch1:\(queryParts) official audio"
        var args = [
            "--no-playlist",
            "--newline",
            "--no-colors",
            "--progress-template", "download:notchku:%(progress._percent_str)s",
            "-x",
            "--audio-format", "mp3",
            "--audio-quality", "0",
            "-o", outputTemplate,
        ]
        if let ffmpegDir, !ffmpegDir.isEmpty {
            args += ["--ffmpeg-location", ffmpegDir]
        }
        args.append(query)
        return args
    }

    static func ytDlpInstagram(
        url: URL,
        outputTemplate: String,
        ffmpegDir: String?,
        cookiesPath: String?
    ) -> [String] {
        var args = [
            "--no-playlist",
            "--newline",
            "--no-colors",
            "--progress-template", "download:notchku:%(progress._percent_str)s",
            // DASH IG sering cuma VP9 (tak bisa diputar QuickTime); "b" = file progresif H.264
            "-f", "bv*[vcodec^=avc1]+ba/b/bv*+ba/bv*",
            "--merge-output-format", "mp4",
            "-o", outputTemplate,
        ]
        if let ffmpegDir, !ffmpegDir.isEmpty {
            args += ["--ffmpeg-location", ffmpegDir]
        }
        if let cookiesPath, !cookiesPath.isEmpty {
            args += ["--cookies", cookiesPath]
        }
        args.append(url.absoluteString)
        return args
    }

    static func galleryDlInstagram(
        url: URL,
        outputDir: String,
        cookiesPath: String?
    ) -> [String] {
        var args = [
            "-D", outputDir,
        ]
        if let cookiesPath, !cookiesPath.isEmpty {
            args += ["--cookies", cookiesPath]
        }
        args.append(url.absoluteString)
        return args
    }

    static func ffmpegTagAudio(
        input: URL,
        cover: URL?,
        meta: SpotifyTrackMeta,
        output: URL
    ) -> [String] {
        var args = ["-y", "-i", input.path]
        if let cover {
            args += [
                "-i", cover.path,
                "-map", "0:a",
                "-map", "1:v",
                "-c:a", "copy",
                "-c:v", "mjpeg",
                "-id3v2_version", "3",
                "-metadata:s:v", "title=Album cover",
                "-metadata:s:v", "comment=Cover (front)",
            ]
        } else {
            args += ["-c:a", "copy", "-id3v2_version", "3"]
        }
        if !meta.title.isEmpty {
            args += ["-metadata", "title=\(meta.title)"]
        }
        if !meta.artist.isEmpty {
            args += ["-metadata", "artist=\(meta.artist)"]
        }
        if let album = meta.album, !album.isEmpty {
            args += ["-metadata", "album=\(album)"]
        }
        args.append(output.path)
        return args
    }

    static func parseProgress(line: String) -> Double? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = trimmed.range(of: "notchku:") {
            let after = trimmed[range.upperBound...].trimmingCharacters(in: .whitespaces)
            return parsePercentToken(after)
        }
        if trimmed.hasPrefix("[download]") {
            let parts = trimmed.split(whereSeparator: { $0.isWhitespace })
            for token in parts where token.hasSuffix("%") {
                if let v = parsePercentToken(String(token)) { return v }
            }
        }
        return nil
    }

    private static func parsePercentToken(_ token: String) -> Double? {
        let clean = token.replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)
        guard let val = Double(clean), val.isFinite else { return nil }
        return min(max(val / 100.0, 0), 1)
    }

    static func looksLikeNoVideoError(_ output: String) -> Bool {
        let low = output.lowercased()
        return low.contains("there is no video in this post")
            || low.contains("no video formats found")
            || low.contains("no video could be found")
    }

    static func looksLikeAuthError(_ output: String) -> Bool {
        let low = output.lowercased()
        return low.contains("login required")
            || low.contains("use --cookies")
            || low.contains("cookies-from-browser")
            || low.contains("rate-limit reached")
            || low.contains("requested content is not available")
            || low.contains("sign in to confirm")
            || low.contains("http error 401")
            || low.contains("http error 403")
            || low.contains("401 unauthorized")
            || low.contains("403 forbidden")
            || low.contains("accounts/login")
            || low.contains("login page")
    }
}

// MARK: - Pemindah file hasil unduhan (anti-tabrakan & dedup watcher)

enum DownloadFilePlacer {
    static func sanitizedName(_ raw: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let parts = raw.components(separatedBy: forbidden)
        let joined = parts.joined(separator: " ")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        if joined.isEmpty { return "NotchKu Download" }
        return String(joined.prefix(120))
    }

    static func uniqueDestination(
        in directory: URL,
        fileName: String,
        fileManager: FileManager = .default
    ) -> URL {
        let ns = fileName as NSString
        let ext = ns.pathExtension
        let stem = ext.isEmpty ? fileName : ns.deletingPathExtension

        var candidate = directory.appendingPathComponent(fileName)
        var counter = 2
        while fileManager.fileExists(atPath: candidate.path) {
            let nextName = ext.isEmpty ? "\(stem) (\(counter))" : "\(stem) (\(counter)).\(ext)"
            candidate = directory.appendingPathComponent(nextName)
            counter += 1
        }
        return candidate
    }

    static func moveFiles(
        from stagingFiles: [URL],
        to downloadsDir: URL,
        batchSubfolderName: String?,
        beforePlace: (String) -> Void,
        fileManager: FileManager = .default
    ) throws -> [URL] {
        guard !stagingFiles.isEmpty else { return [] }
        try fileManager.createDirectory(at: downloadsDir, withIntermediateDirectories: true)

        if let rawBatch = batchSubfolderName, !rawBatch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let cleanFolder = sanitizedName(rawBatch)
            let targetDir = uniqueDestination(in: downloadsDir, fileName: cleanFolder, fileManager: fileManager)
            beforePlace(targetDir.lastPathComponent)
            try fileManager.createDirectory(at: targetDir, withIntermediateDirectories: true)

            var placed: [URL] = []
            for src in stagingFiles {
                let dest = uniqueDestination(in: targetDir, fileName: src.lastPathComponent, fileManager: fileManager)
                try moveOrCopy(from: src, to: dest, fileManager: fileManager)
                placed.append(dest)
            }
            return placed
        }

        var placed: [URL] = []
        for src in stagingFiles {
            let dest = uniqueDestination(in: downloadsDir, fileName: src.lastPathComponent, fileManager: fileManager)
            beforePlace(dest.lastPathComponent)
            try moveOrCopy(from: src, to: dest, fileManager: fileManager)
            placed.append(dest)
        }
        return placed
    }

    private static func moveOrCopy(from src: URL, to dest: URL, fileManager: FileManager) throws {
        do {
            try fileManager.moveItem(at: src, to: dest)
        } catch {
            try fileManager.copyItem(at: src, to: dest)
            try? fileManager.removeItem(at: src)
        }
    }
}
