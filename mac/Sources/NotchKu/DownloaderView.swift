import AppKit
import SwiftUI

// MARK: - Tab Media Downloader (Spotify, YouTube, Instagram)

struct DownloaderView: View {
    @EnvironmentObject var downloader: DownloaderManager
    @EnvironmentObject var clipboard: ClipboardManager
    @EnvironmentObject var vm: NotchViewModel

    @State private var urlText = ""
    @State private var copiedInstallCmd = false
    @FocusState private var inputFocused: Bool

    private var detectedInputPlatform: DownloadPlatform? {
        DownloadURLParser.parse(urlText)?.platform
    }

    private var showFormatToggle: Bool {
        let p = detectedInputPlatform
        return p == nil || p == .youtube
    }

    /// Cek link valid di clipboard terbaru (pasif, cuma muncul saat tab Download dibuka)
    private var clipboardCandidate: ParsedDownloadURL? {
        let raw = NSPasteboard.general.string(forType: .string)
            ?? clipboard.items.first(where: { $0.kind == .text })?.text
            ?? ""
        guard let parsed = DownloadURLParser.parse(raw) else { return nil }
        // Jangan tawarkan lagi kalau sudah ada di daftar antrean / barusan diketik
        if downloader.items.contains(where: { $0.sourceURL == parsed.canonicalURL }) { return nil }
        if urlText.trimmingCharacters(in: .whitespacesAndNewlines) == raw.trimmingCharacters(in: .whitespacesAndNewlines) {
            return nil
        }
        return parsed
    }

    var body: some View {
        ZStack {
            VStack(spacing: 6) {
                inputBar
                contextBanner
                queueArea
            }
            .blur(radius: downloader.pendingPrompt != nil ? 3 : 0)
            .allowsHitTesting(downloader.pendingPrompt == nil)

            if let prompt = downloader.pendingPrompt {
                PlaylistConfirmOverlay(
                    prompt: prompt,
                    onCancel: { downloader.cancelPlaylistPrompt() },
                    onSingle: { downloader.confirmPlaylist(downloadAll: false) },
                    onDownloadAll: { downloader.confirmPlaylist(downloadAll: true) }
                )
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .animation(.easeOut(duration: 0.16), value: downloader.pendingPrompt?.id)
        .onChange(of: inputFocused) { _, focused in
            downloader.isEditingInput = focused
        }
        .onDisappear {
            inputFocused = false
            downloader.isEditingInput = false
        }
    }

    // MARK: - Bar input URL

    private var inputBar: some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: detectedInputPlatform?.icon ?? "link")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(platformColor(detectedInputPlatform))
                TextField("Tempel link Spotify, YouTube, atau IG…", text: $urlText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white)
                    .focused($inputFocused)
                    .onSubmit { triggerSubmit() }
                if !urlText.isEmpty {
                    Button {
                        urlText = ""
                        downloader.clearError()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.1)))

            Button {
                pasteAndSubmit()
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "doc.on.clipboard")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text("Paste")
                        .font(.system(size: 10.5, weight: .semibold))
                }
                .foregroundStyle(.white.opacity(0.9))
                .padding(.horizontal, 8)
                .frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.12)))
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .help("Tempel dari clipboard & langsung unduh")

            if showFormatToggle {
                HStack(spacing: 2) {
                    ForEach(YouTubeFormat.allCases) { fmt in
                        let selected = downloader.selectedYouTubeFormat == fmt
                        Button {
                            downloader.selectedYouTubeFormat = fmt
                        } label: {
                            Text(fmt.shortLabel)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(selected ? Color.black : Color.white.opacity(0.7))
                                .padding(.horizontal, 6)
                                .frame(height: 22)
                                .background(Capsule().fill(selected ? Color.white : Color.clear))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(Capsule().fill(Color.white.opacity(0.1)))
                .help("Format unduhan YouTube")
            }

            Button {
                triggerSubmit()
            } label: {
                Group {
                    if downloader.isInspectingLink {
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.8)
                    } else {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 11, weight: .bold))
                    }
                }
                .foregroundStyle(canSubmit ? Color.black : Color.white.opacity(0.4))
                .frame(width: 26, height: 26)
                .background(Circle().fill(canSubmit ? Color.white : Color.white.opacity(0.1)))
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(!canSubmit)
            .help("Mulai unduh")
        }
    }

    private var canSubmit: Bool {
        !urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !downloader.isInspectingLink
    }

    // MARK: - Banner kontekstual (tool hilang / error / chip clipboard)

    @ViewBuilder
    private var contextBanner: some View {
        if downloader.tools.ytDlp == nil {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.yellow)
                Text("yt-dlp belum terpasang")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
                Spacer(minLength: 4)
                Button(copiedInstallCmd ? "Tersalin ✓" : "Salin perintah brew") {
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.setString("brew install yt-dlp gallery-dl", forType: .string)
                    copiedInstallCmd = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { copiedInstallCmd = false }
                }
                .buttonStyle(.plain)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.black)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Capsule().fill(Color.yellow))

                Button("Cek lagi") { downloader.refreshTools() }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.75))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.yellow.opacity(0.14)))
        } else if let err = downloader.inputError {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.red)
                Text(err)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.red.opacity(0.95))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button { downloader.clearError() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.white.opacity(0.5))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.red.opacity(0.14)))
        } else if let cand = clipboardCandidate {
            HStack(spacing: 6) {
                Image(systemName: cand.platform.icon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(platformColor(cand.platform))
                Text("Unduh link \(cand.platform.label) dari clipboard")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.88))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button("Unduh") {
                    downloader.submit(cand.canonicalURL.absoluteString)
                }
                .buttonStyle(.plain)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.black)
                .padding(.horizontal, 8)
                .padding(.vertical, 2.5)
                .background(Capsule().fill(Color.white))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(0.08)))
        }
    }

    // MARK: - Daftar antrean & riwayat

    @ViewBuilder
    private var queueArea: some View {
        if downloader.items.isEmpty {
            VStack(spacing: 3) {
                Text("Salin link Spotify, YouTube, atau Instagram lalu tempel di sini")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.45))
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ZStack(alignment: .bottomTrailing) {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 4) {
                        ForEach(downloader.items) { item in
                            DownloadRow(item: item)
                        }
                    }
                    .padding(.vertical, 1)
                }
                if downloader.hasFinishedItems {
                    Button("Bersihkan") { downloader.clearFinished() }
                        .buttonStyle(.plain)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.65))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.black.opacity(0.75)))
                        .overlay(Capsule().stroke(Color.white.opacity(0.15), lineWidth: 0.5))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Aksi

    private func triggerSubmit() {
        let raw = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        downloader.submit(raw)
        if downloader.inputError == nil {
            urlText = ""
            inputFocused = false
        }
    }

    private func pasteAndSubmit() {
        guard let str = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !str.isEmpty else {
            downloader.clearError()
            return
        }
        urlText = str
        if DownloadURLParser.parse(str) != nil {
            triggerSubmit()
        } else {
            downloader.submit(str)
        }
    }

    private func platformColor(_ platform: DownloadPlatform?) -> Color {
        switch platform {
        case .spotify: return Color(red: 0.12, green: 0.84, blue: 0.38)
        case .youtube: return Color(red: 1.0, green: 0.25, blue: 0.25)
        case .instagram: return Color(red: 0.96, green: 0.38, blue: 0.58)
        case nil: return Color.white.opacity(0.55)
        }
    }
}

// MARK: - Baris item antrean

private struct DownloadRow: View {
    let item: DownloadItem
    @EnvironmentObject var downloader: DownloaderManager

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: item.platform.icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(platformAccent)
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(platformAccent.opacity(0.16)))

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)

                HStack(spacing: 6) {
                    Text(statusText)
                        .font(.system(size: 10))
                        .foregroundStyle(statusColor)
                        .lineLimit(1)
                    if case .downloading(let progress) = item.status, let p = progress {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.14))
                                Capsule().fill(Color.cyan)
                                    .frame(width: max(2, geo.size.width * p))
                            }
                        }
                        .frame(width: 64, height: 4)
                    }
                }
            }

            Spacer(minLength: 4)

            actionButtons
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.06)))
    }

    @ViewBuilder
    private var actionButtons: some View {
        switch item.status {
        case .queued, .preparing, .downloading, .processing:
            Button {
                downloader.cancel(item.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(Color.white.opacity(0.1)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Batalkan")

        case .failed:
            HStack(spacing: 4) {
                Button {
                    downloader.retry(item.id)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(Color.white.opacity(0.12)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Coba lagi")

                Button {
                    downloader.remove(item.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.white.opacity(0.6))
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(Color.white.opacity(0.08)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Hapus")
            }

        case .completed(let urls):
            HStack(spacing: 4) {
                if let first = urls.first {
                    Button {
                        NSWorkspace.shared.open(first)
                    } label: {
                        Text("Buka")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 7)
                            .frame(height: 20)
                            .background(Capsule().fill(Color.white.opacity(0.9)))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting(urls)
                    } label: {
                        Image(systemName: "folder")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.8))
                            .frame(width: 20, height: 20)
                            .background(Circle().fill(Color.white.opacity(0.12)))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Tampilkan di Finder")
                }
            }
        }
    }

    private var statusText: String {
        switch item.status {
        case .queued:
            return item.subtitle.isEmpty ? "Menunggu antrean…" : "\(item.subtitle) · Antre"
        case .preparing:
            return "Menyiapkan…"
        case .downloading(let p):
            if let p { return "Mengunduh \(Int((p * 100).rounded()))%" }
            return "Mengunduh…"
        case .processing:
            return "Memproses…"
        case .completed(let urls):
            return urls.count > 1 ? "Selesai (\(urls.count) file) · Masuk Shelf" : "Selesai · Masuk Shelf"
        case .failed(let msg):
            return msg
        }
    }

    private var statusColor: Color {
        switch item.status {
        case .completed: return .green.opacity(0.9)
        case .failed: return .red.opacity(0.9)
        case .downloading, .processing, .preparing: return .cyan.opacity(0.9)
        case .queued: return .white.opacity(0.5)
        }
    }

    private var platformAccent: Color {
        switch item.platform {
        case .spotify: return Color(red: 0.12, green: 0.84, blue: 0.38)
        case .youtube: return Color(red: 1.0, green: 0.25, blue: 0.25)
        case .instagram: return Color(red: 0.96, green: 0.38, blue: 0.58)
        }
    }
}

// MARK: - Modal konfirmasi playlist / album (inline di dalam notch)

private struct PlaylistConfirmOverlay: View {
    let prompt: PendingPlaylistPrompt
    let onCancel: () -> Void
    let onSingle: () -> Void
    let onDownloadAll: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: prompt.platform.icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(prompt.platform == .spotify ? .green : .red)
                Text(prompt.platform == .spotify ? "Terdeteksi Album / Playlist" : "Terdeteksi Playlist")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
            }

            VStack(spacing: 2) {
                Text("\(prompt.title) · \(prompt.itemCount) item")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
                if prompt.truncatedAt100 {
                    Text("Embed publik Spotify dibatasi 100 lagu pertama.")
                        .font(.system(size: 10))
                        .foregroundStyle(.yellow.opacity(0.9))
                }
            }

            HStack(spacing: 8) {
                Button("Batal", action: onCancel)
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.75))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.white.opacity(0.12)))

                if prompt.canDownloadSingleVideo {
                    Button("1 video saja", action: onSingle)
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Color.white.opacity(0.2)))
                }

                Button("Lanjutkan (\(prompt.itemCount))", action: onDownloadAll)
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.white))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.black.opacity(0.88))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color.white.opacity(0.14), lineWidth: 1)
                )
        )
    }
}
