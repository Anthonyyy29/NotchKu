import SwiftUI

// MARK: - Tab kucing: adopsi, kondisi, dan kamarnya

/// Satuan = piksel kamar. Letak perabot dari contoh (lebar 328), digeser sebanding lebarnya.
struct PetRoomLayout {
    let scale: CGFloat
    let width, height: Int
    let bed, post, bowl, mouse, ball, wand, tub, box, door, window, shelf, picture: Int

    init(size: CGSize) {
        let scale: CGFloat = size.height >= 120 ? 2 : 1.5
        let width = max(1, Int(size.width / scale))
        func at(_ x: Int) -> Int { x * width / 328 }
        self.scale = scale
        self.width = width
        height = max(1, Int(size.height / scale))
        bed = at(32); post = at(78); bowl = at(128); tub = at(222); door = at(300)
        mouse = at(150); ball = at(168); wand = at(190); box = at(264)
        window = at(112); shelf = at(178); picture = at(252)
    }

    var base: Int { height - 5 }

    /// Tempat mainannya di kamar: tengahnya, setengah lebarnya, tingginya
    func place(_ toy: PetToy.Kind) -> (x: Int, half: Int, height: Int) {
        switch toy {
        case .ball: return (ball, 9, 14)
        case .mouse: return (mouse, 9, 13)
        case .wand: return (wand, 10, 38)
        case .box: return (box, 22, 20)
        }
    }
}

/// Kucing selama di kamar
@MainActor
final class PetRoomScene: ObservableObject {
    @Published private(set) var frame = 0
    private(set) var layout: PetRoomLayout
    private(set) var x: CGFloat
    private(set) var pose = PetPose.sit
    private(set) var flip = false
    /// Lagi jalan ke pintu → pintunya kebuka
    private(set) var leaving = false
    /// Ada selama dia di dalam kardus yang di kamar
    private(set) var stay: PetBoxStay?
    /// Tinggi loncatannya
    private(set) var lift: CGFloat = 0
    /// Kursor di kamar. nil = lagi nggak di sini
    var cursor: CGPoint?

    private let random: () -> Double
    private var time: TimeInterval = 0
    private var until: TimeInterval = 2
    private var deafUntil: TimeInterval = 0
    private var petUntil: TimeInterval = 0
    private var next: PetPose?
    private var goal: (x: CGFloat, pose: PetPose, seconds: TimeInterval, flip: Bool, action: () -> Void)?
    private var hop: (from: CGFloat, to: CGFloat, start: TimeInterval, enters: Bool)? { didSet { if hop == nil { lift = 0 } } }
    private var boxHere = true
    private var strokes = StrokeDetector()

    init(layout: PetRoomLayout, state: PetState? = nil, random: @escaping () -> Double = { .random(in: 0..<1) }) {
        self.layout = layout
        self.random = random
        x = CGFloat(layout.post + 25)
        // notch baru dibuka → dari tadi dia udah di sana
        if let state, !Self.isStuck(state), !state.caged, state.hunger != .weak {
            if Self.begs(state) {
                x = CGFloat(layout.bowl + 22)
            } else if Self.naps(state) {
                x = CGFloat(layout.bed)
                play(.sleep, seconds: 30)
            }
        }
    }

    private static func isStuck(_ s: PetState) -> Bool { [.dead, .frozen, .dying].contains(s.look) }
    /// Yang rakus menunggu di mangkuknya begitu mulai lapar
    private static func begs(_ s: PetState) -> Bool { s.needs.full < s.traits.begsAt }
    /// Di rumah energinya selalu naik → selama belum penuh, dia kelihatan tidur
    private static func naps(_ s: PetState) -> Bool { s.needs.energy < 100 }

    func resize(_ l: PetRoomLayout) {
        guard l.width != layout.width || l.height != layout.height else { return }
        x = x / CGFloat(layout.width) * CGFloat(l.width)
        layout = l
        goal = nil
        hop = nil
    }

    func play(_ p: PetPose, seconds: TimeInterval, flip: Bool = false) {
        goal = nil
        leaving = false
        pose = p
        self.flip = flip
        until = time + seconds
        stay?.duck = p.isLying ? -8 : 0
    }

    /// Dipakai begitu tingkah yang sekarang kelar
    func follow(_ p: PetPose) { next = p }

    func go(to target: Int, then p: PetPose, seconds: TimeInterval, flip: Bool = false, leaving: Bool = false,
            action: @escaping () -> Void = {}) {
        goal = (CGFloat(target), p, seconds, flip, action)
        self.leaving = leaving
        stay = nil
        hop = nil
    }

    /// Sudah di situ → tinggal lanjut
    private func settle(at spot: Int, _ p: PetPose, seconds: TimeInterval) {
        if x == CGFloat(spot) { play(p, seconds: seconds) } else { go(to: spot, then: p, seconds: seconds) }
    }

    /// Rawatnya langsung dihitung; jalan ke perabotnya cuma tampilan (notch bisa keburu nutup)
    func serve(_ target: Int, _ p: PetPose, seconds: TimeInterval, flip: Bool = false, pet: PetManager, care: (() -> Void)? = nil) {
        if let care {
            // masih ngerjain yang ini. Yang sekarat makan di tempat, jadi cukup posenya
            guard (goal?.pose ?? pose) != p || (p == .claw && (goal?.x ?? x) != CGFloat(target)) else { return }
            let tooWeak = pet.state?.look == .dying
            care()
            if tooWeak, !pet.isOut { return play(p, seconds: seconds) }
        }
        pet.callHome()
        go(to: target, then: p, seconds: seconds, flip: flip)
    }

    /// Kardusnya diklik
    func climbIn(pet: PetManager) {
        guard stay == nil, hop == nil, goal?.x != CGFloat(layout.box - 38) else { return }
        pet.amuse()
        pet.callHome()
        climbIn()
    }

    private func climbIn() {
        go(to: layout.box - 38, then: .sit, seconds: 0.5) { [weak self] in
            guard let self, self.boxHere else { return }
            self.hop = (self.x, CGFloat(self.layout.box), self.time, true)
        }
    }

    /// Kucing keluar → urusan di kamar yang belum kelar dilupain
    func wentOut() {
        stay = nil
        hop = nil
        play(.sit, seconds: 0)
    }

    func cameIn() {
        let errand = goal // diklik waktu dia masih di luar
        x = CGFloat(layout.door - 4)
        play(.sit, seconds: 1)
        goal = errand
    }

    /// Kursornya masih di badannya dan dia lagi menikmatinya
    var isPetted: Bool { time < petUntil && cursor.map(hits) == true }

    func turnAway(seconds: TimeInterval) {
        petUntil = 0
        next = nil
        deafUntil = time + seconds
        play(.sulk, seconds: seconds)
    }

    func hits(_ p: CGPoint) -> Bool {
        abs(p.x - x) <= 24 && p.y > CGFloat(layout.base - 56) && p.y < CGFloat(layout.base + 3)
    }

    /// Mainan yang keseret dari titik ini. Di badannya → dia yang keseret, kecuali di bagian bawahnya
    func toy(at p: CGPoint, catHome: Bool) -> PetToy.Kind? {
        guard p.y > CGFloat(layout.base - 14) || !catHome || !hits(p) else { return nil }
        return PetToy.Kind.allCases.first {
            let s = layout.place($0)
            return abs(p.x - CGFloat(s.x)) < CGFloat(s.half) && p.y > CGFloat(layout.base - s.height)
        }
    }

    /// Kursor lewat di kamar (piksel kamar, y dari atas). true = baru mulai dielus
    func hover(_ p: CGPoint) -> Bool {
        cursor = p
        guard hop == nil, hits(p), time >= deafUntil else { strokes.reset(); return false }
        guard strokes.add(p, at: time, minMove: 4) else { return false }
        let fresh = time >= petUntil
        petUntil = time + 2.2
        let left = p.x < x
        let petted: PetPose = pose == .roll ? .roll
            : pose.isLying ? (left ? .purrlieLeft : .purrlie) : (left ? .purrLeft : .purr)
        if fresh { next = nil }
        play(petted, seconds: 2.2)
        return fresh
    }

    /// `boxHere: false` = kardusnya lagi di layar
    func step(_ dt: TimeInterval, _ s: PetState, boxHere: Bool = true) {
        time += dt
        frame += 1
        self.boxHere = boxHere
        if Self.isStuck(s) {
            goal = nil
            leaving = false
            stay = nil
            hop = nil
            if s.look == .dead { x = CGFloat(layout.bed + 46) }
            if time >= until, !pose.isLying || s.look == .dying { pose = .limp }
            return
        }
        if let g = goal {
            let d = g.x - x
            guard abs(d) < 1.5 else {
                pose = .walk
                flip = d < 0
                x += (d < 0 ? -1 : 1) * min(abs(d), 34 * dt)
                return
            }
            x = g.x
            play(g.pose, seconds: g.seconds, flip: g.flip)
            g.action()
            return
        }
        if let h = hop {
            let p = min(1, (time - h.start) / 0.4)
            x = h.from + (h.to - h.from) * p
            lift = sin(p * .pi) * 16
            pose = .run
            flip = h.to < h.from
            guard p == 1 else { return }
            hop = nil
            if h.enters { stay = PetBoxStay(at: time, s.traits) }
            play(.sit, seconds: h.enters ? 1.5 : 1)
            return
        }
        if stay != nil {
            if boxHere, s.hunger != .weak { return sitInBox(s) }
            stay = nil
            play(.sit, seconds: 1)
        }
        guard time >= until else { return }
        if let n = next {
            next = nil
            play(n, seconds: 4)
        } else if s.caged {
            settle(at: layout.door - 26, pose == .sulk ? .sit : .sulk, seconds: 4)
        } else if s.hunger == .weak {
            play(.limp, seconds: 5)
        } else if pose == .purrlie || pose == .purrlieLeft {
            play(.sleep, seconds: 5)
        } else if Self.begs(s) {
            settle(at: layout.bowl + 22, .sit, seconds: 4)
        } else if Self.naps(s) {
            settle(at: layout.bed, .sleep, seconds: 30)
        } else if s.look == .dirty {
            play(pose == .scratch ? .sit : .scratch, seconds: 3)
        } else if pose == .sleep || random() < 0.2 + 0.2 * max(0, s.traits[.cheeky]) { // habis bangun: menggaruk tiang
            go(to: layout.post + 17, then: .claw, seconds: 4.5, flip: true)
        } else if boxHere, random() < 0.2 {
            climbIn()
        } else {
            let p = s.traits.idle(random())
            if random() < 0.5 { go(to: 24 + Int(random() * Double(layout.width - 60)), then: p, seconds: 4) }
            else { play(p, seconds: 3 + random() * 3) }
        }
    }

    private func sitInBox(_ s: PetState) {
        guard let now = stay else { return }
        next = nil // di dalam kardus cuma muat duduk & tidur
        x = CGFloat(layout.box)
        let close = cursor.map { hypot($0.x - x, $0.y - CGFloat(layout.base - 20)) < 48 } ?? false
        if now.duck > 0, close { // nongol, yang usil sekalian mencakar
            let paws = s.traits[.cheeky] > 1.0 / 3
            return play(paws ? .claw : .sit, seconds: paws ? 1 : 2, flip: paws && (cursor?.x ?? x) < x)
        }
        guard time >= until else { return }
        if pose == .purrlie || pose == .purrlieLeft { return play(.sleep, seconds: 5) }
        if let n = now.next(at: time, s.traits, tired: s.needs.energy < 40, watched: close, random: random) {
            play(n.pose, seconds: n.seconds)
            stay?.duck = n.duck
        } else {
            stay = nil
            hop = (x, x - 38, time, false)
        }
    }
}

struct PetRoomView: View {
    @EnvironmentObject var pet: PetManager

    var body: some View {
        if let state = pet.state {
            VStack(spacing: 6) {
                PetStatusBar(state: state)
                if let sprites = pet.sprites {
                    GeometryReader { geo in
                        PetRoom(state: state, sprites: sprites, layout: PetRoomLayout(size: geo.size))
                    }
                } else {
                    Text("Gambar kucingnya nggak ketemu. Coba pasang ulang NotchKu.")
                        .font(.system(size: 12)).foregroundStyle(.white.opacity(0.7))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        } else {
            PetAdoptView()
        }
    }
}

// MARK: - Adopsi

private struct PetAdoptView: View {
    @EnvironmentObject var pet: PetManager
    @State private var breed = PetBreed.tiga
    @State private var name = ""
    @State private var thumbs: [PetBreed: CGImage] = [:]
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 4) {
                ForEach(PetBreed.allCases, id: \.self) { b in
                    Button { breed = b } label: {
                        VStack(spacing: 2) {
                            Group {
                                if let t = thumbs[b] { Image(decorative: t, scale: 1).interpolation(.none).resizable() }
                                else { Color.clear }
                            }
                            .aspectRatio(1, contentMode: .fit)
                            Text(b.label).font(.system(size: 9.5, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 8).fill(.white.opacity(breed == b ? 0.2 : 0.05)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(breed == b ? .isSelected : [])
                }
            }
            HStack(spacing: 8) {
                TextField("Namanya siapa?", text: $name)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .focused($focused)
                    .onSubmit(adopt)
                    .padding(.horizontal, 10)
                    .frame(width: 180, height: 26)
                    .background(RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.1)))
                PetButton(title: "Adopsi", primary: PetManager.validName(name) != nil, action: adopt)
                    .disabled(PetManager.validName(name) == nil)
                if name.trimmingCharacters(in: .whitespacesAndNewlines).count > 12 {
                    Text("Maksimal 12 huruf").font(.system(size: 11)).foregroundStyle(.orange)
                }
            }
        }
        .onAppear { for b in PetBreed.allCases { thumbs[b] = PetSprites.thumbnail(b) } }
        .onChange(of: focused) { _, on in pet.isEditingName = on }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            pet.isEditingName = false // pindah ke app lain → notch boleh nutup
        }
        .onDisappear { pet.isEditingName = false }
    }

    private func adopt() { pet.adopt(name: name, breed: breed) }
}

// MARK: - Baris kondisi

private struct PetStatusBar: View {
    let state: PetState
    @EnvironmentObject var pet: PetManager
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        let compact = settings.notchSize.size.width < 600
        HStack(spacing: compact ? 7 : 12) {
            Text(state.name).font(.system(size: 13, weight: .bold)).lineLimit(1).fixedSize()
            bar("Kenyang", state.needs.full, bad: state.needs.full < 30)
            bar("Energi", state.needs.energy, bad: state.needs.energy < 30)
            bar("Bersih", state.needs.clean, bad: state.needs.clean < 30)
            bar("Senang", state.needs.happy, bad: state.needs.happy < 30)
            bar("Kangen", state.needs.missing, bad: state.needs.missing > 70)
            bar("Sayang", state.needs.love, bad: false)
            if state.life == .dead {
                PetButton(title: "Hidupkan lagi", primary: true) { pet.revive() }
            } else {
                if state.life == .alive {
                    PetButton(title: state.caged ? "Buka kurungan" : "Kurung",
                              icon: compact ? (state.caged ? "lock.open.fill" : "lock.fill") : nil) { pet.setCaged(!state.caged) }
                }
                PetButton(title: state.life == .frozen ? "Cairkan" : "Bekukan",
                          icon: compact ? (state.life == .frozen ? "sun.max.fill" : "snowflake") : nil) {
                    pet.setFrozen(state.life != .frozen)
                }
            }
        }
        .frame(height: 26)
    }

    private func bar(_ name: String, _ value: Double, bad: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name).font(.system(size: 10.5)).lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(bad ? Color.orange : .white.opacity(0.72))
            Capsule().fill(.white.opacity(0.15)).frame(height: 4)
                .overlay(alignment: .leading) {
                    GeometryReader { g in
                        Capsule().fill(bad ? Color.orange : .white).frame(width: g.size.width * value / 100)
                    }
                }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement()
        .accessibilityLabel(name)
        .accessibilityValue("\(Int(value)) dari 100")
    }
}

private struct PetButton: View {
    let title: String
    var icon: String?
    var primary = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if let icon { Image(systemName: icon) } else { Text(title) }
            }
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(primary ? .black : .white)
            .padding(.horizontal, icon == nil ? 10 : 7)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 8).fill(primary ? Color.white : .white.opacity(0.12)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help(title)
        .accessibilityLabel(title)
    }
}

// MARK: - Kamar

private struct PetRoom: View {
    let state: PetState
    let sprites: PetSprites
    let layout: PetRoomLayout
    @EnvironmentObject var pet: PetManager
    @StateObject private var scene: PetRoomScene

    init(state: PetState, sprites: PetSprites, layout: PetRoomLayout) {
        self.state = state
        self.sprites = sprites
        self.layout = layout
        _scene = StateObject(wrappedValue: PetRoomScene(layout: layout, state: state))
    }

    private var stuck: Bool { [.dead, .frozen, .dying].contains(state.look) }
    private var toyOut: PetToy.Kind? { pet.motion?.toy?.kind }

    var body: some View {
        let l = layout
        ZStack(alignment: .topLeading) {
            Canvas { ctx, _ in
                ctx.scaleBy(x: l.scale, y: l.scale)
                PetRoomPainter(ctx: ctx, layout: l, state: state, scene: scene, isOut: pet.isOut,
                               toyOut: toyOut, sprites: sprites).paint()
            }
            .accessibilityHidden(true)
            spot("Suruh tidur", l.bed, 46, 24) { scene.serve(l.bed, .sleep, seconds: 9, pet: pet) }
            spot("Suruh menggaruk tiang", l.post, 20, 39) {
                if !stuck { scene.serve(l.post + 17, .claw, seconds: 4.5, flip: true, pet: pet) { pet.amuse() } }
            }
            spot("Beri makan", l.bowl, 26, 24) { scene.serve(l.bowl, .eat, seconds: 4.5, pet: pet) { pet.feed() } }
            toy(.mouse, "tikusnya") { scene.serve(l.mouse + 31, .pounce, seconds: 4.5, flip: true, pet: pet) { pet.play(with: .mouse) } }
            toy(.ball, "bolanya") { scene.serve(l.ball + 24, .ball, seconds: 4.5, pet: pet) { pet.play(with: .ball) } }
            toy(.wand, "tongkatnya") { scene.serve(l.wand - 13, .claw, seconds: 4.5, pet: pet) { pet.play(with: .wand) } }
            toy(.box, "kardusnya", "Suruh masuk") { scene.climbIn(pet: pet) }
            spot("Mandikan", l.tub, 40, 26) { scene.serve(l.tub, .bath, seconds: 4.5, pet: pet) { pet.bathe() } }
            spot(state.caged ? "Lagi dikurung" : pet.isOut ? "Panggil pulang" : "Suruh keluar", l.door, 26, 52) {
                if pet.isOut { pet.callHome() }
                else if !state.caged, !stuck { scene.go(to: l.door, then: .sit, seconds: 1, leaving: true) { pet.goOut() } }
            }
            if state.life == .frozen {
                spot("Cairkan", Int(scene.x), 62, 56) { pet.setFrozen(false) }
            }
        }
        .frame(width: CGFloat(l.width) * l.scale, height: CGFloat(l.height) * l.scale)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
        .frame(maxWidth: .infinity)
        .coordinateSpace(name: "kamar")
        .onContinuousHover(coordinateSpace: .named("kamar")) { phase in
            guard case .active(let p) = phase, !pet.isOut, !pet.isDragging, state.life == .alive,
                  NSEvent.pressedMouseButtons == 0 else {
                scene.cursor = nil
                return
            }
            if scene.hover(grid(p)), !pet.petted(lying: scene.pose.isLying) { scene.turnAway(seconds: state.traits.sulk) }
            if scene.isPetted { pet.haptics.stroke(at: p) }
        }
        .simultaneousGesture(DragGesture(minimumDistance: 6, coordinateSpace: .named("kamar")).onChanged { g in
            // PetWindow yang ngikutin kursor & ngelepas; di sini cuma megangnya
            guard !pet.isDragging, NSEvent.pressedMouseButtons & 1 != 0 else { return }
            let p = grid(g.startLocation)
            if let toy = scene.toy(at: p, catHome: !pet.isOut), toy != toyOut {
                pet.grabToy(toy, at: NSEvent.mouseLocation)
            } else if !pet.isOut, scene.hits(p) {
                pet.grabCat(at: NSEvent.mouseLocation)
            }
        })
        .task {
            while !Task.isCancelled {
                if let s = pet.state, !pet.isOut { scene.step(0.1, s, boxHere: toyOut != .box) }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
        .onChange(of: layout.width) { scene.resize(layout) }
        .onChange(of: pet.isOut) { _, out in if out { scene.wentOut() } else { scene.cameIn() } }
        .onChange(of: pet.roomReaction.id) {
            switch pet.roomReaction.reaction {
            case .approach, .follow, .walkAway, .run: scene.follow(.sit)
            case let r: scene.follow(r.pose(lying: scene.pose.isLying))
            }
        }
    }

    private func toy(_ kind: PetToy.Kind, _ name: String, _ verb: String = "Main", play: @escaping () -> Void) -> some View {
        let p = layout.place(kind), out = toyOut == kind
        return spot(out ? "Ambil \(name)" : "\(verb), atau seret \(name) keluar", p.x, p.half * 2, p.height + 3) {
            if out { pet.fetchToy() } else if !stuck { play() }
        }
    }

    private func grid(_ p: CGPoint) -> CGPoint {
        CGPoint(x: p.x / layout.scale, y: p.y / layout.scale)
    }

    private func spot(_ name: String, _ x: Int, _ w: Int, _ h: Int, action: @escaping () -> Void) -> some View {
        let s = layout.scale
        // yang di kanan tulisannya melebar ke kiri, biar nggak kepotong tembok
        return PetSpot(name: name, side: x > layout.width * 3 / 4 ? .topTrailing : .top, action: action)
            .frame(width: CGFloat(w) * s, height: CGFloat(h) * s)
            .position(x: CGFloat(x) * s, y: (CGFloat(layout.height - 2) - CGFloat(h) / 2) * s)
    }
}

/// Perabot = tombol tembus pandang, namanya muncul pas disorot
private struct PetSpot: View {
    let name: String
    let side: Alignment
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            RoundedRectangle(cornerRadius: 8).fill(.white.opacity(hover ? 0.13 : 0.001))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .overlay(alignment: side) {
            if hover {
                Text(name)
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 7).padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(.black.opacity(0.8)))
                    .fixedSize()
                    .offset(y: -14)
                    .allowsHitTesting(false)
            }
        }
        .zIndex(hover ? 1 : 0)
        .accessibilityLabel(name)
    }
}

/// Disalin dari room() di 2026-12-24-pet-rumah-mockup.html
@MainActor
private struct PetRoomPainter {
    let ctx: GraphicsContext
    let layout: PetRoomLayout
    let state: PetState
    let scene: PetRoomScene
    let isOut: Bool
    /// Mainan yang lagi di layar → di kamar tempatnya kosong
    let toyOut: PetToy.Kind?
    let sprites: PetSprites

    private func r(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ rgb: Int, _ alpha: Double = 1) {
        ctx.fill(Path(CGRect(x: x, y: y, width: w, height: h)), with: .color(Color(
            .sRGB, red: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255,
            blue: Double(rgb & 255) / 255, opacity: alpha)))
    }

    func paint() {
        let hour = Calendar.current.component(.hour, from: Date())
        let dead = state.life == .dead, n = dead || hour < 6 || hour >= 18
        let W = layout.width, H = layout.height, fl = H - 19, b = layout.base
        let t = Double(scene.frame) / 10
        let pose = isOut ? nil : Optional(scene.pose)

        // dinding & lantai
        r(0, 0, W, H, n ? 0x34435a : 0x8fb0a6)
        for x in stride(from: 6, to: W, by: 14) { r(x, 0, 2, fl, n ? 0x2c394e : 0x86a79d) }
        r(0, fl - 4, W, 4, n ? 0x4b3f4a : 0xc89a6a)
        r(0, fl - 4, W, 1, n ? 0x5e505c : 0xdcb485)
        r(0, fl, W, H - fl, n ? 0x5d4742 : 0xb07c50)
        for y in stride(from: fl + 5, to: H, by: 6) { r(0, y, W, 1, n ? 0x4d3a37 : 0x96653e) }
        for i in 0...(W / 26) { r(i * 26 + (i % 2) * 9, fl + (i % 3) * 6, 1, 5, n ? 0x4d3a37 : 0x96653e) }

        window(night: n, t: t)
        shelfAndPicture()
        if n { // lampu
            for q in [40, 32, 24, 15] {
                ctx.fill(Path(ellipseIn: CGRect(x: layout.bed - q, y: fl - 4 - q, width: q * 2, height: q * 2)),
                         with: .color(Color(red: 1, green: 0.835, blue: 0.54).opacity(0.045)))
            }
        }
        do { // tiang garuk
            let x = layout.post
            r(x - 9, b - 3, 18, 3, 0x8c5a34); r(x - 3, b - 30, 6, 27, 0xd8b98a)
            for y in stride(from: b - 28, to: b - 4, by: 3) { r(x - 3, y, 6, 1, 0xb8935f) }
            r(x - 7, b - 33, 14, 3, 0xc4586a)
            if pose == .claw, scene.x == CGFloat(x + 17) { // seratnya beterbangan
                for i in 0..<4 {
                    let q = (t * 1.6 + Double(i) / 4).truncatingRemainder(dividingBy: 1)
                    r(x + 2 + i % 2 * 3 + Int(q * 3), b - 26 + i * 3 + Int(q * 20), 1, 1, i % 2 == 0 ? 0xb8935f : 0xf3dcb4)
                }
            }
        }
        do { // kasur
            let x = layout.bed
            r(x - 22, b - 7, 44, 8, 0xa94458); r(x - 24, b - 10, 5, 10, 0xc95a6e); r(x + 19, b - 10, 5, 10, 0xc95a6e)
            r(x - 18, b - 6, 36, 4, 0xf3d9c4)
            if dead {
                r(x - 1, b - 13, 1, 7, 0x5e9a58); r(x - 3, b - 16, 5, 3, 0xffd0dc)
                r(x - 2, b - 17, 3, 5, 0xffd0dc); r(x - 1, b - 15, 1, 1, 0xffe27a)
            }
        }
        if pose != .eat { // mangkuk
            let x = layout.bowl
            r(x - 9, b - 6, 18, 2, 0xa8683c); r(x - 10, b - 5, 20, 1, 0x6db3d2); r(x - 9, b - 4, 18, 4, 0x4a8fb0)
            if state.needs.full < 30 { r(x - 8, b - 6, 16, 1, 0x24465a) }
        }
        if pose != .ball, toyOut != .ball {
            let x = layout.ball
            r(x - 3, b - 7, 6, 7, 0xd9536a); r(x - 4, b - 6, 8, 5, 0xd9536a)
            r(x - 2, b - 5, 4, 1, 0xa93349); r(x - 1, b - 3, 4, 1, 0xa93349)
        }
        // yang lagi dimainin digambar di depan dia
        let bats = pose == .claw && scene.x == CGFloat(layout.wand - 13)
        if !bats { wand(base: b, sway: 0) }
        if pose != .pounce { mouse(base: b, tail: nil) }
        if pose != .bath { // bak mandi
            let x = layout.tub
            r(x - 20, b - 15, 40, 3, 0x8fcbe2); r(x - 19, b - 12, 38, 9, 0x4a8fb0); r(x - 16, b - 3, 32, 2, 0x3a7592)
            r(x - 14, b - 1, 3, 2, 0x2c5a72); r(x + 11, b - 1, 3, 2, 0x2c5a72)
            r(x + 13, b - 22, 2, 8, 0xcfd8dc); r(x + 9, b - 22, 5, 2, 0xcfd8dc)
        }
        doorway(night: n, floor: fl)

        if toyOut != .box, isOut || scene.stay == nil {
            PetToyArt.boxBack(plot, layout.box, b)
            PetToyArt.boxFront(plot, layout.box, b)
        }
        if !isOut { cat() }
        if bats { wand(base: b, sway: Int((sin(t * 9) * 4).rounded())) }
        if pose == .pounce { mouse(base: b, tail: t) }
        if state.life == .frozen {
            r(0, 0, W, H, 0x9fdcff, 0.14)
            for i in 0...(W / 11) { // salju
                let x = (Double(i * 37) + sin(t + Double(i)) * 3 + Double(W)).truncatingRemainder(dividingBy: Double(W))
                r(Int(x), (i * 17 + Int(t * 7)) % H, 1, 1, 0xffffff)
            }
        }
    }

    private var plot: PetPlot { { r($0, $1, $2, $3, $4) } }

    private func wand(base b: Int, sway: Int) {
        guard toyOut != .wand else { return }
        let x = layout.wand
        PetToyArt.wand(plot, hand: (x - 9, b - 2), tip: (x - 1, b - 37), feather: (x + 4 + sway, b - 22))
    }

    private func mouse(base b: Int, tail: Double?) {
        guard toyOut != .mouse else { return }
        PetToyArt.mouse(plot, layout.mouse + (tail.map { Int((sin($0 * 17) * 2).rounded()) } ?? 0), b + 1, flip: false, tail: tail)
    }

    private func cat() {
        // di dalam kardus → kardusnya ikut di gambarnya, alasnya baris 72
        let duck = scene.stay?.duck
        let image = duck.map { sprites.boxed(scene.pose, frame: scene.frame, flip: scene.flip, look: state.look, duck: $0) }
            ?? sprites.image(scene.pose, frame: scene.frame, flip: scene.flip, look: state.look)
        guard let image else { return }
        let feet: CGFloat = duck == nil ? 69 + scene.lift.rounded() : 72
        ctx.draw(Image(decorative: image, scale: 1).interpolation(.none),
                 in: CGRect(x: scene.x.rounded() - 40, y: CGFloat(layout.base) - feet, width: 80, height: 80))
    }

    private func window(night n: Bool, t: Double) {
        let x = layout.window
        r(x - 1, 5, 36, 27, n ? 0x6b5a58 : 0xf2e3c6)
        r(x + 1, 7, 32, 23, n ? 0x141c33 : 0xa9dcf2)
        if n {
            for (a, d) in [(4, 3), (12, 9), (9, 16), (20, 14)] { r(x + 1 + a, 7 + d, 1, 1, 0xffffff) }
            r(x + 25, 10, 5, 5, 0xffeeb0); r(x + 24, 11, 3, 3, 0x141c33)
        } else {
            var sky = ctx
            sky.clip(to: Path(CGRect(x: x + 1, y: 7, width: 32, height: 23)))
            let q = Int((t * 1.2).truncatingRemainder(dividingBy: 44)) - 12
            sky.fill(Path(CGRect(x: x + q, y: 14, width: 12, height: 4)), with: .color(.white))
            sky.fill(Path(CGRect(x: x + q + 3, y: 12, width: 6, height: 3)), with: .color(.white))
            r(x + 1, 26, 32, 4, 0x7cb56a)
        }
        r(x + 16, 7, 2, 23, n ? 0x6b5a58 : 0xf2e3c6)
        r(x - 3, 32, 40, 2, n ? 0x7d6a66 : 0xfff3dc)
    }

    private func shelfAndPicture() {
        var x = layout.shelf
        r(x, 20, 30, 2, 0x8c5a34); r(x + 4, 13, 7, 7, 0xd9765a); r(x + 3, 9, 3, 5, 0x5e9a58)
        r(x + 7, 7, 2, 7, 0x5e9a58); r(x + 9, 10, 3, 4, 0x5e9a58); r(x + 17, 12, 3, 8, 0x4a8fb0)
        r(x + 20, 10, 3, 10, 0xe8c15a); r(x + 23, 13, 3, 7, 0xc4586a)
        x = layout.picture
        r(x, 8, 20, 15, 0x8c5a34); r(x + 2, 10, 16, 11, 0xf6ecd6); r(x + 5, 14, 7, 4, 0x4a8fb0); r(x + 12, 13, 2, 6, 0x4a8fb0)
    }

    private func doorway(night n: Bool, floor fl: Int) {
        let x = layout.door, h = 36, y = fl - h + 2
        r(x - 13, y - 2, 26, h + 2, n ? 0x5a4034 : 0x8c5a34)
        if isOut || scene.leaving {
            r(x - 10, y + 1, 20, h - 1, 0x000000)
        } else {
            r(x - 10, y + 1, 20, h - 1, n ? 0x7d5a46 : 0xc58a55)
            r(x - 6, y + 17, 12, 14, n ? 0x6b4b3a : 0xa8703f)
            r(x - 6, y + 18, 12, 1, 0x5a3a24); r(x + 6, y + 12, 2, 2, 0xffe27a)
        }
        guard state.caged else { return }
        for i in stride(from: -9, through: 9, by: 4) { r(x + i, y, 2, h, 0xaab4bc) }
        r(x - 11, y + 8, 22, 2, 0xaab4bc); r(x - 11, y + 27, 22, 2, 0xaab4bc)
        r(x - 4, y + 15, 9, 8, 0xffcf4d); r(x - 2, y + 11, 1, 4, 0xffcf4d); r(x + 2, y + 11, 1, 4, 0xffcf4d)
        r(x - 2, y + 11, 5, 1, 0xffcf4d); r(x, y + 18, 1, 3, 0x6b4a10)
    }
}

// MARK: - Pengaturan

struct PetSettingsSection: View {
    @ObservedObject var pet: PetManager
    @EnvironmentObject var s: AppSettings
    @State private var name = ""

    var body: some View {
        let hasModel = PetMind.systemChooser() != nil
        Section {
            Toggle("Pet kucing", isOn: $s.showPet)
            if s.showPet, let state = pet.state {
                TextField("Nama", text: $name)
                    .onSubmit { pet.rename(name); name = pet.state?.name ?? name }
                    .onAppear { name = state.name }
                Picker("Ras", selection: Binding(get: { state.breed }, set: { pet.setBreed($0) })) {
                    ForEach(PetBreed.allCases, id: \.self) { Text($0.label).tag($0) }
                }
            }
            if s.showPet {
                Toggle("Jangan keluar sendiri", isOn: $s.petStaysHome)
                Toggle("Getaran trackpad waktu dielus dan main", isOn: $s.petHaptics)
                Toggle("Pakai model untuk emosi", isOn: $s.petUsesModel).disabled(!hasModel)
            }
        } header: {
            Text("Pet")
        } footer: {
            Text(footer(hasModel)).font(.caption).foregroundStyle(.secondary)
        }
        if s.showPet, let state = pet.state { character(state.traits, state.breed) }
    }

    // MARK: Karakter

    private func character(_ t: PetTraits, _ breed: PetBreed) -> some View {
        let chosen = PetTemplate.matching(t, breed)
        return Section {
            LabeledContent("Karakter", value: chosen?.label ?? "Atur sendiri")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(PetTemplate.allCases, id: \.self) { template($0, breed, on: $0 == chosen) }
            }
            ForEach(PetAxis.allCases, id: \.self) { a in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 10) {
                        end(a.low, on: t[a] < 0).frame(width: 82, alignment: .leading)
                        slider(a)
                        end(a.high, on: t[a] > 0).frame(width: 56, alignment: .trailing)
                    }
                    Text(t.caption(a)).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func template(_ t: PetTemplate, _ breed: PetBreed, on: Bool) -> some View {
        Button {
            pet.setTraits(t.traits(breed))
            pet.show()
        } label: {
            Text(t.label)
                .foregroundStyle(Color(nsColor: on ? .alternateSelectedControlTextColor : .labelColor))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 7).fill(on ? Color(nsColor: .selectedContentBackgroundColor) : .primary.opacity(0.08)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func end(_ name: String, on: Bool) -> some View {
        Text(name).fontWeight(on ? .semibold : .regular).foregroundStyle(on ? .primary : .secondary)
    }

    private func plainSlider(_ a: PetAxis, _ value: Binding<Double>, _ name: String) -> some View {
        Slider(value: value, in: -100...100, label: { Text(name) }, onEditingChanged: { if !$0 { pet.show(a) } })
    }

    private func slider(_ a: PetAxis) -> some View {
        let value = Binding(get: { (pet.state?.traits[a] ?? 0) * 100 }, set: { pet.setTrait(a, to: $0) })
        let name = "\(a.low) sampai \(a.high)"
        return Group {
            #if canImport(FoundationModels) // SDK macOS 26: warnanya mulai dari tengah
            if #available(macOS 26, *) {
                Slider(value: value, in: -100...100, neutralValue: 0, label: { Text(name) }, ticks: { SliderTick(0.0) },
                       onEditingChanged: { if !$0 { pet.show(a) } })
            } else { plainSlider(a, value, name) }
            #else
            plainSlider(a, value, name)
            #endif
        }
        .labelsHidden()
        .accessibilityValue(pet.state?.traits.caption(a) ?? "")
    }

    private func footer(_ hasModel: Bool) -> String {
        if !s.showPet { return "Kucing piksel yang tinggal di notch. Selama dimatikan dia dianggap beku, jadi nggak bakal kelaparan." }
        if pet.state == nil { return "Buka tab Pet di notch buat mengadopsi kucingnya." }
        return hasModel ? "Modelnya bawaan macOS dan jalan di Mac ini, tanpa internet. Nama maksimal 12 huruf, tekan Return buat menyimpan."
            : "Model butuh macOS 26 dengan Apple Intelligence nyala. Tanpa itu kucingnya tetap jalan pakai aturan biasa."
    }
}
