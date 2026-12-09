import Foundation
import Testing
@testable import Larder

/// Today's ‹ › for past days, and the Week tab's last 7 days (Tommy, 09/12).
@Suite struct PastDaysTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        return calendar
    }
    private func date(_ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    @Test func steppingBackAndCountingDays() {
        let yesterday = FoodLogDay.day(1, before: date(9), calendar: calendar)
        #expect(yesterday == calendar.startOfDay(for: date(8)))
        #expect(FoodLogDay.daysBack(from: date(2, 22), to: date(9, 1), calendar: calendar) == 7)
        #expect(FoodLogDay.daysBack(from: date(10), to: date(9), calendar: calendar) == 0)
    }

    @Test func titles() {
        #expect(FoodLogDay.title(for: date(9), today: date(9), calendar: calendar) == "Today")
        #expect(FoodLogDay.title(for: date(8), today: date(9), calendar: calendar) == "Yesterday")
        #expect(FoodLogDay.title(for: date(7), today: date(9), calendar: calendar) == "Monday")
    }

    @Test func pastDaysLogAtTheMealsUsualTime() {
        let now = date(9, 9, 30)
        #expect(FoodLogDay.logTime(on: date(9), meal: .dinner, now: now, calendar: calendar) == now)
        #expect(FoodLogDay.logTime(on: date(8), meal: .breakfast, now: now, calendar: calendar) == date(8, 8))
        #expect(FoodLogDay.logTime(on: date(8), meal: .snack, now: now, calendar: calendar) == date(8, 15))
        #expect(FoodLogDay.logTime(on: date(8), meal: .dinner, now: now, calendar: calendar) == date(8, 19))
    }

    @Test func lastSevenDaysAreWholeDaysBeforeToday() {
        let days = TargetDays.days(before: date(9, 18), calendar: calendar)
        #expect(days.count == 7)
        #expect(days.first == calendar.startOfDay(for: date(2)))
        #expect(days.last == calendar.startOfDay(for: date(8)))
    }

    @Test func withinAboveAndNotLogged() {
        let entries = [FoodLogEntry(name: "Porridge", kcal: 400, loggedAt: date(7, 8)),
                       FoodLogEntry(name: "Pie", kcal: 1_500, loggedAt: date(7, 19)),
                       FoodLogEntry(name: "Pasta", kcal: 2_100, loggedAt: date(8, 19))]
        let days = [date(6), date(7), date(8)].map(calendar.startOfDay)
        let summary = TargetDays.summary(entries: entries, days: days, target: { _ in 2_000 }, calendar: calendar)
        #expect(summary.map(\.result) == [.notLogged, .within, .above])
        #expect(summary[1].eaten == 1_900)
        #expect(TargetDays.line(summary) == "1 within target · 1 above · 1 not logged")
    }

    @Test func noTargetLeavesTheDayOut() {
        let summary = TargetDays.summary(entries: [], days: [date(8)], target: { _ in nil }, calendar: calendar)
        #expect(summary.isEmpty)
        #expect(TargetDays.line(summary) == "Nothing logged yet")
    }

    @Test func theGoalInForceThatDay() {
        let goals = [date(1), date(8, 20)]
        #expect(TargetDays.goal(on: date(5), goals: goals, createdAt: { $0 }, calendar: calendar) == date(1))
        #expect(TargetDays.goal(on: date(8), goals: goals, createdAt: { $0 }, calendar: calendar) == date(8, 20))
        // Before any goal: the oldest one.
        #expect(TargetDays.goal(on: date(1, 0), goals: [date(3)], createdAt: { $0 }, calendar: calendar) == date(3))
    }

    @Test func theWordingIsNeutral() {
        let line = "1 within target · 1 above · 1 not logged · Within target · Above · Line: target · tap a day to see it"
        #expect(GuardrailWording.avoidedWords(in: line).isEmpty)
    }
}
