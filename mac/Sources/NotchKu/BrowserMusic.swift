import Foundation

// MARK: - Lagu dari browser (YouTube Music)

/// Browser cuma lapor ke "Sedang Diputar" punya macOS, dan sejak macOS 15.4 laporan itu cuma boleh dibaca program bawaan
/// Apple. Jadi yang membaca `osascript`: satu proses yang tidur sampai ditanya, dan selesai sendiri waktu NotchKu ditutup.
/// Cuma boleh dipakai dari satu antrean.
final class BrowserMusic: @unchecked Sendable {
    private let program: [String], timeout: Double
    private var reader: (process: Process, input: Pipe, output: Pipe)?
    private var nextLaunch = Date.distantPast

    init(program: [String] = ["/usr/bin/osascript", "-l", "JavaScript", "-e", BrowserMusic.script], timeout: Double = 3) {
        self.program = program
        self.timeout = timeout
    }

    func song() -> NowPlayingManager.Snapshot? { ask("song").flatMap(Self.song) }
    func cover() -> Data? { ask("cover").flatMap { try? JSONDecoder().decode(Data.self, from: $0) } }

    /// Browser melaporkan video biasa juga. Lagu punya album atau cover persegi; video 16:9 dan tanpa album.
    /// shortcut: klip di YT Music kelihatan sama persis dengan video YouTube, jadi ikut nggak tampil. Bedanya cuma di
    /// alamat tab, dan itu butuh izin mengontrol browser.
    static func song(from answer: Data) -> NowPlayingManager.Snapshot? {
        struct Answer: Decodable {
            var app, name, title, artist, album, cover: String?
            var width, height, duration, position: Double?
            var playing: Bool?
        }
        guard let a = try? JSONDecoder().decode(Answer.self, from: answer),
              let app = a.app, app != "com.spotify.client", app != "com.apple.Music",
              let title = a.title, !title.isEmpty, let artist = a.artist, !artist.isEmpty,
              a.album?.isEmpty == false || (a.width ?? 0) > 0 && a.width == a.height else { return nil }
        return .init(source: .browser, state: a.playing == true ? "playing" : "paused", title: title, artist: artist,
                     art: a.cover ?? "", duration: a.duration ?? 0, position: a.position ?? 0, volume: 50,
                     app: app, appName: a.name ?? "browser")
    }

    /// Satu baris pertanyaan, satu baris jawaban. nil = pembacanya mati, macet, atau belum boleh dinyalakan lagi
    @discardableResult
    func ask(_ question: String) -> Data? {
        guard let (_, input, output) = launched() else { return nil }
        let fd = output.fileHandleForReading.fileDescriptor
        var answer = Data(), chunk = [UInt8](repeating: 0, count: 65_536), ready = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        do { try input.fileHandleForWriting.write(contentsOf: Data((question + "\n").utf8)) } catch { stop(); return nil }
        while answer.last != UInt8(ascii: "\n") {
            guard poll(&ready, 1, Int32(timeout * 1000)) > 0, case let n = read(fd, &chunk, chunk.count), n > 0 else { stop(); return nil }
            answer.append(contentsOf: chunk[..<n])
        }
        nextLaunch = .distantPast
        return answer
    }

    func stop() {
        reader?.process.terminate()
        reader = nil
    }

    private func launched() -> (process: Process, input: Pipe, output: Pipe)? {
        if let reader, reader.process.isRunning { return reader }
        reader = nil
        guard Date() >= nextLaunch else { return nil }
        nextLaunch = Date() + 60 // dibatalkan begitu ada jawaban
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: program[0])
        process.arguments = Array(program.dropFirst())
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        // pembacanya mati duluan → menulisnya cukup gagal, jangan sampai NotchKu ikut ditutup macOS
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        guard (try? process.run()) != nil else { return nil }
        reader = (process, input, output)
        return reader
    }

    /// `press` pakai nomor tombol MediaRemote: 2 = putar/jeda, 4 = lanjut, 5 = mundur, 24 = pindah posisi
    private static let script = """
    ObjC.import('Foundation');
    $.NSBundle.bundleWithPath('/System/Library/PrivateFrameworks/MediaRemote.framework').load;
    const value = x => ObjC.unwrap(x);
    let player = null;
    try {
        player = $.NSClassFromString('MRNowPlayingController').localRouteController;
        const config = player.configuration, wanted = $.NSClassFromString('MRPlaybackQueueRequest').defaultPlaybackQueueRequest;
        wanted.setArtworkWidth(300); wanted.setArtworkHeight(300);
        config.setPlaybackQueueRequest(wanted); config.setRequestPlaybackQueue(true); config.setRequestPlaybackState(true);
        player.setConfiguration(config);
        player.beginLoadingUpdates;
    } catch (e) {}
    const current = () => {
        const songs = player.response.isNil() ? null : player.response.playbackQueue.contentItems;
        return songs && !songs.isNil() && songs.count > 0 ? songs.objectAtIndex(0) : null;
    };
    const answers = {
        song() {
            const song = current();
            if (!song) return {};
            const app = player.response.playerPath.client, playing = player.response.playbackState == 1;
            const info = k => song.nowPlayingInfo.objectForKey('kMRMediaRemoteNowPlayingInfo' + k), since = info('Timestamp');
            const moved = since.isNil() ? 0 : -since.timeIntervalSinceNow * value(info('PlaybackRate'));
            return { app: value(app.bundleIdentifier), name: value(app.displayName), title: value(info('Title')), artist: value(info('Artist')),
                     album: value(info('Album')), width: value(info('ArtworkDataWidth')), height: value(info('ArtworkDataHeight')),
                     cover: value(info('ArtworkIdentifier')), playing, duration: value(info('Duration')), position: value(info('ElapsedTime')) + moved };
        },
        cover() { return value(current().artwork.imageData.base64EncodedStringWithOptions(0)); },
        press(button) { player.sendCommandOptionsCompletion(Number(button), $(), null); },
        seek(to) { player.sendCommandOptionsCompletion(24, $({ kMRMediaRemoteOptionPlaybackPosition: Number(to) }), null); },
    };
    const input = $.NSFileHandle.fileHandleWithStandardInput, output = $.NSFileHandle.fileHandleWithStandardOutput;
    for (let line; (line = input.availableData).length > 0;) {
        const [what, detail] = value($.NSString.alloc.initWithDataEncoding(line, 4)).trim().split(' ');
        let answer = {};
        try { answer = answers[what](detail) || {}; } catch (e) {}
        output.writeData($(JSON.stringify(answer) + '\\n').dataUsingEncoding(4));
        // kesempatan membuang sisa memori
        $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(0.001));
    }
    """
}
