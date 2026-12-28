import Foundation
import SwiftUI
import AppKit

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

    // Baris yang lagi dinyanyiin, udah dibelah buat kiri & kanan notch
    @Published private(set) var currentIndex: Int?
    @Published private(set) var leftText = ""
    @Published private(set) var rightText = ""

    /// true = dibelah kiri+kanan notch, false = semua di kiri
    var splitLayout = true {
        didSet { if oldValue != splitLayout { recomputeSplit() } }
    }
    /// Posisi lagu sekarang (detik), diisi dari NowPlayingManager
    var positionProvider: (() -> Double)?

    private var tickTimer: Timer?

    // Ukuran teks & batas lebar tiap sisi pulau
    static let fontSize: CGFloat = 11.5
    static let nsFont = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
    static var font: Font { .system(size: fontSize, weight: .semibold) }
    static let maxSideSplit: CGFloat = 260
    static let maxSideLeftOnly: CGFloat = 320
    /// ruang di luar teks: kiri = padding + cover + jarak, kanan = jarak + equalizer + padding
    static let leftChrome: CGFloat = 12 + 20 + 8 + 12
    static let rightChrome: CGFloat = 12 + 8 + 18 + 12

    static func textWidth(_ text: String) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        let w = (text as NSString).size(withAttributes: [.font: nsFont]).width
        return ceil(w) + 2
    }

    /// Lebar pulau di kiri & kanan notch buat baris yang sekarang (ngikutin panjang teks)
    var islandInsets: (left: CGFloat, right: CGFloat) {
        let maxSide = splitLayout ? Self.maxSideSplit : Self.maxSideLeftOnly
        let left = min(maxSide, max(42, Self.leftChrome + Self.textWidth(leftText)))
        let right = rightText.isEmpty
            ? 42
            : min(Self.maxSideSplit, max(42, Self.rightChrome + Self.textWidth(rightText)))
        return (left, right)
    }

    /// Kapan baris sekarang mulai & berapa lama (buat teks jalan kalau kepanjangan)
    var currentTiming: (start: Double, duration: Double) {
        guard let i = currentIndex, i < lines.count else { return (0, 4) }
        let start = lines[i].time
        let next = i + 1 < lines.count ? lines[i + 1].time : start + 5
        return (start, max(next - start, 1))
    }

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
            updateTicking()
            return
        }
        if let cached = cache[key] {
            lines = cached
            state = cached.isEmpty ? .notFound : .synced
            currentIndex = nil
            updateTicking()
            return
        }

        state = .loading
        lines = []
        currentIndex = nil
        updateTicking()
        task = Task { [weak self] in
            let found = await LyricsManager.fetch(title: title, artist: artist, duration: duration)
            guard let self, !Task.isCancelled, self.currentKey == key else { return }
            self.cache[key] = found
            self.lines = found
            self.state = found.isEmpty ? .notFound : .synced
            self.updateTicking()
        }
    }

    func clear() {
        task?.cancel()
        currentKey = ""
        lines = []
        state = .idle
        updateTicking()
    }

    // MARK: Ikutin lagu (cek baris aktif 7x per detik, cuma kalau ada lirik)

    private func updateTicking() {
        if state == .synced, tickTimer == nil {
            tickTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            tick()
        } else if state != .synced {
            tickTimer?.invalidate()
            tickTimer = nil
            if currentIndex != nil { currentIndex = nil }
            recomputeSplit()
        }
    }

    private func tick() {
        guard let position = positionProvider?() else { return }
        let i = index(at: position)
        if i != currentIndex {
            currentIndex = i
            recomputeSplit()
        }
    }

    private func recomputeSplit() {
        let text: String
        if let i = currentIndex, i < lines.count, !lines[i].text.isEmpty {
            text = lines[i].text
        } else {
            text = "♪"
        }
        let parts = splitLayout ? Self.split(text) : (text, "")
        if leftText != parts.0 { leftText = parts.0 }
        if rightText != parts.1 { rightText = parts.1 }
    }

    /// Belah di spasi yang bikin kiri & kanan paling seimbang lebarnya
    static func split(_ text: String) -> (String, String) {
        let words = text.split(separator: " ").map(String.init)
        guard words.count >= 2 else { return (text, "") }
        var best = (text, "")
        var bestDiff = CGFloat.greatestFiniteMagnitude
        for k in 1..<words.count {
            let l = words[..<k].joined(separator: " ")
            let r = words[k...].joined(separator: " ")
            let diff = abs((textWidth(l) + leftChrome) - (textWidth(r) + rightChrome))
            if diff < bestDiff {
                bestDiff = diff
                best = (l, r)
            }
        }
        return best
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
        let mainArtist = mainArtist(artist)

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

    /// "LAUV dan LANY" → "LAUV" (YT Music berbahasa Indonesia nulisnya pakai "dan")
    nonisolated static func mainArtist(_ artist: String) -> String {
        artist.replacingOccurrences(of: " dan ", with: ",").components(separatedBy: CharacterSet(charactersIn: ",&"))
            .first?.trimmingCharacters(in: .whitespaces) ?? artist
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

// MARK: - Tampilan: lirik di dalam pulau (dibelah kiri & kanan notch)

/// Isi pulau waktu ada lirik:  [cover] separuh kiri ║ notch ║ separuh kanan [equalizer]
struct LyricsIsland: View {
    @EnvironmentObject var lyrics: LyricsManager
    @EnvironmentObject var np: NowPlayingManager
    @EnvironmentObject var vm: NotchViewModel

    var body: some View {
        let insets = vm.closedInsets
        let timing = lyrics.currentTiming
        let id = lyrics.currentIndex ?? -1

        HStack(spacing: 0) {
            // Kiri notch: teks rata kanan, biar nyambung ke sisi kanan "lewat belakang" notch
            HStack(spacing: 8) {
                ArtworkView(image: np.artwork, size: 20, corner: 5)
                LineSwap(id: id) {
                    MarqueeText(text: lyrics.leftText,
                                alignment: lyrics.rightText.isEmpty ? .leading : .trailing,
                                start: timing.start, duration: timing.duration, phase: .first)
                }
            }
            .padding(.leading, 12)
            .padding(.trailing, 12)
            .frame(width: insets.left)

            Color.clear.frame(width: vm.notchSize.width)

            // Kanan notch: lanjutan lirik + equalizer
            HStack(spacing: 8) {
                if !lyrics.rightText.isEmpty {
                    LineSwap(id: id) {
                        MarqueeText(text: lyrics.rightText, alignment: .leading,
                                    start: timing.start, duration: timing.duration, phase: .second)
                    }
                } else {
                    Spacer(minLength: 0)
                }
                EqualizerView(playing: np.isPlaying)
            }
            .padding(.leading, 12)
            .padding(.trailing, 12)
            .frame(width: insets.right)
        }
        .allowsHitTesting(false)
    }
}

/// Ganti baris: yang lama geser ke atas, yang baru masuk dari bawah
private struct LineSwap<Content: View>: View {
    let id: Int
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack {
            content()
                .id(id)
                .transition(.asymmetric(
                    insertion: .move(edge: .bottom).combined(with: .opacity),
                    removal: .move(edge: .top).combined(with: .opacity)
                ))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: id)
    }
}

/// Teks satu baris. Kalau kepanjangan → jalan pelan ke kiri sampai kebaca semua
/// sebelum baris berikutnya mulai. Sisi kiri jalan di paruh pertama, sisi kanan di paruh kedua.
struct MarqueeText: View {
    enum Phase { case first, second }

    let text: String
    let alignment: Alignment
    let start: Double
    let duration: Double
    let phase: Phase
    @EnvironmentObject var np: NowPlayingManager

    var body: some View {
        GeometryReader { geo in
            let textW = LyricsManager.textWidth(text)
            let avail = geo.size.width
            let label = Text(text)
                .font(LyricsManager.font)
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(1)
                .fixedSize()

            if textW <= avail {
                label.frame(width: avail, height: geo.size.height, alignment: alignment)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { ctx in
                    let elapsed = np.currentPosition(at: ctx.date) - start
                    let half = duration * 0.45
                    let begin = phase == .first ? 0.4 : half
                    let span = max(half - 0.4, 0.6)
                    let p = min(max((elapsed - begin) / span, 0), 1)
                    label
                        .offset(x: -(textW - avail) * CGFloat(p))
                        .frame(width: avail, height: geo.size.height, alignment: .leading)
                }
                .mask {
                    LinearGradient(stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black, location: 0.06),
                        .init(color: .black, location: 0.94),
                        .init(color: .clear, location: 1),
                    ], startPoint: .leading, endPoint: .trailing)
                }
            }
        }
        .clipped()
    }
}

// MARK: - Tombol nyala/mati lirik (di baris tombol musik)

struct LyricsToggleButton: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var lyrics: LyricsManager
    @State private var hover = false

    var body: some View {
        let on = settings.showLyrics
        Button {
            settings.showLyrics.toggle()
        } label: {
            Image(systemName: on ? "quote.bubble.fill" : "quote.bubble")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(on ? Color.white : Color.white.opacity(0.55))
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color.white.opacity(on ? 0.16 : (hover ? 0.1 : 0))))
                .overlay(alignment: .topTrailing) {
                    // titik kecil: oranye = lirik lagu ini nggak ketemu
                    if on && lyrics.state == .notFound {
                        Circle()
                            .fill(Color.orange)
                            .frame(width: 6, height: 6)
                            .offset(x: -3, y: 3)
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.15), value: on)
        .help(helpText)
    }

    private var helpText: String {
        guard settings.showLyrics else { return "Lirik mati — klik buat nyalain" }
        switch lyrics.state {
        case .loading: return "Lagi nyari lirik…"
        case .notFound: return "Lirik lagu ini nggak ketemu — klik buat matiin lirik"
        case .synced, .idle: return "Lirik nyala — klik buat matiin"
        }
    }
}
