import AppKit
import SwiftUI
import EventKit

// MARK: - Reminders (EventKit) — sinkron sama iPhone lewat iCloud

/// Prioritas kayak di iPhone. EventKit: 1–4 tinggi, 5 sedang, 6–9 rendah, 0 nggak ada.
enum ReminderPriority: Int, CaseIterable {
    case none = 0, low = 9, medium = 5, high = 1

    init(ek: Int) {
        switch ek {
        case 1...4: self = .high
        case 5: self = .medium
        case 6...9: self = .low
        default: self = .none
        }
    }

    var marks: String {
        switch self {
        case .none: return ""
        case .low: return "!"
        case .medium: return "!!"
        case .high: return "!!!"
        }
    }
}

enum ReminderRepeat: CaseIterable {
    case never, daily, weekly, monthly, yearly

    init(rules: [EKRecurrenceRule]?) {
        switch rules?.first?.frequency {
        case .daily: self = .daily
        case .weekly: self = .weekly
        case .monthly: self = .monthly
        case .yearly: self = .yearly
        default: self = .never
        }
    }

    var rule: EKRecurrenceRule? {
        let freq: EKRecurrenceFrequency
        switch self {
        case .never: return nil
        case .daily: freq = .daily
        case .weekly: freq = .weekly
        case .monthly: freq = .monthly
        case .yearly: freq = .yearly
        }
        return EKRecurrenceRule(recurrenceWith: freq, interval: 1, end: nil)
    }

    var label: String {
        switch self {
        case .never: return "Tidak"
        case .daily: return "Harian"
        case .weekly: return "Mingguan"
        case .monthly: return "Bulanan"
        case .yearly: return "Tahunan"
        }
    }
}

enum ReminderSection { case today, later, undated }

@MainActor
final class RemindersManager: ObservableObject {
    enum State { case idle, loading, denied, ready }

    @Published private(set) var state: State = .idle
    /// Reminder yang belum selesai & jatuh temponya hari ini atau udah lewat (telat), urut dari yang paling awal
    @Published private(set) var reminders: [EKReminder] = []
    /// Belum selesai, jatuh tempo besok ke atas
    @Published private(set) var upcoming: [EKReminder] = []
    /// Belum selesai, tanpa batas waktu
    @Published private(set) var undated: [EKReminder] = []
    /// Reminder yang barusan dicentang (lagi animasi sebelum hilang)
    @Published private(set) var completing: Set<String> = []

    private let store = EKEventStore()
    private var activated = false
    private var timer: Timer?

    init() {
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    /// Minta izin cuma kalau fiturnya dinyalain
    func activate() {
        guard !activated else { return }
        activated = true
        state = .loading
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess:
            state = .ready
            refresh()
        case .notDetermined:
            store.requestFullAccessToReminders { [weak self] granted, _ in
                Task { @MainActor in
                    self?.state = granted ? .ready : .denied
                    self?.refresh()
                }
            }
        default:
            state = .denied
        }
        // refresh berkala (ganti hari, reminder jadi telat, dll.)
        timer = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func refresh() {
        guard state == .ready else { return }
        // semua yang belum selesai (termasuk tanpa tanggal), lalu dibagi per bagian
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        store.fetchReminders(matching: predicate) { [weak self] result in
            let now = Date()
            let all = (result ?? []).sorted {
                (RemindersManager.dueDate($0) ?? .distantPast) < (RemindersManager.dueDate($1) ?? .distantPast)
            }
            let today = all.filter { RemindersManager.section(due: $0.dueDateComponents, now: now) == .today }
            let later = all.filter { RemindersManager.section(due: $0.dueDateComponents, now: now) == .later }
            let undated = all.filter { $0.dueDateComponents == nil }
                .sorted { ($0.creationDate ?? .distantPast) < ($1.creationDate ?? .distantPast) }
            Task { @MainActor in
                self?.reminders = today
                self?.upcoming = later
                self?.undated = undated
            }
        }
    }

    /// Centang → animasi sebentar → disimpen (langsung sinkron ke iPhone)
    func complete(_ reminder: EKReminder) {
        let id = reminder.calendarItemIdentifier
        guard !completing.contains(id) else { return }
        completing.insert(id)
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 650_000_000)
            guard let self else { return }
            reminder.isCompleted = true
            do {
                try self.store.save(reminder, commit: true)
            } catch {
                NSLog("NotchKu: gagal nyimpen reminder: \(error)")
            }
            self.completing.remove(id)
            self.refresh()
        }
    }

    /// Tambah reminder baru (jatuh tempo hari ini). false = gagal kesimpen.
    func add(_ title: String) -> Bool {
        save(nil, title: title, date: Date(), withTime: false, priority: .none, repeat: nil)
    }

    /// Bikin baru (existing nil) atau ubah reminder. date nil = tanpa batas.
    /// repeat nil = pengulangan nggak diutak-atik (biar aturan dari iPhone kayak "tiap 2 minggu" nggak ketimpa).
    func save(_ existing: EKReminder?, title: String, date: Date?, withTime: Bool,
              priority: ReminderPriority, repeat rep: ReminderRepeat?) -> Bool {
        let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, state == .ready else { return false }
        let reminder: EKReminder
        if let existing {
            reminder = existing
        } else {
            guard let list = listForNewReminders() else { return false }
            reminder = EKReminder(eventStore: store)
            reminder.calendar = list
        }
        reminder.title = text
        reminder.dueDateComponents = Self.dueComponents(date: date, withTime: withTime)
        reminder.priority = priority.rawValue
        // alarm jam lama dibuang; kalau ada jam, iPhone ngingetin di jam itu (kayak app Reminders)
        for alarm in reminder.alarms ?? [] where alarm.absoluteDate != nil { reminder.removeAlarm(alarm) }
        if withTime, let date { reminder.addAlarm(EKAlarm(absoluteDate: date)) }
        // pengulangan butuh tanggal
        if date == nil || rep != nil {
            for rule in reminder.recurrenceRules ?? [] { reminder.removeRecurrenceRule(rule) }
            if date != nil, let rule = rep?.rule { reminder.addRecurrenceRule(rule) }
        }
        do {
            try store.save(reminder, commit: true)
        } catch {
            NSLog("NotchKu: gagal nyimpen reminder: \(error)")
            return false
        }
        refresh()
        return true
    }

    func remove(_ reminder: EKReminder) {
        do {
            try store.remove(reminder, commit: true)
        } catch {
            NSLog("NotchKu: gagal hapus reminder: \(error)")
        }
        refresh()
    }

    /// List default; kalau macOS nggak ngasih (bisa nil walau ada list), list "NotchKu" —
    /// bukan list pertama yang ketemu, biar nggak nyasar ke list yang dishare ke orang lain
    private func listForNewReminders() -> EKCalendar? {
        if let list = store.defaultCalendarForNewReminders() { return list }
        let lists = store.calendars(for: .reminder).filter(\.allowsContentModifications)
        if let own = lists.first(where: { $0.title == "NotchKu" }) { return own }
        // bikin di akun yang sama kayak list lain (biasanya iCloud), kalau nggak ada ya lokal
        guard let source = lists.first?.source ?? store.sources.first(where: { $0.sourceType == .local }) else {
            NSLog("NotchKu: nggak ada akun Reminder buat bikin list")
            return nil
        }
        let list = EKCalendar(for: .reminder, eventStore: store)
        list.title = "NotchKu"
        list.source = source
        do {
            try store.saveCalendar(list, commit: true)
            return list
        } catch {
            NSLog("NotchKu: gagal bikin list Reminder: \(error)")
            return nil
        }
    }

    /// Hari ini = jatuh tempo sebelum besok (termasuk yang telat)
    nonisolated static func section(due: DateComponents?, now: Date) -> ReminderSection {
        let cal = Calendar.current
        guard let due, let date = cal.date(from: due) else { return .undated }
        guard let tomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)) else { return .today }
        return date < tomorrow ? .today : .later
    }

    nonisolated static func dueComponents(date: Date?, withTime: Bool) -> DateComponents? {
        guard let date else { return nil }
        return Calendar.current.dateComponents(withTime ? [.year, .month, .day, .hour, .minute] : [.year, .month, .day], from: date)
    }

    nonisolated static func dueDate(_ r: EKReminder) -> Date? {
        guard let comps = r.dueDateComponents else { return nil }
        return Calendar.current.date(from: comps)
    }

    nonisolated static func hasTime(_ r: EKReminder) -> Bool {
        r.dueDateComponents?.hour != nil
    }

    nonisolated static func isOverdue(_ r: EKReminder) -> Bool {
        guard let due = dueDate(r) else { return false }
        if hasTime(r) { return due < Date() }
        return due < Calendar.current.startOfDay(for: Date())
    }
}

// MARK: - Baris reminder (bulatan bisa diklik buat centang)

struct ReminderRow: View {
    let reminder: EKReminder
    /// Diisi di tab Reminder: klik judul → buka detail
    var onOpen: (() -> Void)? = nil
    @EnvironmentObject var rem: RemindersManager

    var body: some View {
        let done = rem.completing.contains(reminder.calendarItemIdentifier)
        let overdue = RemindersManager.isOverdue(reminder)

        HStack(spacing: 7) {
            Button { rem.complete(reminder) } label: {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(done ? Color.green : Color(nsColor: reminder.calendar?.color ?? .systemOrange))
                    .frame(width: 16, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Tandai selesai")

            VStack(alignment: .leading, spacing: 1) {
                let marks = ReminderPriority(ek: reminder.priority).marks
                (Text(marks.isEmpty ? "" : marks + " ").foregroundColor(.orange) + Text(reminder.title ?? "Tanpa judul"))
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                    .strikethrough(done)
                    .opacity(done ? 0.5 : 1)
                HStack(spacing: 3) {
                    if reminder.hasRecurrenceRules {
                        Image(systemName: "repeat").font(.system(size: 8, weight: .bold))
                    }
                    Text(dueText(overdue: overdue)).lineLimit(1)
                }
                .font(.system(size: 10))
                .foregroundStyle(overdue ? Color(red: 1, green: 0.4, blue: 0.4) : Color.white.opacity(0.55))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { onOpen?() }
        }
        .animation(.easeOut(duration: 0.2), value: done)
    }

    private func dueText(overdue: Bool) -> String {
        guard let due = RemindersManager.dueDate(reminder) else { return "Tanpa batas" }
        let timed = RemindersManager.hasTime(reminder)
        if overdue {
            let when = Calendar.current.isDateInToday(due)
                ? due.formatted(date: .omitted, time: .shortened)
                : due.formatted(.dateTime.day().month(.abbreviated))
            return "Telat · \(when)"
        }
        let time = due.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(due) { return timed ? time : "Hari ini" }
        let day = Calendar.current.isDateInTomorrow(due) ? "Besok" : due.formatted(.dateTime.day().month(.abbreviated))
        return timed ? "\(day) · \(time)" : day
    }
}

// MARK: - Agenda di Home (acara kalender + reminder digabung, urut waktu)

enum AgendaItem: Identifiable {
    case event(EKEvent)
    case reminder(EKReminder)

    var id: String {
        switch self {
        case .event(let e): return "e-\(e.eventIdentifier ?? "")-\(e.startDate.timeIntervalSince1970)"
        case .reminder(let r): return "r-\(r.calendarItemIdentifier)"
        }
    }

    var sortDate: Date {
        switch self {
        case .event(let e): return e.startDate
        case .reminder(let r): return RemindersManager.dueDate(r) ?? .distantPast
        }
    }
}

struct AgendaList: View {
    @EnvironmentObject var cal: CalendarManager
    @EnvironmentObject var rem: RemindersManager
    @EnvironmentObject var settings: AppSettings
    let maxItems: Int
    let showMoreLabel: Bool

    private var items: [AgendaItem] {
        var all: [AgendaItem] = []
        if settings.showCalendar && cal.state == .ready { all += cal.events.map { .event($0) } }
        if settings.showReminders && rem.state == .ready { all += rem.reminders.map { .reminder($0) } }
        return all.sorted { $0.sortDate < $1.sortDate }
    }

    var body: some View {
        let list = items
        VStack(alignment: .leading, spacing: 5) {
            if settings.showCalendar && cal.state == .denied {
                permissionNote("Akses Kalender belum diizinin", pane: "Privacy_Calendars")
            }
            if settings.showReminders && rem.state == .denied {
                permissionNote("Akses Reminder belum diizinin", pane: "Privacy_Reminders")
            }

            if list.isEmpty {
                if cal.state != .denied || rem.state != .denied {
                    Text("Nggak ada agenda lagi hari ini ✨")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.5))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                ForEach(list.prefix(maxItems)) { item in
                    switch item {
                    case .event(let e): EventRow(event: e)
                    case .reminder(let r): ReminderRow(reminder: r)
                    }
                }
                if showMoreLabel && list.count > maxItems {
                    Text("+\(list.count - maxItems) lagi")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.4))
                }
            }
        }
    }

    private func permissionNote(_ text: String, pane: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(text)
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.5))
            Button("Buka Pengaturan") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
                    NSWorkspace.shared.open(url)
                }
            }
            .buttonStyle(.plain)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.blue)
        }
    }
}

// MARK: - Tab Reminder

struct RemindersView: View {
    @EnvironmentObject var rem: RemindersManager
    @EnvironmentObject var vm: NotchViewModel
    @State private var newTitle = ""
    @State private var addFailed = false
    @FocusState private var addFocused: Bool
    /// Lagi buka detail: reminder yang ada, atau baru (nil) dengan judul awal
    @State private var detail: (reminder: EKReminder?, title: String)?

    var body: some View {
        if let detail {
            ReminderDetailView(reminder: detail.reminder, initialTitle: detail.title) {
                self.detail = nil
                newTitle = ""
            }
        } else {
            list
        }
    }

    private var list: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.5))
                TextField("Tambah reminder buat hari ini…", text: $newTitle)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .focused($addFocused)
                    .onSubmit {
                        guard !newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                        addFailed = !rem.add(newTitle)
                        if !addFailed { newTitle = "" }
                        addFocused = true
                    }
                    .onChange(of: newTitle) { addFailed = false }
                    .onKeyPress(.escape) {
                        if newTitle.isEmpty { vm.setExpanded(false) } else { newTitle = "" }
                        return .handled
                    }
                if addFailed {
                    Text("Gagal nyimpen")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Color(red: 1, green: 0.4, blue: 0.4))
                }
                Button { detail = (nil, newTitle) } label: {
                    Image(systemName: "info.circle")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.6))
                }
                .buttonStyle(.plain)
                .help("Tambah dengan detail")
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(Capsule().fill(Color.white.opacity(addFocused ? 0.14 : 0.08)))
            .disabled(rem.state != .ready)

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch rem.state {
        case .idle, .loading:
            ProgressView().controlSize(.small)
        case .denied:
            VStack(spacing: 4) {
                Text("Akses Reminder belum diizinin")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                Button("Buka Pengaturan") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.blue)
            }
        case .ready:
            if rem.reminders.isEmpty && rem.upcoming.isEmpty && rem.undated.isEmpty {
                VStack(spacing: 4) {
                    Text("Semua beres 🎉")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Nggak ada reminder")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.5))
                }
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 6) {
                        section("Hari ini", rem.reminders)
                        section("Nanti", rem.upcoming)
                        section("Tanpa batas", rem.undated)
                    }
                    .padding(.horizontal, 4)
                }
            }
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ items: [EKReminder]) -> some View {
        if !items.isEmpty {
            Text(title.uppercased())
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white.opacity(0.4))
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 14, alignment: .leading),
                                GridItem(.flexible(), alignment: .leading)],
                      alignment: .leading, spacing: 4) {
                ForEach(items, id: \.calendarItemIdentifier) { r in
                    ReminderRow(reminder: r) { detail = (r, r.title ?? "") }
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

// MARK: - Detail reminder (waktu, prioritas, ulangi)

struct ReminderDetailView: View {
    let reminder: EKReminder?
    let close: () -> Void
    @EnvironmentObject var rem: RemindersManager
    @State private var title: String
    @State private var noLimit: Bool
    @State private var date: Date
    @State private var withTime: Bool
    @State private var priority: ReminderPriority
    @State private var repeatChoice: ReminderRepeat
    @State private var failed = false
    private let initialRepeat: ReminderRepeat

    init(reminder: EKReminder?, initialTitle: String, close: @escaping () -> Void) {
        self.reminder = reminder
        self.close = close
        _title = State(initialValue: initialTitle)
        let due = reminder.flatMap(RemindersManager.dueDate)
        _noLimit = State(initialValue: reminder != nil && due == nil)
        _date = State(initialValue: due ?? Date())
        _withTime = State(initialValue: reminder.map(RemindersManager.hasTime) ?? false)
        _priority = State(initialValue: ReminderPriority(ek: reminder?.priority ?? 0))
        let rep = ReminderRepeat(rules: reminder?.recurrenceRules)
        _repeatChoice = State(initialValue: rep)
        initialRepeat = rep
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Button(action: close) {
                    Image(systemName: "chevron.left").font(.system(size: 12, weight: .bold))
                }
                .buttonStyle(.plain)
                TextField("Judul", text: $title)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .semibold))
                    .onSubmit(save)
                if failed {
                    Text("Gagal nyimpen")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Color(red: 1, green: 0.4, blue: 0.4))
                }
                if let reminder {
                    Button("Hapus") { rem.remove(reminder); close() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color(red: 1, green: 0.4, blue: 0.4))
                }
                Button("Simpan", action: save)
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .bold))
                    .padding(.horizontal, 10)
                    .frame(height: 22)
                    .background(Capsule().fill(Color.blue))
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            row("Waktu") {
                Toggle("Tanpa batas", isOn: $noLimit).toggleStyle(.checkbox)
                if !noLimit {
                    // .field: tanpa popover kalender, biar notch nggak ketutup gara-gara kursor keluar
                    DatePicker("", selection: $date, displayedComponents: .date)
                        .datePickerStyle(.field).labelsHidden().fixedSize()
                    Toggle("Jam", isOn: $withTime).toggleStyle(.checkbox)
                    if withTime {
                        DatePicker("", selection: $date, displayedComponents: .hourAndMinute)
                            .datePickerStyle(.field).labelsHidden().fixedSize()
                    }
                }
            }
            row("Prioritas") {
                Picker("", selection: $priority) {
                    Text("–").tag(ReminderPriority.none)
                    Text("!").tag(ReminderPriority.low)
                    Text("!!").tag(ReminderPriority.medium)
                    Text("!!!").tag(ReminderPriority.high)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            row("Ulangi") {
                Picker("", selection: $repeatChoice) {
                    ForEach(ReminderRepeat.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .disabled(noLimit) // pengulangan butuh tanggal
            }
        }
        .font(.system(size: 11))
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onKeyPress(.escape) { close(); return .handled }
    }

    private func row<Content: View>(_ label: String, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .foregroundStyle(.white.opacity(0.5))
                .frame(width: 58, alignment: .leading)
            content()
        }
    }

    private func save() {
        failed = !rem.save(reminder, title: title, date: noLimit ? nil : date, withTime: withTime,
                           priority: priority, repeat: repeatChoice == initialRepeat ? nil : repeatChoice)
        if !failed { close() }
    }
}
