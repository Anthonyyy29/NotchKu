import Foundation
import SwiftUI

// MARK: - Lirik berjalan (sumber: LRCLIB, database lirik komunitas dengan timing per baris)

/// Spotify / Apple Music nggak ngasih akses lirik ke app lain, jadi lirik dicari di LRCLIB
/// berdasarkan judul, artis & durasi lagu yang lagi diputar.
@MainActor
final class LyricsManager: ObservableObject {
    enum State: Equatable { case idle, loading, synced, notFound }

    struct Line: Equatable {
        let time: Double   // detik
        let text: String
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var lines: [Line] = []

    private var currentKey = ""
    private var cache: [String: [Line]] = [:]   // [] = nggak ketemu
    private var task: Task<Void, Never>?

    /// Dipanggil tiap lagu ganti
    func load(title: String, artist: String, duration: Double) {
        let key = "\(artist)|\(title)"
        guard key != currentKey else { return }
        currentKey = key
        task?.cancel()

        guard !title.isEmpty, !artist.isEmpty else {
            state = .idle
            lines = []
            return
        }
        if let cached = cache[key] {
            lines = cached
            state = cached.isEmpty ? .notFound : .synced
            return
        }

        state = .loading
        lines = []
        task = Task { [weak self] in
            let found = await LyricsManager.fetch(title: title, artist: artist, duration: duration)
            guard let self, !Task.isCancelled, self.currentKey == key else { return }
            self.cache[key] = found
            self.lines = found
            self.state = found.isEmpty ? .notFound : .synced
        }
    }

    func clear() {
        task?.cancel()
        currentKey = ""
        lines = []
        state = .idle
    }

    /// Baris yang lagi dinyanyiin di detik `position` (nil = belum mulai)
    func index(at position: Double) -> Int? {
        guard !lines.isEmpty else { return nil }
        let t = position + 0.25 // muncul sedikit lebih awal biar pas
        var lo = 0, hi = lines.count - 1, found: Int?
        while lo <= hi {
            let mid = (lo + hi) / 2
            if lines[mid].time <= t {
                found = mid
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }
        return found
    }

    // MARK: Ambil dari LRCLIB

    private struct APIResult: Decodable {
        let trackName: String?
        let artistName: String?
        let duration: Double?
        let instrumental: Bool?
        let syncedLyrics: String?
    }

    nonisolated private static func fetch(title: String, artist: String, duration: Double) async -> [Line] {
        let cleaned = cleanTitle(title)
        let mainArtist = artist.components(separatedBy: CharacterSet(charactersIn: ",&"))
            .first?.trimmingCharacters(in: .whitespaces) ?? artist

        // 1) cari pakai judul + artis, 2) kalau kosong, cari bebas
        let attempts: [[URLQueryItem]] = [
            [URLQueryItem(name: "track_name", value: cleaned), URLQueryItem(name: "artist_name", value: mainArtist)],
            [URLQueryItem(name: "q", value: "\(mainArtist) \(cleaned)")],
        ]
        for query in attempts {
            guard !Task.isCancelled else { return [] }
            var comps = URLComponents(string: "https://lrclib.net/api/search")!
            comps.queryItems = query
            guard let url = comps.url else { continue }
            var request = URLRequest(url: url, timeoutInterval: 10)
            request.setValue("NotchKu/1.1 (https://github.com/Anthonyyy29/NotchKu)", forHTTPHeaderField: "User-Agent")

            guard let reply = try? await URLSession.shared.data(for: request),
                  (reply.1 as? HTTPURLResponse)?.statusCode == 200,
                  let results = try? JSONDecoder().decode([APIResult].self, from: reply.0) else { continue }

            // Pilih yang punya lirik ber-timing, durasinya paling deket sama lagu yang diputar
            let candidates = results.filter { ($0.syncedLyrics ?? "").isEmpty == false && $0.instrumental != true }
            let best = candidates.min { a, b in
                abs((a.duration ?? 0) - duration) < abs((b.duration ?? 0) - duration)
            }
            if let best, duration <= 0 || abs((best.duration ?? duration) - duration) <= 8,
               let lrc = best.syncedLyrics {
                let parsed = parseLRC(lrc)
                if !parsed.isEmpty { return parsed }
            }
        }
        return []
    }

    /// "For Whom The Bell Tolls - Remastered" → "For Whom The Bell Tolls"
    nonisolated static func cleanTitle(_ title: String) -> String {
        var t = title
        // buang " - Remastered 2015", " - Live", " - Radio Edit", dst.
        if let dash = t.range(of: " - ") { t = String(t[..<dash.lowerBound]) }
        // buang "(feat. …)", "[…]"
        for (open, close) in [("(", ")"), ("[", "]")] {
            while let o = t.range(of: open), let c = t.range(of: close, range: o.upperBound..<t.endIndex) {
                t.removeSubrange(o.lowerBound..<c.upperBound)
            }
        }
        return t.trimmingCharacters(in: .whitespaces)
    }

    /// Format LRC: "[01:23.45] teks" (bisa beberapa timestamp di satu baris)
    nonisolated static func parseLRC(_ lrc: String) -> [Line] {
        var result: [Line] = []
        for raw in lrc.components(separatedBy: .newlines) {
            var rest = Substring(raw)
            var times: [Double] = []
            while rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
                let tag = rest[rest.index(after: rest.startIndex)..<close]
                let parts = tag.split(separator: ":")
                if parts.count == 2, let m = Double(parts[0]), let s = Double(parts[1]) {
                    times.append(m * 60 + s)
                }
                rest = rest[rest.index(after: close)...]
            }
            let text = rest.trimmingCharacters(in: .whitespaces)
            for t in times { result.append(Line(time: t, text: text)) }
        }
        return result.sorted { $0.time < $1.time }
    }
}

// MARK: - Tampilan: satu baris lirik di bawah notch

struct LyricsTicker: View {
    @EnvironmentObject var lyrics: LyricsManager
    @EnvironmentObject var np: NowPlayingManager

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.2)) { ctx in
            let i = lyrics.index(at: np.currentPosition(at: ctx.date))
            let text = i.map { lyrics.lines[$0].text } ?? ""
            let shown = text.isEmpty ? "♪" : text

            ZStack {
                Text(shown)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.black.opacity(0.82)))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
                    .frame(maxWidth: 420)
                    .id(i ?? -1)
                    .transition(.asymmetric(
                        insertion: .move(edge: .bottom).combined(with: .opacity),
                        removal: .move(edge: .top).combined(with: .opacity)
                    ))
            }
            .animation(.spring(response: 0.35, dampingFraction: 0.85), value: i)
        }
        .allowsHitTesting(false)
    }
}
