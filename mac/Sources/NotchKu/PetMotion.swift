import CoreGraphics
import Foundation

// MARK: - Gerak kucing di layar (murni). Koordinat AppKit: y ke atas, posisi kucing = titik kakinya.

/// Elus = kursor bolak-balik; sekali lewat nggak dihitung
struct StrokeDetector {
    private var anchor: CGPoint?
    private var dir = CGVector.zero
    private var turns: [TimeInterval] = []

    mutating func reset() { self = StrokeDetector() }

    mutating func add(_ p: CGPoint, at t: TimeInterval, minMove: CGFloat = 8) -> Bool {
        guard let a = anchor else { anchor = p; return false }
        let d = CGVector(dx: p.x - a.x, dy: p.y - a.y)
        turns.removeAll { t - $0 >= 0.9 }
        guard hypot(d.dx, d.dy) >= minMove else { return false }
        if d.dx * dir.dx + d.dy * dir.dy < 0 { turns.append(t) }
        dir = d
        anchor = p
        return turns.count >= 2
    }
}

struct PetBall {
    var pos: CGPoint
    var vel = CGVector.zero
    var held = false
    var hits = 0
    var angle: CGFloat = 0

    static let maxSpeed: CGFloat = 900

    static func throwVelocity(_ samples: [(t: TimeInterval, p: CGPoint)]) -> CGVector {
        guard samples.count >= 2, let a = samples.first, let b = samples.last else { return .zero }
        let dt = max(0.05, b.t - a.t)
        let v = CGVector(dx: (b.p.x - a.p.x) / dt, dy: (b.p.y - a.p.y) / dt)
        let k = min(1, maxSpeed / max(1, hypot(v.dx, v.dy)))
        return CGVector(dx: v.dx * k, dy: v.dy * k)
    }

    mutating func roll(_ dt: TimeInterval, in area: CGRect) {
        guard !held else { return }
        pos.x += vel.dx * dt
        pos.y += vel.dy * dt
        angle -= vel.dx * dt / 13
        let k = exp(-1.5 * dt)
        vel.dx *= k
        vel.dy *= k
        if pos.x < area.minX || pos.x > area.maxX { vel.dx *= -0.7 }
        if pos.y < area.minY || pos.y > area.maxY { vel.dy *= -0.7 }
        pos = pos.clamped(to: area)
    }
}

struct PetInput {
    var cursor: CGPoint
    var buttonDown = false
    var typing = false
    var sleepy = false
    /// Lesu / sekarat: rebahan aja, nggak main
    var limp = false
}

enum PetMotionEvent: Equatable { case petted, swat, arrivedHome, ignored }
enum PetGoal: Equatable { case roam, approach, home }

struct PetMotion {
    private(set) var pos: CGPoint
    private(set) var pose = PetPose.sit
    private(set) var flip = false
    var ball: PetBall?
    var goal = PetGoal.roam { didSet { if goal != oldValue { waited = 0; near = false; target = nil } } }
    var dragged = false

    private var bounds: CGRect
    private var door: CGPoint
    private let random: () -> Double
    private var time: TimeInterval = 0
    /// Pose sekarang ditahan sampai kapan
    private var until: TimeInterval = 0
    private var target: CGPoint?
    private var strokes = StrokeDetector()
    private var petUntil: TimeInterval?
    private var followUp: PetPose?
    private var deafUntil: TimeInterval = 0
    private var waited: TimeInterval = 0
    private var near = false

    init(at p: CGPoint, bounds: CGRect, door: CGPoint, random: @escaping () -> Double) {
        self.bounds = bounds
        self.door = door
        self.random = random
        pos = p
        pos = p.clamped(to: walkArea)
    }

    var bodyRect: CGRect { CGRect(x: pos.x - 52, y: pos.y, width: 104, height: 112) }
    var isPetting: Bool { petUntil != nil }
    private var walkArea: CGRect {
        CGRect(x: bounds.minX + 52, y: bounds.minY + 4, width: max(1, bounds.width - 104), height: max(1, bounds.height - 116))
    }
    private var ballArea: CGRect { bounds.insetBy(dx: 13, dy: 13) }

    mutating func setBounds(_ b: CGRect, door: CGPoint) {
        bounds = b
        self.door = door
        target = nil
        pos = pos.clamped(to: walkArea)
        let area = ballArea
        if let p = ball?.pos { ball?.pos = p.clamped(to: area) }
    }

    /// Dipindah tangan user (lagi diseret)
    mutating func carry(to p: CGPoint) {
        pos = p.clamped(to: walkArea)
        target = nil
    }

    mutating func play(_ pose: PetPose, seconds: TimeInterval) {
        self.pose = pose
        flip = false
        target = nil
        until = time + seconds
    }

    mutating func afterPetting(_ pose: PetPose) { followUp = pose }

    /// Ngambek: membelakangi & nggak mau dielus dulu
    mutating func turnAway(seconds: TimeInterval) {
        petUntil = nil
        followUp = nil
        deafUntil = time + seconds
        play(.sulk, seconds: seconds)
    }

    /// Pindah ke tempat lain sekarang juga
    mutating func wander(running: Bool = false) {
        until = 0
        target = randomSpot()
        run = running
    }
    private var run = false

    /// Cuma bolanya yang di luar (kucingnya dikurung)
    mutating func rollBall(_ dt: TimeInterval) {
        let area = ballArea
        ball?.roll(dt, in: area)
    }

    mutating func step(_ dt: TimeInterval, input: PetInput) -> [PetMotionEvent] {
        time += dt
        rollBall(dt)
        if dragged {
            pose = .drag
            flip = false
            petUntil = nil
            strokes.reset()
            return []
        }

        var events: [PetMotionEvent] = []
        if petted(input) {
            if petUntil == nil { events.append(.petted); followUp = nil }
            petUntil = time + 2.2
        }
        if let end = petUntil {
            if time < end {
                let left = input.cursor.x < pos.x
                switch pose {
                case .roll: break
                case _ where pose.isLying: pose = left ? .purrlieLeft : .purrlie
                default: pose = left ? .purrLeft : .purr
                }
                flip = false
                return events
            }
            petUntil = nil
            if goal == .approach { goal = .roam } // kangennya udah kebayar
            play(followUp ?? (pose.isLying ? .sleep : .sit), seconds: 5)
            followUp = nil
        }

        if goal == .home {
            if go(to: door, speed: 270, .run, dt) {
                goal = .roam
                pose = .sit
                events.append(.arrivedHome)
            }
            return events
        }
        if time < deafUntil { return events }
        if input.limp {
            if time >= until || !pose.isLying || pose == .sleep { play(.limp, seconds: 5) }
            return events
        }
        if let b = ball, b.held || b.hits < 6 {
            if chase(b, dt) { events.append(.swat) }
            return events
        }
        if goal == .approach, !input.typing, bounds.contains(input.cursor) {
            if approach(input.cursor, dt) { events.append(.ignored) }
            return events
        }
        rest(dt, sleepy: input.sleepy)
        return events
    }

    // MARK: Bagian-bagiannya

    private mutating func petted(_ input: PetInput) -> Bool {
        guard !input.buttonDown, time >= deafUntil, bodyRect.contains(input.cursor) else {
            strokes.reset()
            return false
        }
        return strokes.add(input.cursor, at: time)
    }

    /// true = udah sampai
    private mutating func go(to p: CGPoint, speed: CGFloat, _ moving: PetPose, _ dt: TimeInterval) -> Bool {
        let p = p.clamped(to: walkArea)
        let dx = p.x - pos.x, dy = p.y - pos.y, d = hypot(dx, dy)
        if d < 5 { return true }
        let m = min(d, speed * dt)
        pos.x += dx / d * m
        pos.y += dy / d * m
        pose = moving
        until = time // pose lama udah lewat; kalau jalannya batal, langsung pilih tingkah baru
        if abs(dx) > 3 { flip = dx < 0 }
        return false
    }

    /// true = bola ditepuk
    private mutating func chase(_ b: PetBall, _ dt: TimeInterval) -> Bool {
        target = nil
        if pose == .pounce, !b.held {
            guard time >= until else { return false }
            let area = ballArea
            let side: CGFloat = b.pos.x > area.minX + area.width * 0.8 ? -1
                : b.pos.x < area.minX + area.width * 0.2 ? 1 : (b.pos.x >= pos.x ? 1 : -1)
            let angle = (random() - 0.5) * 2.2, speed = 260 + random() * 180
            ball?.vel = CGVector(dx: side * cos(angle) * speed, dy: sin(angle) * speed)
            ball?.hits += 1
            flip = false
            if b.hits + 1 >= 6 { play(.roll, seconds: 4) } else { pose = .sit }
            return true
        }
        let side: CGFloat = b.pos.x >= pos.x ? 1 : -1
        let arrived = go(to: CGPoint(x: b.pos.x - side * 62, y: b.pos.y - 10), speed: 270, .run, dt)
        guard arrived || hypot(b.pos.x - pos.x, b.pos.y - pos.y) < 70 else { return false }
        if b.held {
            pose = .sit
            flip = false
        } else {
            pose = .pounce
            flip = side < 0
            until = time + 0.4
        }
        return false
    }

    /// true = dicuekin terlalu lama
    private mutating func approach(_ cursor: CGPoint, _ dt: TimeInterval) -> Bool {
        let far = hypot(cursor.x - pos.x, cursor.y - pos.y)
        if near, far > 160 { near = false }
        if !near {
            let side: CGFloat = pos.x >= cursor.x ? 1 : -1
            let running = far > 300
            near = go(to: CGPoint(x: cursor.x + side * 60, y: cursor.y - 30),
                      speed: running ? 270 : 58, running ? .run : .walk, dt)
            if near { play(.sit, seconds: 20) }
        }
        if near || waited > 0 { waited += dt }
        guard waited >= 20 else { return false }
        goal = .roam
        play(.sulk, seconds: 5)
        return true
    }

    private static let rests: [PetPose] = [.sit, .sit, .lick, .yawn, .stretch, .scratch, .sleep, .roll]

    private mutating func rest(_ dt: TimeInterval, sleepy: Bool) {
        if sleepy {
            if pose != .sleep { play(.sleep, seconds: 5) }
            return
        }
        if let t = target {
            if go(to: t, speed: run ? 270 : 58, run ? .run : .walk, dt) {
                run = false
                pick()
            }
            return
        }
        guard time >= until else { return }
        if pose == .purrlie || pose == .purrlieLeft { play(.sleep, seconds: 5) }
        else if random() < 0.4 { pick() }
        else { target = randomSpot() }
    }

    private mutating func pick() {
        let next = Self.rests[min(Self.rests.count - 1, Int(random() * Double(Self.rests.count)))]
        play(next, seconds: next == .sleep ? 30 : 4 + random() * 6)
    }

    /// Lebih sering ke pinggir bawah
    private func randomSpot() -> CGPoint {
        let a = walkArea
        let height = random() < 0.7 ? 0.25 : 1
        return CGPoint(x: a.minX + random() * a.width, y: a.minY + random() * height * a.height)
    }
}

extension CGPoint {
    func clamped(to r: CGRect) -> CGPoint {
        CGPoint(x: min(r.maxX, max(r.minX, x)), y: min(r.maxY, max(r.minY, y)))
    }
}
