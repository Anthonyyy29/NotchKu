import AppKit
import SwiftUI
import EventKit

// MARK: - Reminders (EventKit) — sinkron sama iPhone lewat iCloud

@MainActor
final class RemindersManager: ObservableObject {
    enum State { case idle, loading, denied, ready }

    @Published private(set) var state: State = .idle
    /// Reminder yang belum selesai & jatuh temponya hari ini atau udah lewat (telat), urut dari yang paling awal
    @Published private(set) var reminders: [EKReminder] = []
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
        let cal = Calendar.current
        guard let endOfToday = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: Date())) else { return }
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: endOfToday, calendars: nil)
        store.fetchReminders(matching: predicate) { [weak self] result in
            let list = (result ?? []).sorted {
                (RemindersManager.dueDate($0) ?? .distantPast) < (RemindersManager.dueDate($1) ?? .distantPast)
            }
            Task { @MainActor in self?.reminders = list }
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
        let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, state == .ready, let list = listForNewReminders() else { return false }
        let reminder = EKReminder(eventStore: store)
        reminder.title = text
        reminder.calendar = list
        reminder.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        do {
            try store.save(reminder, commit: true)
        } catch {
            NSLog("NotchKu: gagal nambah reminder: \(error)")
            return false
        }
        refresh()
        return true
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
                Text(reminder.title ?? "Tanpa judul")
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                    .strikethrough(done)
                    .opacity(done ? 0.5 : 1)
                Text(dueText(overdue: overdue))
                    .font(.system(size: 10))
                    .foregroundStyle(overdue ? Color(red: 1, green: 0.4, blue: 0.4) : Color.white.opacity(0.55))
                    .lineLimit(1)
            }
        }
        .animation(.easeOut(duration: 0.2), value: done)
    }

    private func dueText(overdue: Bool) -> String {
        guard let due = RemindersManager.dueDate(reminder) else { return "Tanpa tanggal" }
        let timed = RemindersManager.hasTime(reminder)
        if overdue {
            let when = Calendar.current.isDateInToday(due)
                ? due.formatted(date: .omitted, time: .shortened)
                : due.formatted(.dateTime.day().month(.abbreviated))
            return "Telat · \(when)"
        }
        return timed ? due.formatted(date: .omitted, time: .shortened) : "Hari ini"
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

    var body: some View {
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
                Text(addFailed ? "Gagal nyimpen" : rem.reminders.isEmpty ? "" : "\(rem.reminders.count) belum selesai")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(addFailed ? Color(red: 1, green: 0.4, blue: 0.4) : .white.opacity(0.35))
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
            if rem.reminders.isEmpty {
                VStack(spacing: 4) {
                    Text("Semua beres 🎉")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Nggak ada reminder buat hari ini")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.5))
                }
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 14, alignment: .leading),
                                        GridItem(.flexible(), alignment: .leading)],
                              alignment: .leading, spacing: 4) {
                        ForEach(rem.reminders, id: \.calendarItemIdentifier) { r in
                            ReminderRow(reminder: r)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(.horizontal, 4)
                }
            }
        }
    }
}
