import AppKit
import AVFoundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers

/// Kamera buat Mirror: tiap frame diolah sendiri (zoom → cermin → filter),
/// jadi yang tampil di notch SAMA PERSIS sama yang kesimpan di foto / video / GIF.
final class CameraManager: NSObject, ObservableObject {
    enum Status { case idle, running, denied, noCamera }

    enum Mode: String, CaseIterable, Identifiable {
        case photo, video, gif
        var id: String { rawValue }
        var label: String {
            switch self {
            case .photo: return "Foto"
            case .video: return "Video"
            case .gif: return "GIF"
            }
        }
        var icon: String {
            switch self {
            case .photo: return "camera.fill"
            case .video: return "video.fill"
            case .gif: return "infinity"
            }
        }
    }

    enum Filter: String, CaseIterable, Identifiable {
        case none, mono, warm, cool, vintage
        var id: String { rawValue }
        var label: String {
            switch self {
            case .none: return "Normal"
            case .mono: return "Hitam Putih"
            case .warm: return "Hangat"
            case .cool: return "Dingin"
            case .vintage: return "Vintage"
            }
        }
    }

    /// Pengaturan olah gambar (dibaca dari thread kamera)
    struct Render {
        var mirrored: Bool
        var zoom: CGFloat
        var filter: Filter
    }

    // MARK: State (selalu diubah di main thread)

    @Published private(set) var status: Status = .idle
    @Published var mode: Mode = .photo { didSet { defaults.set(mode.rawValue, forKey: "cam.mode") } }
    @Published var filter: Filter = .none {
        didSet { defaults.set(filter.rawValue, forKey: "cam.filter"); updateRender() }
    }
    @Published var zoom: Double = 1 {
        didSet { defaults.set(zoom, forKey: "cam.zoom"); updateRender() }
    }
    @Published var mirrored = true { didSet { updateRender() } }
    /// Timer sebelum jepret/rekam: 0 = mati, atau 3 / 5 / 10 detik
    @Published var timerSeconds = 0 { didSet { defaults.set(timerSeconds, forKey: "cam.timerSeconds") } }
    static let timerOptions = [0, 3, 5, 10]
    @Published var recordAudio = true { didSet { defaults.set(recordAudio, forKey: "cam.audio") } }
    @Published var ringLight = false { didSet { defaults.set(ringLight, forKey: "cam.ringLight") } }

    @Published private(set) var isRecording = false
    @Published private(set) var recordingStart: Date?
    @Published private(set) var countdown: Int?
    @Published private(set) var flashToken = 0
    @Published private(set) var gifProgress: Double?
    /// lagi hitung mundur / bikin GIF / nyimpen
    @Published private(set) var busy = false

    /// Dipanggil (di main thread) tiap ada file baru: foto, video, GIF
    var onSaved: ((URL) -> Void)?
    /// Tab Mirror lagi kelihatan atau nggak (kalau nggak & rekaman selesai → kamera dimatiin)
    var previewVisible = false

    /// Layer preview — isinya di-update tiap frame
    let previewLayer: CALayer = {
        let l = CALayer()
        l.contentsGravity = .resizeAspectFill
        l.backgroundColor = NSColor.black.cgColor
        l.masksToBounds = true
        return l
    }()

    // MARK: Internal

    private let defaults = UserDefaults.standard
    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "notchku.camera.session")
    private let videoQueue = DispatchQueue(label: "notchku.camera.frames")
    private let ciContext = CIContext(options: [.cacheIntermediates: false])
    private var configured = false
    private var audioConfigured = false

    private let renderLock = NSLock()
    private var render = Render(mirrored: true, zoom: 1, filter: .none)

    // Cuma diakses di videoQueue
    private var latestImage: CIImage?
    private var recordRequested = false
    private var recordURL: URL?
    private var recordWithAudio = false
    private var writer: AVAssetWriter?
    private var writerVideo: AVAssetWriterInput?
    private var writerAudio: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var writerStarted = false
    private var gifCapturing = false
    private var gifFrames: [CGImage] = []
    private var gifStart = CMTime.invalid
    private var gifLast = CMTime.invalid

    private static let gifDuration = 3.0
    private static let gifFPS = 12.0

    override init() {
        super.init()
        let d = UserDefaults.standard
        mode = Mode(rawValue: d.string(forKey: "cam.mode") ?? "") ?? .photo
        filter = Filter(rawValue: d.string(forKey: "cam.filter") ?? "") ?? .none
        zoom = min(max(d.object(forKey: "cam.zoom") as? Double ?? 1, 1), 3)
        if let saved = d.object(forKey: "cam.timerSeconds") as? Int, Self.timerOptions.contains(saved) {
            timerSeconds = saved
        } else {
            timerSeconds = d.bool(forKey: "cam.timer") ? 3 : 0 // dari versi lama (nyala/mati)
        }
        recordAudio = d.object(forKey: "cam.audio") as? Bool ?? true
        ringLight = d.bool(forKey: "cam.ringLight")
        updateRender()
    }

    private func updateRender() {
        renderLock.lock()
        render = Render(mirrored: mirrored, zoom: CGFloat(zoom), filter: filter)
        renderLock.unlock()
    }

    private func currentRender() -> Render {
        renderLock.lock()
        defer { renderLock.unlock() }
        return render
    }

    // MARK: Nyala / mati

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            run()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] ok in
                DispatchQueue.main.async {
                    if ok { self?.run() } else { self?.status = .denied }
                }
            }
        default:
            status = .denied
        }
    }

    func stop() {
        guard !isRecording else { return }
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning { self.session.stopRunning() }
            DispatchQueue.main.async {
                if self.status == .running { self.status = .idle }
                self.previewLayer.contents = nil
            }
        }
    }

    private func run() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if !self.configured {
                self.session.beginConfiguration()
                if self.session.canSetSessionPreset(.hd1280x720) {
                    self.session.sessionPreset = .hd1280x720
                } else {
                    self.session.sessionPreset = .high
                }
                if let device = AVCaptureDevice.default(for: .video),
                   let input = try? AVCaptureDeviceInput(device: device),
                   self.session.canAddInput(input) {
                    self.session.addInput(input)
                    let output = AVCaptureVideoDataOutput()
                    output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
                    output.alwaysDiscardsLateVideoFrames = true
                    output.setSampleBufferDelegate(self, queue: self.videoQueue)
                    if self.session.canAddOutput(output) {
                        self.session.addOutput(output)
                        self.configured = true
                    }
                }
                self.session.commitConfiguration()
                if !self.configured {
                    DispatchQueue.main.async { self.status = .noCamera }
                    return
                }
            }
            if !self.session.isRunning { self.session.startRunning() }
            DispatchQueue.main.async { self.status = .running }
        }
    }

    /// Tambah mikrofon ke sesi (cuma waktu mau rekam video bersuara)
    private func configureAudio(_ done: @escaping (Bool) -> Void) {
        let proceed = { [weak self] in
            guard let self else { return }
            self.sessionQueue.async {
                if !self.audioConfigured,
                   let mic = AVCaptureDevice.default(for: .audio),
                   let input = try? AVCaptureDeviceInput(device: mic) {
                    self.session.beginConfiguration()
                    let output = AVCaptureAudioDataOutput()
                    if self.session.canAddInput(input), self.session.canAddOutput(output) {
                        self.session.addInput(input)
                        output.setSampleBufferDelegate(self, queue: self.videoQueue)
                        self.session.addOutput(output)
                        self.audioConfigured = true
                    }
                    self.session.commitConfiguration()
                }
                let ok = self.audioConfigured
                DispatchQueue.main.async { done(ok) }
            }
        }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            proceed()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { ok in
                DispatchQueue.main.async { ok ? proceed() : done(false) }
            }
        default:
            done(false)
        }
    }

    // MARK: Tombol jepret

    func shutter() {
        guard status == .running else { return }
        switch mode {
        case .photo:
            guard !busy else { return }
            withCountdown { self.snapPhoto() }
        case .video:
            if isRecording {
                stopRecording()
            } else if !busy {
                withCountdown { self.startRecording() }
            }
        case .gif:
            guard !busy else { return }
            withCountdown { self.startGif() }
        }
    }

    /// Klik tombol timer: Mati → 3 → 5 → 10 → Mati
    func cycleTimer() {
        let options = Self.timerOptions
        let i = options.firstIndex(of: timerSeconds) ?? 0
        timerSeconds = options[(i + 1) % options.count]
    }

    /// Hitung mundur sesuai timer (kalau nyala), angka gede di layar
    private func withCountdown(_ action: @escaping () -> Void) {
        let seconds = timerSeconds
        guard seconds > 0 else {
            action()
            return
        }
        busy = true
        countdown = seconds
        func tick(_ n: Int) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self else { return }
                if n > 1 {
                    self.countdown = n - 1
                    tick(n - 1)
                } else {
                    self.countdown = nil
                    self.busy = false
                    action()
                }
            }
        }
        tick(seconds)
    }

    // MARK: Foto

    private func snapPhoto() {
        busy = true
        flashToken += 1
        let url = Self.newFileURL(ext: "jpg")
        videoQueue.async { [weak self] in
            guard let self else { return }
            var saved: URL?
            if let image = self.latestImage,
               let cg = self.ciContext.createCGImage(image, from: image.extent),
               let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) {
                CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
                if CGImageDestinationFinalize(dest) { saved = url }
            }
            DispatchQueue.main.async {
                self.busy = false
                if let saved { self.onSaved?(saved) }
            }
        }
    }

    // MARK: Video

    private func startRecording() {
        let url = Self.newFileURL(ext: "mov")
        let begin = { [weak self] (withAudio: Bool) in
            guard let self else { return }
            self.isRecording = true
            self.recordingStart = Date()
            self.videoQueue.async {
                self.recordURL = url
                self.recordWithAudio = withAudio
                self.recordRequested = true
            }
        }
        if recordAudio {
            configureAudio { ok in begin(ok) }
        } else {
            begin(false)
        }
    }

    func stopRecording() {
        guard isRecording else { return }
        videoQueue.async { [weak self] in
            guard let self else { return }
            self.recordRequested = false
            guard let writer = self.writer, self.writerStarted else {
                self.resetWriter()
                DispatchQueue.main.async {
                    self.isRecording = false
                    self.recordingStart = nil
                }
                return
            }
            self.writerVideo?.markAsFinished()
            self.writerAudio?.markAsFinished()
            let url = self.recordURL
            self.resetWriter()
            writer.finishWriting {
                DispatchQueue.main.async {
                    self.isRecording = false
                    self.recordingStart = nil
                    if writer.status == .completed, let url { self.onSaved?(url) }
                    if !self.previewVisible { self.stop() }
                }
            }
        }
    }

    private func resetWriter() {
        writer = nil
        writerVideo = nil
        writerAudio = nil
        adaptor = nil
        writerStarted = false
    }

    /// Siapin AVAssetWriter waktu frame pertama setelah tombol rekam ditekan (videoQueue)
    private func setupWriter(size: CGSize, at time: CMTime) {
        guard let url = recordURL, let w = try? AVAssetWriter(outputURL: url, fileType: .mov) else {
            recordRequested = false
            return
        }
        let width = Int(size.width), height = Int(size.height)
        let videoIn = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ])
        videoIn.expectsMediaDataInRealTime = true
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoIn, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ])
        guard w.canAdd(videoIn) else { return }
        w.add(videoIn)

        var audioIn: AVAssetWriterInput?
        if recordWithAudio {
            let a = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVNumberOfChannelsKey: 1,
                AVSampleRateKey: 44_100,
                AVEncoderBitRateKey: 96_000,
            ])
            a.expectsMediaDataInRealTime = true
            if w.canAdd(a) {
                w.add(a)
                audioIn = a
            }
        }

        guard w.startWriting() else { return }
        w.startSession(atSourceTime: time)
        writer = w
        writerVideo = videoIn
        writerAudio = audioIn
        self.adaptor = adaptor
        writerStarted = true
    }

    // MARK: GIF Boomerang

    private func startGif() {
        busy = true
        gifProgress = 0
        videoQueue.async { [weak self] in
            guard let self else { return }
            self.gifFrames = []
            self.gifStart = .invalid
            self.gifLast = .invalid
            self.gifCapturing = true
        }
    }

    /// Maju + mundur (boomerang), loop terus (videoQueue → nulis di background)
    private func finishGif() {
        let frames = gifFrames
        gifFrames = []
        let url = Self.newFileURL(ext: "gif")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let sequence = frames + frames.reversed().dropFirst().dropLast()
            var saved: URL?
            if !sequence.isEmpty,
               let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString,
                                                          sequence.count, nil) {
                let fileProps = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary
                let frameProps = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1.0 / Self.gifFPS]] as CFDictionary
                CGImageDestinationSetProperties(dest, fileProps)
                for frame in sequence { CGImageDestinationAddImage(dest, frame, frameProps) }
                if CGImageDestinationFinalize(dest) { saved = url }
            }
            DispatchQueue.main.async {
                self?.gifProgress = nil
                self?.busy = false
                if let saved { self?.onSaved?(saved) }
            }
        }
    }

    // MARK: Olah gambar

    static func process(_ input: CIImage, _ r: Render) -> CIImage {
        let w = input.extent.width, h = input.extent.height
        var image = input

        // Zoom: potong bagian tengah, lalu besarin lagi ke ukuran penuh
        if r.zoom > 1.01 {
            let cw = w / r.zoom, ch = h / r.zoom
            let crop = CGRect(x: (w - cw) / 2, y: (h - ch) / 2, width: cw, height: ch)
            image = image.cropped(to: crop)
                .transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY)
                    .concatenating(CGAffineTransform(scaleX: r.zoom, y: r.zoom)))
        }

        // Cermin: balik kiri-kanan
        if r.mirrored {
            image = image.transformed(by: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: w, ty: 0))
        }

        switch r.filter {
        case .none:
            break
        case .mono:
            image = image.applyingFilter("CIPhotoEffectMono")
        case .warm:
            image = image.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 1.08, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: 1.02, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 0.86, w: 0),
            ])
        case .cool:
            image = image.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0.9, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: 1.0, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 1.12, w: 0),
            ])
        case .vintage:
            image = image
                .applyingFilter("CISepiaTone", parameters: [kCIInputIntensityKey: 0.6])
                .applyingFilter("CIVignette", parameters: [kCIInputIntensityKey: 1.2, kCIInputRadiusKey: 1.8])
        }

        return image.cropped(to: CGRect(x: 0, y: 0, width: w, height: h))
    }

    /// ~/Pictures/NotchKu/NotchKu 2026-12-14 16.30.12.jpg
    static func newFileURL(ext: String) -> URL {
        let fm = FileManager.default
        let pictures = fm.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Pictures")
        let dir = pictures.appendingPathComponent("NotchKu", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let base = "NotchKu \(f.string(from: Date()))"
        var url = dir.appendingPathComponent(base).appendingPathExtension(ext)
        var n = 2
        while fm.fileExists(atPath: url.path) {
            url = dir.appendingPathComponent("\(base) \(n)").appendingPathExtension(ext)
            n += 1
        }
        return url
    }
}

// MARK: - Frame dari kamera & mikrofon (jalan di videoQueue)

extension CameraManager: AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output is AVCaptureAudioDataOutput {
            if writerStarted, let audio = writerAudio, audio.isReadyForMoreMediaData {
                audio.append(sampleBuffer)
            }
            return
        }

        guard let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let image = Self.process(CIImage(cvPixelBuffer: pixels), currentRender())
        latestImage = image

        // Preview: diperkecil biar ringan
        let scale = min(1, 640 / max(image.extent.width, 1))
        let small = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        if let cg = ciContext.createCGImage(small, from: small.extent) {
            DispatchQueue.main.async { [weak self] in
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self?.previewLayer.contents = cg
                CATransaction.commit()
            }
        }

        // Rekam video
        if recordRequested && writer == nil {
            setupWriter(size: image.extent.size, at: time)
        }
        if writerStarted, let input = writerVideo, input.isReadyForMoreMediaData,
           let pool = adaptor?.pixelBufferPool {
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            if let buffer {
                ciContext.render(image, to: buffer)
                adaptor?.append(buffer, withPresentationTime: time)
            }
        }

        // GIF: ambil 12 frame per detik selama 3 detik
        if gifCapturing {
            if !gifStart.isValid { gifStart = time }
            let elapsed = CMTimeGetSeconds(CMTimeSubtract(time, gifStart))
            if elapsed >= Self.gifDuration {
                gifCapturing = false
                finishGif()
            } else if !gifLast.isValid || CMTimeGetSeconds(CMTimeSubtract(time, gifLast)) >= 1 / Self.gifFPS {
                gifLast = time
                let gifScale = min(1, 420 / max(image.extent.width, 1))
                let g = image.transformed(by: CGAffineTransform(scaleX: gifScale, y: gifScale))
                if let frame = ciContext.createCGImage(g, from: g.extent) { gifFrames.append(frame) }
                let progress = elapsed / Self.gifDuration
                DispatchQueue.main.async { [weak self] in self?.gifProgress = progress }
            }
        }
    }
}
