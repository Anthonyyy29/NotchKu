import AppKit

// MARK: - Getaran trackpad buat kucingnya

/// macOS cuma punya ketukan pendek yang kekuatannya nggak bisa diatur, jadi dengkurannya = ketukan rapat.
/// Terasa selama jarinya di trackpad.
@MainActor
final class PetHaptics {
    var isOn = false

    private let perform: (NSHapticFeedbackManager.FeedbackPattern) -> Void
    private var hand: CGPoint?
    private var stroked = ContinuousClock.now
    private var purr: Task<Void, Never>?

    init(perform: @escaping (NSHapticFeedbackManager.FeedbackPattern) -> Void = {
        NSHapticFeedbackManager.defaultPerformer.perform($0, performanceTime: .now)
    }) { self.perform = perform }

    /// Dipegang, dilepas, atau cakarnya kena mainan di tangan user
    func tap() { if isOn { perform(.levelChange) } }

    /// Dipanggil terus selama dia dielus. Dengkurannya berhenti sendiri begitu tangannya diam
    func stroke(at p: CGPoint) {
        guard isOn, p != hand else { return }
        hand = p
        stroked = .now
        guard purr == nil else { return }
        purr = Task {
            let start = ContinuousClock.now
            var next = start
            while isOn, .now - stroked < .milliseconds(250) {
                let beat = Self.beat(at: (next - start) / .seconds(1))
                if beat.taps { perform(.alignment) }
                // dihitung dari jadwalnya, biar telat sedikit nggak menumpuk; telat banyak → mulai lagi dari sekarang
                next = max(next, .now - .milliseconds(10)) + .seconds(beat.wait)
                try? await Task.sleep(until: next, tolerance: .milliseconds(1))
            }
            purr = nil
        }
    }

    /// Irama pilihan user dari tiga percobaan: embus 1 detik, diam, tarik napas sedikit lebih jarang, diam
    nonisolated static func beat(at t: TimeInterval) -> (taps: Bool, wait: TimeInterval) {
        let t = t.truncatingRemainder(dividingBy: 2), gap = 1 / 28.0
        if t < 1 { return (true, gap) }
        if t < 1.12 { return (false, 1.12 - t) }
        if t < 1.87 { return (true, gap / 0.75) }
        return (false, 2.001 - t)
    }
}
