import CoreGraphics
import Foundation

// MARK: - Mainan di layar (murni). Koordinat AppKit: y ke atas.

struct PetToy {
    enum Kind: CaseIterable { case ball, mouse, wand, box }

    let kind: Kind
    /// Bola & bulunya tongkat = tengahnya, tikus & kardus = alasnya
    private(set) var pos: CGPoint
    var vel = CGVector.zero
    private(set) var held: Bool
    /// Tepukan yang kena
    var hits = 0
    /// Dia sudah puas main yang ini. Mainannya tetap di layar
    var done = false
    private(set) var angle: CGFloat = 0
    /// Tangan yang megang tongkat, dan arah tongkatnya
    private var hand: CGPoint
    private var dir: CGFloat = 1
    /// Tikus: masih ditahan cakarnya, dan sisa waktu sebelum belok
    private var pinned: TimeInterval = 0
    private var turnIn: TimeInterval = 0

    static let maxSpeed: CGFloat = 900
    /// Setengah lebar tempat bulu boleh menjauh dari ujung tongkat
    private static let string = CGFloat(PetToyArt.leash) * 2

    init(_ kind: Kind, at p: CGPoint, held: Bool = false) {
        self.kind = kind
        self.held = held
        pos = p
        hand = p
        if held { carry(to: p) }
    }

    /// Ruang geraknya: selalu bisa dijangkau kucing dan nggak kepotong layar
    static func area(_ kind: Kind, in b: CGRect) -> CGRect {
        let (side, bottom, top): (CGFloat, CGFloat, CGFloat)
        switch kind {
        case .ball: (side, bottom, top) = (13, 13, 13)
        case .mouse: (side, bottom, top) = (24, 4, 88)
        case .wand: (side, bottom, top) = (60, 18, 28)
        case .box: (side, bottom, top) = (56, 4, 118)
        }
        return CGRect(x: b.minX + side, y: b.minY + bottom,
                      width: max(1, b.width - side * 2), height: max(1, b.height - bottom - top))
    }

    static func throwVelocity(_ samples: [(t: TimeInterval, p: CGPoint)]) -> CGVector {
        guard samples.count >= 2, let a = samples.first, let b = samples.last else { return .zero }
        let dt = max(0.05, b.t - a.t)
        let v = CGVector(dx: (b.p.x - a.p.x) / dt, dy: (b.p.y - a.p.y) / dt)
        let k = min(1, maxSpeed / max(1, hypot(v.dx, v.dy)))
        return CGVector(dx: v.dx * k, dy: v.dy * k)
    }

    // MARK: Dipegang

    /// Dipegang (lagi) → mainnya mulai dari awal
    mutating func grab() {
        held = true
        hits = 0
        done = false
        vel = .zero
    }

    mutating func carry(to cursor: CGPoint) {
        switch kind {
        case .ball: pos = cursor
        case .mouse: pos = CGPoint(x: cursor.x, y: cursor.y - 8)
        case .box: pos = CGPoint(x: cursor.x, y: cursor.y - 16)
        case .wand: hand = cursor
        }
    }

    /// Cuma bola yang bisa dilempar; tongkat tergeletak
    mutating func release(_ v: CGVector) {
        held = false
        vel = kind == .ball ? v : .zero
        if kind == .wand { done = true }
    }

    // MARK: Gerak

    /// `chased` = kucingnya lagi bisa ngejar; kalau nggak, tikusnya diam
    mutating func move(_ dt: TimeInterval, in bounds: CGRect, chased: Bool, random: () -> Double) {
        if held {
            if kind == .wand { swing(dt, in: bounds) }
            return
        }
        let area = Self.area(kind, in: bounds)
        switch kind {
        case .ball:
            angle -= vel.dx * dt / 13
            let k = exp(-1.5 * dt)
            slide(dt, in: area)
            vel.dx *= k
            vel.dy *= k
        case .mouse:
            pinned -= dt
            turnIn -= dt
            if !chased || done || pinned > 0 {
                vel = .zero
            } else if turnIn <= 0 {
                let a = random() * 2 * .pi, speed = 90 + random() * 110
                turnIn = 0.5 + random() * 0.9
                vel = CGVector(dx: cos(a) * speed, dy: sin(a) * speed / 2)
            }
            if vel.dx != 0 { dir = vel.dx < 0 ? -1 : 1 }
            slide(dt, in: area)
        case .wand:
            pos = pos.clamped(to: area)
        case .box: // dilepas ketinggian → jatuh sampai bisa dijangkau
            vel.dy = pos.y > area.maxY ? -440 : 0
            pos = CGPoint(x: min(area.maxX, max(area.minX, pos.x)),
                          y: vel.dy < 0 ? max(area.maxY, pos.y + vel.dy * dt) : max(area.minY, pos.y))
        }
    }

    private mutating func slide(_ dt: TimeInterval, in area: CGRect) {
        pos.x += vel.dx * dt
        pos.y += vel.dy * dt
        if pos.x < area.minX || pos.x > area.maxX { vel.dx *= -0.7 }
        if pos.y < area.minY || pos.y > area.maxY { vel.dy *= -0.7 }
        pos = pos.clamped(to: area)
    }

    private var tip: CGPoint { CGPoint(x: hand.x + 28 * dir, y: hand.y + 28) }

    /// Bulunya mengayun di ujung tali
    private mutating func swing(_ dt: TimeInterval, in bounds: CGRect) {
        if hand.x > bounds.maxX - 68 { dir = -1 } else if hand.x < bounds.minX + 68 { dir = 1 }
        var left = dt
        while left > 0 { // langkahnya kecil, biar tetap tenang waktu Mac-nya sempat macet
            let h = min(left, 1 / 60)
            left -= h
            rein()
            vel.dx += ((tip.x - pos.x) * 70 - vel.dx * 5) * h
            vel.dy += ((tip.y - 48 - pos.y) * 110 - vel.dy * 9) * h
            pos.x += vel.dx * h
            pos.y += vel.dy * h
        }
        rein()
    }

    private mutating func rein() {
        let d = hypot(pos.x - tip.x, pos.y - tip.y)
        guard d > Self.string else { return }
        let k = Self.string / d
        pos = CGPoint(x: tip.x + (pos.x - tip.x) * k, y: tip.y + (pos.y - tip.y) * k)
    }

    mutating func keep(in bounds: CGRect) { pos = pos.clamped(to: Self.area(kind, in: bounds)) }

    /// Tikus: ketangkap
    mutating func pin(_ seconds: TimeInterval) {
        pinned = seconds
        vel = .zero
    }

    /// Tikus: lepas & kabur
    mutating func flee(_ v: CGVector) {
        pinned = 0
        turnIn = 0.9
        vel = v
    }

    // MARK: Tampilan

    func look(at time: TimeInterval) -> PetToyLook {
        switch kind {
        case .ball: return .ball
        case .mouse: return .mouse(flip: dir < 0, tail: vel.dx == 0 ? nil : Int(time * 10))
        case .wand where held:
            return .wand(dir: Int(dir), dx: Int(((pos.x - tip.x) / 2).rounded()), dy: Int(((tip.y - pos.y) / 2).rounded()))
        case .wand: return .wandDown(dir: Int(dir))
        case .box: return .box
        }
    }

    /// Titik di layar yang jadi tengah gambarnya
    var anchor: CGPoint { kind == .wand && held ? tip : pos }

    /// Bagian yang bisa dipegang
    var grip: CGRect {
        switch kind {
        case .ball: return CGRect(x: pos.x - 13, y: pos.y - 13, width: 26, height: 26)
        case .mouse: return CGRect(x: pos.x - 18, y: pos.y - 2, width: 36, height: 22)
        case .wand: return CGRect(x: dir > 0 ? pos.x - 58 : pos.x - 12, y: pos.y - 18, width: 70, height: 26)
        case .box: return CGRect(x: pos.x - 40, y: pos.y, width: 80, height: 34)
        }
    }
}

/// Dia di dalam kardus. Dipakai di layar dan di kamar
struct PetBoxStay {
    /// Turun sekian piksel (lihat `PetSprites.boxed`): 0 duduk, 12 ngumpet tinggal mata, −8 rebahan
    var duck = 0
    private let end: TimeInterval

    init(at time: TimeInterval, _ t: PetTraits) { end = time + 45 * pow(2, -t[.lively]) }

    /// Tingkah berikutnya. nil = dia keluar. `watched` = ada kursor di dekatnya, jadi dia nongol terus
    func next(at time: TimeInterval, _ t: PetTraits, tired: Bool, watched: Bool,
              random: () -> Double) -> (pose: PetPose, seconds: TimeInterval, duck: Int)? {
        if time > end, !tired { return nil }
        if tired || random() < 0.3 - 0.3 * t[.lively] { return (.sleep, 20, -8) }
        return (.sit, 2 + random() * 3, duck == 0 && !watched ? 12 : 0)
    }
}
