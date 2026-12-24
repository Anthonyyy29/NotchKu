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

struct PetInput {
    var cursor: CGPoint
    var buttonDown = false
    var typing = false
    var sleepy = false
    /// Energinya tinggal sedikit: di kardus dia tidur
    var tired = false
    /// Lesu / sekarat: rebahan aja, nggak main
    var limp = false
}

enum PetMotionEvent: Equatable { case petted, swat, teased, arrivedHome, ignored }
/// `follow` = habis dielus ikut kursor, `prank` = menerkam kursor
enum PetGoal: Equatable { case roam, approach, follow, prank, home }

struct PetMotion {
    private(set) var pos: CGPoint
    private(set) var pose = PetPose.sit
    private(set) var flip = false
    var toy: PetToy?
    /// Ada selama dia di dalam kardusnya
    private(set) var stay: PetBoxStay?
    /// Lagi sibuk sama mainannya
    private(set) var isPlaying = false
    var traits = PetTraits()
    var goal = PetGoal.roam { didSet { if goal != oldValue { begin(goal) } } }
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
    private var followUp: PetReaction?
    private var deafUntil: TimeInterval = 0
    private var waited: TimeInterval = 0
    private var near = false
    private var followUntil: TimeInterval = 0
    /// Terkaman ke kursor yang tersisa
    private var tricks = 0
    /// Lari keliling yang tersisa
    private var laps = 0
    /// Tikusnya baru lepas → dikasih jarak dulu
    private var headStart: TimeInterval = 0
    /// Ayunan cakar yang ini sudah kena
    private var struck = false
    private struct Hop { let from, to: CGPoint; let start: TimeInterval; let enters: Bool }
    private var hop: Hop?

    init(at p: CGPoint, bounds: CGRect, door: CGPoint, random: @escaping () -> Double) {
        self.bounds = bounds
        self.door = door
        self.random = random
        pos = p
        pos = p.clamped(to: walkArea)
    }

    var bodyRect: CGRect { CGRect(x: pos.x - 52, y: pos.y, width: 104, height: 112) }
    var isPetting: Bool { petUntil != nil }
    /// Lagi menerkam kursor → jangan sampai menghalangi klik
    var passesClicks: Bool { goal == .prank }
    private var walkArea: CGRect {
        CGRect(x: bounds.minX + 52, y: bounds.minY + 4, width: max(1, bounds.width - 104), height: max(1, bounds.height - 116))
    }

    private mutating func begin(_ g: PetGoal) {
        waited = 0
        near = false
        target = nil
        switch g {
        case .home: stay = nil; hop = nil
        case .follow: followUntil = time + 20
        case .prank: tricks = 1 + Int((2 * max(0, traits[.cheeky])).rounded()); until = 0
        case .roam, .approach: break
        }
    }

    mutating func setBounds(_ b: CGRect, door: CGPoint) {
        bounds = b
        self.door = door
        target = nil
        pos = pos.clamped(to: walkArea)
        toy?.keep(in: b)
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
        settle()
    }

    /// Di kardus: rebahan → naik sedikit biar kelihatan, selain itu tegak
    private mutating func settle() { stay?.duck = pose.isLying ? -8 : 0 }

    mutating func afterPetting(_ r: PetReaction) { followUp = r }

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
        laps = running ? 1 + Int((random() * 3 * max(0, traits[.lively])).rounded()) : 0
    }

    /// `chased: false` = cuma mainannya yang di luar
    mutating func moveToy(_ dt: TimeInterval, chased: Bool) {
        toy?.move(dt, in: bounds, chased: chased, random: random)
    }

    mutating func dropToy(velocity: CGVector) { toy?.release(velocity) }

    mutating func step(_ dt: TimeInterval, input: PetInput) -> [PetMotionEvent] {
        time += dt
        isPlaying = false
        moveToy(dt, chased: goal != .home && !input.limp)
        if dragged {
            if stay != nil { toy?.done = true } // ditarik keluar → nggak langsung masuk lagi
            stay = nil
            hop = nil
            pose = .drag
            flip = false
            petUntil = nil
            strokes.reset()
            return []
        }
        if stay != nil {
            if let box = toy, box.kind == .box { pos = CGPoint(x: box.pos.x, y: box.pos.y + 6) }
            else { stay = nil; play(.sit, seconds: 1) } // kardusnya diambil
        }
        if hop != nil {
            fly()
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
                settle()
                return events
            }
            petUntil = nil
            if goal != .home { goal = .roam } // kangennya udah kebayar
            respond(followUp ?? (pose.isLying ? .sleep : .sit))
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
        if stay != nil {
            sitInBox(input)
            return events
        }
        if let t = toy, !t.done {
            switch t.kind {
            case .ball, .mouse:
                isPlaying = true
                if chase(t, dt) { events.append(.swat) }
                return events
            case .wand where t.held:
                isPlaying = true
                if bat(t, dt) { events.append(.swat) }
                return events
            case .box where !t.held:
                isPlaying = true
                climb(into: t, dt)
                return events
            case .wand, .box: break
            }
        }
        if goal == .follow, time >= followUntil {
            goal = .roam
            play(.sit, seconds: 2)
        }
        if goal != .roam, canReach(input) {
            if goal == .prank {
                if tease(input.cursor, dt) { events.append(.teased) }
            } else if approach(input.cursor, dt) {
                events.append(.ignored)
            }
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

    /// Kursornya nggak diganggu waktu kamu ngetik
    private func canReach(_ input: PetInput) -> Bool { !input.typing && bounds.contains(input.cursor) }

    /// Habis dielus. Yang rebahan tetap rebahan, yang di kardus tetap di kardus
    private mutating func respond(_ r: PetReaction) {
        let lying = pose.isLying
        switch r {
        case .follow where !lying && stay == nil && goal != .home: goal = .follow
        case .walkAway where !lying && stay == nil, .run where !lying && stay == nil:
            wander(running: r == .run || traits[.clingy] < -0.7)
        default:
            let p = stay == nil ? r.pose(lying: lying) : .sit
            play(lying && !p.isLying ? .sleep : p, seconds: 5)
        }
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

    /// Lari ke sampingnya, lalu merunduk siap menerkam. true = sudah merunduk
    private mutating func stalk(_ p: CGPoint, _ dt: TimeInterval, seconds: TimeInterval) -> Bool {
        let side: CGFloat = p.x >= pos.x ? 1 : -1
        guard go(to: CGPoint(x: p.x - side * 62, y: p.y - 10), speed: 270, .run, dt)
            || hypot(p.x - pos.x, p.y - pos.y) < 70 else { return false }
        pose = .pounce
        flip = side < 0
        until = time + seconds
        return true
    }

    /// Bola & tikus: dikejar, diterkam, lalu lepas lagi. true = kena
    private mutating func chase(_ t: PetToy, _ dt: TimeInterval) -> Bool {
        target = nil
        let side: CGFloat = t.pos.x >= pos.x ? 1 : -1
        if t.held { // ditunggu di dekatnya
            if go(to: CGPoint(x: t.pos.x - side * 62, y: t.pos.y - 10), speed: 270, .run, dt)
                || hypot(t.pos.x - pos.x, t.pos.y - pos.y) < 70 {
                pose = .sit
                flip = false
            }
            return false
        }
        guard pose == .pounce else {
            guard time >= headStart else { return false }
            if stalk(t.pos, dt, seconds: t.kind == .mouse ? 0.8 : 0.4), t.kind == .mouse { toy?.pin(0.8) }
            return false
        }
        guard time >= until else { return false }
        let area = PetToy.area(t.kind, in: bounds)
        let away: CGFloat = t.pos.x > area.minX + area.width * 0.8 ? -1
            : t.pos.x < area.minX + area.width * 0.2 ? 1 : side
        let angle = (random() - 0.5) * 2.2
        if t.kind == .mouse {
            toy?.flee(CGVector(dx: away * cos(angle) * 380, dy: sin(angle) * 190))
            headStart = time + 0.4
        } else {
            let speed = 260 + random() * 180
            toy?.vel = CGVector(dx: away * cos(angle) * speed, dy: sin(angle) * speed)
        }
        flip = false
        pose = .sit
        hit()
        return true
    }

    /// Bulunya tongkat: berdiri menepuk, atau menerkam kalau di lantai. true = kena
    private mutating func bat(_ t: PetToy, _ dt: TimeInterval) -> Bool {
        target = nil
        // jarak badannya ke bulu: (samping, atas)
        func reach(_ p: PetPose) -> (CGFloat, CGFloat) { p == .pounce ? (62, 10) : (34, 56) }
        if pose == .claw || pose == .pounce, time < until {
            let (dx, dy) = reach(pose), side: CGFloat = flip ? -1 : 1
            guard !struck, time > until - 0.45,
                  abs(pos.x + side * dx - t.pos.x) < 36, abs(pos.y + dy - t.pos.y) < 40 else { return false }
            struck = true
            toy?.vel.dx += side * 300
            toy?.vel.dy += 140
            hit()
            return true
        }
        let swing: PetPose = t.pos.y < walkArea.minY + 36 ? .pounce : .claw
        let (dx, dy) = reach(swing), side: CGFloat = t.pos.x >= pos.x ? 1 : -1
        let spot = CGPoint(x: t.pos.x - side * dx, y: t.pos.y - dy).clamped(to: walkArea)
        if go(to: spot, speed: 270, .run, dt) || hypot(spot.x - pos.x, spot.y - pos.y) < 24 {
            play(swing, seconds: 0.6)
            flip = side < 0
            struck = false
        }
        return false
    }

    /// Satu tepukan kena. Sudah cukup → capek, mainannya ditinggal
    private mutating func hit() {
        guard var t = toy else { return }
        t.hits += 1
        t.done = t.hits >= traits.swats
        toy = t
        if t.done { play(.roll, seconds: 4) }
    }

    // MARK: Kardus

    private mutating func climb(into box: PetToy, _ dt: TimeInterval) {
        target = nil
        let side: CGFloat = pos.x >= box.pos.x ? 1 : -1, far = abs(pos.x - box.pos.x) > 260
        guard go(to: CGPoint(x: box.pos.x + side * 72, y: box.pos.y - 4), speed: far ? 270 : 100, far ? .run : .walk, dt)
            || hypot(box.pos.x - pos.x, box.pos.y - pos.y) < 60 else { return }
        hop = Hop(from: pos, to: CGPoint(x: box.pos.x, y: box.pos.y + 6), start: time, enters: true)
    }

    private mutating func climbOut() {
        guard let box = toy?.pos else { return }
        toy?.done = true
        stay = nil
        let side: CGFloat = box.x > bounds.midX ? -1 : 1
        hop = Hop(from: pos, to: CGPoint(x: box.x + side * 76, y: box.y - 4).clamped(to: walkArea), start: time, enters: false)
    }

    /// Lagi di udara, masuk atau keluar kardus
    private mutating func fly() {
        guard let h = hop else { return }
        let p = min(1, (time - h.start) / 0.4)
        pos = CGPoint(x: h.from.x + (h.to.x - h.from.x) * p,
                      y: h.from.y + (h.to.y - h.from.y) * p + (p < 1 ? sin(p * .pi) * 32 : 0))
        pose = .run
        flip = h.to.x < h.from.x
        guard p == 1 else { return }
        hop = nil
        if h.enters, toy?.kind == .box { stay = PetBoxStay(at: time, traits) }
        play(.sit, seconds: 1.5)
    }

    private mutating func sitInBox(_ input: PetInput) {
        guard let s = stay, let box = toy else { return }
        let close = hypot(input.cursor.x - box.pos.x, input.cursor.y - box.pos.y - 40) < 96
        if s.duck > 0, close { // nongol, yang usil sekalian mencakar
            let paws = traits[.cheeky] > 1.0 / 3
            play(paws ? .claw : .sit, seconds: paws ? 1 : 2)
            flip = paws && input.cursor.x < pos.x
            return
        }
        guard time >= until else { return }
        if box.held { return play(.sit, seconds: 1) } // lagi diangkat
        guard !(goal == .approach && canReach(input)),
              let n = s.next(at: time, traits, tired: input.tired, watched: close, random: random) else { return climbOut() }
        play(n.pose, seconds: n.seconds)
        stay?.duck = n.duck
    }

    // MARK: Kursor

    /// Menerkam kursornya beberapa kali. true = sudah puas
    private mutating func tease(_ cursor: CGPoint, _ dt: TimeInterval) -> Bool {
        guard time >= until else { return false }
        guard pose == .pounce else {
            _ = stalk(cursor, dt, seconds: 0.4)
            return false
        }
        tricks -= 1
        play(.sit, seconds: tricks > 0 ? 0.5 : 2)
        if tricks > 0 { return false }
        goal = .roam
        return true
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
        guard goal == .approach, waited >= traits.patience else { return false }
        goal = .roam
        play(.sulk, seconds: traits.sulk / 2)
        return true
    }

    // MARK: Santai

    private mutating func rest(_ dt: TimeInterval, sleepy: Bool) {
        if sleepy {
            if pose != .sleep { play(.sleep, seconds: 5) }
            return
        }
        if let t = target {
            if go(to: t, speed: laps > 0 ? 270 : 58, laps > 0 ? .run : .walk, dt) {
                laps -= 1
                if laps > 0 { target = randomSpot() } else { pick() }
            }
            return
        }
        guard time >= until else { return }
        let e = traits[.lively]
        if pose == .purrlie || pose == .purrlieLeft { play(.sleep, seconds: 5) }
        else if toy?.kind == .box, goal == .roam, random() < 0.2 { toy?.done = false } // masuk lagi
        else if random() < 0.6 + 0.3 * e { wander(running: random() < 0.6 * e) }
        else { pick() }
    }

    private mutating func pick() {
        let next = traits.idle(random())
        play(next, seconds: next == .sleep ? 30 : (4 + random() * 6) * (1 - 0.4 * traits[.lively]))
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
