import EventKit
import Foundation
import Testing
@testable import NotchKu

struct ReminderLogicTests {
    let cal = Calendar.current
    let now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 10))!

    private func day(_ offset: Int, hour: Int? = nil) -> DateComponents {
        let d = cal.date(byAdding: .day, value: offset, to: now)!
        var c = cal.dateComponents([.year, .month, .day], from: d)
        c.hour = hour
        if hour != nil { c.minute = 0 }
        return c
    }

    @Test func noDueDateIsUndated() {
        #expect(RemindersManager.section(due: nil, now: now) == .undated)
    }

    @Test func todayLateTonightAndOverdueAreToday() {
        #expect(RemindersManager.section(due: day(0), now: now) == .today)
        #expect(RemindersManager.section(due: day(0, hour: 23), now: now) == .today)
        #expect(RemindersManager.section(due: day(-1), now: now) == .today) // telat
        #expect(RemindersManager.section(due: day(-3, hour: 8), now: now) == .today)
    }

    @Test func tomorrowOnwardIsLater() {
        #expect(RemindersManager.section(due: day(1), now: now) == .later)
        #expect(RemindersManager.section(due: day(1, hour: 0), now: now) == .later)
        #expect(RemindersManager.section(due: day(30), now: now) == .later)
    }

    @Test func priorityMatchesIPhone() {
        #expect(ReminderPriority(ek: 0) == .none)
        #expect(ReminderPriority(ek: 1) == .high)
        #expect(ReminderPriority(ek: 3) == .high)
        #expect(ReminderPriority(ek: 5) == .medium)
        #expect(ReminderPriority(ek: 7) == .low)
        #expect(ReminderPriority(ek: 9) == .low)
        #expect(ReminderPriority.high.marks == "!!!")
        #expect(ReminderPriority.low.marks == "!")
        #expect(ReminderPriority.none.marks == "")
    }

    @Test func repeatRoundTrip() {
        for r in ReminderRepeat.allCases {
            #expect(ReminderRepeat(rules: r.rule.map { [$0] }) == r)
        }
        #expect(ReminderRepeat(rules: nil) == .never)
        #expect(ReminderRepeat.never.rule == nil)
    }

    @Test func dueComponentsWithAndWithoutTime() throws {
        let date = cal.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 19, minute: 30))!
        let allDay = try #require(RemindersManager.dueComponents(date: date, withTime: false))
        #expect(allDay.day == 24 && allDay.hour == nil)
        let timed = try #require(RemindersManager.dueComponents(date: date, withTime: true))
        #expect(timed.hour == 19 && timed.minute == 30)
        #expect(RemindersManager.dueComponents(date: nil, withTime: true) == nil)
    }
}
