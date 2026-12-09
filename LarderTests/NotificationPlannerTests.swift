import Foundation
import Testing
import UserNotifications
@testable import Larder

/// Notifications (LARD-139): what's planned, quiet hours, the daily limit and each switch.
@Suite struct NotificationPlannerTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        return calendar
    }()

    /// Tuesday 8 December 2026 at the given time, London.
    private func tuesday(_ hour: Int, _ minute: Int = 0, plusDays: Int = 0) -> Date {
        let base = calendar.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: hour, minute: minute))!
        return calendar.date(byAdding: .day, value: plusDays, to: base)!
    }

    private var day: Date { calendar.startOfDay(for: tuesday(9)) }
    private var pie: Recipe { Recipe.samples[0] }

    private func inputs(_ now: Date, _ change: (inout NotificationInputs) -> Void = { _ in }) -> NotificationInputs {
        var inputs = NotificationInputs(now: now, enabled: Set(NotificationKind.allCases))
        change(&inputs)
        return inputs
    }

    @Test func aPlannedMealNotLoggedGetsLogItThatOpensTheSheet() {
        let entry = PlanEntry(day: day, slot: .dinner, recipe: pie)
        let notes = NotificationPlanner.plan(inputs(tuesday(9)) { $0.plan = [entry] }, calendar: calendar)
        let dinner = notes.first { $0.kind == .meal }
        #expect(dinner?.category == .dinner)
        #expect(dinner?.date == tuesday(20))
        #expect(dinner?.info["entry"] == entry.id.uuidString)
        // Lunch with a recipe goes through the sheet too, so the larder is updated.
        let lunch = PlanEntry(day: day, slot: .lunch, recipe: pie)
        let lunchNotes = NotificationPlanner.plan(inputs(tuesday(9)) { $0.plan = [lunch] }, calendar: calendar)
        let lunchCategory = lunchNotes.first { $0.kind == .meal }?.category
        #expect(lunchCategory == .dinner)
    }

    @Test func loggedOrCookedMealsAreNotMentioned() {
        let lunch = PlanEntry(day: day, slot: .lunch, recipe: pie)
        var dinner = PlanEntry(day: day, slot: .dinner, recipe: pie)
        dinner.cookedAt = tuesday(19)
        let notes = NotificationPlanner.plan(inputs(tuesday(9)) {
            $0.plan = [lunch, dinner]
            $0.loggedToday = [.lunch]
        }, calendar: calendar)
        #expect(notes.filter { $0.kind == .meal && calendar.isDate($0.date, inSameDayAs: day) }.isEmpty)
    }

    @Test func useByIsTheMorningBeforeAndLeavesStaplesOut() {
        let pantry = [PantryItem(name: "Chicken thighs", location: .fridge, useBy: tuesday(12, plusDays: 1)),
                      PantryItem(name: "Leeks", location: .fridge, useBy: tuesday(18, plusDays: 1)),
                      PantryItem(name: "Salt", location: .cupboard, useBy: tuesday(12, plusDays: 1), staple: .have)]
        let notes = NotificationPlanner.plan(inputs(tuesday(7, 30)) { $0.pantry = pantry }, calendar: calendar)
        let useBy = notes.filter { $0.kind == .useBy }
        #expect(useBy.count == 1)
        #expect(useBy.first?.date == tuesday(8))
        #expect(useBy.first?.body == "Chicken thighs and leeks. Plan them into a meal?")
    }

    @Test func planNextWeekIsSundayAtFive() {
        let notes = NotificationPlanner.plan(inputs(tuesday(9)), calendar: calendar)
        #expect(notes.first { $0.kind == .planWeek }?.date == tuesday(17, plusDays: 5))
    }

    @Test func trainingSkipsRestDays() {
        let sessions = [PlannedDay(date: day, kind: .walk), PlannedDay(date: tuesday(0, plusDays: 1), kind: .rest)]
        let notes = NotificationPlanner.plan(inputs(tuesday(7)) { $0.sessions = sessions }, calendar: calendar)
        // An hour before the default training time, 18:00 (Tommy, 09/12).
        #expect(notes.filter { $0.kind == .training }.map(\.date) == [tuesday(17)])
    }

    @Test func remindersFollowTheTimesSet() {
        var times = DayTimes()
        times.dinner = 18 * 60 + 30
        times.training = 7 * 60 + 30
        let dinner = PlanEntry(day: day, slot: .dinner, recipe: pie)
        let notes = NotificationPlanner.plan(inputs(tuesday(6)) {
            $0.plan = [dinner]
            $0.sessions = [PlannedDay(date: day, kind: .walk)]
            $0.times = times
        }, calendar: calendar)
        // Dinner's reminder an hour after 18:30; training's an hour before 07:30, but not before 07:00.
        #expect(notes.first { $0.kind == .meal }?.date == tuesday(19, 30))
        #expect(notes.first { $0.kind == .training }?.date == tuesday(7))
    }

    @Test @MainActor func waterActivityGoesAtTheTarget() {
        #expect(!LiveActivityCenter.waterDone(total: 1_750, target: 2_000))
        #expect(LiveActivityCenter.waterDone(total: 2_000, target: 2_000))
        #expect(LiveActivityCenter.waterDone(total: 2_250, target: 2_000))
        #expect(!LiveActivityCenter.waterDone(total: 0, target: 0))
    }

    @Test func dayTimesSaveAndLoad() {
        let defaults = UserDefaults(suiteName: "DayTimesTests")!
        defaults.removePersistentDomain(forName: "DayTimesTests")
        #expect(DayTimes.load(defaults) == DayTimes())
        var times = DayTimes()
        times.set(12 * 60 + 15, for: .lunch)
        times.save(defaults)
        #expect(DayTimes.load(defaults).lunch == 12 * 60 + 15)
    }

    @Test func nothingInQuietHours() {
        #expect(NotificationPlanner.isQuiet(tuesday(21), calendar: calendar))
        #expect(NotificationPlanner.isQuiet(tuesday(6, 59), calendar: calendar))
        #expect(!NotificationPlanner.isQuiet(tuesday(7), calendar: calendar))
        // Water two hours after 19:30 would land at 21:30, so it isn't planned.
        let notes = NotificationPlanner.plan(inputs(tuesday(19, 30)) { $0.water = (0, 2_000, NudgeLog()) }, calendar: calendar)
        #expect(notes.allSatisfy { !NotificationPlanner.isQuiet($0.date, calendar: calendar) })
        #expect(!notes.contains { $0.kind == .water })
    }

    @Test func noMoreThanFiveADayAndMealsWin() {
        let today = (0..<7).map { index in
            PlannedNotification(id: "w\(index)", kind: .water, category: .water,
                                date: tuesday(9 + index), title: "", body: "")
        } + [PlannedNotification(id: "m", kind: .meal, category: .meal, date: tuesday(18), title: "", body: "")]
        let kept = NotificationPlanner.limit(today, calendar: calendar)
        #expect(kept.count == NotificationPlanner.dailyLimit)
        #expect(kept.contains { $0.id == "m" })
        #expect(kept.map(\.date) == kept.map(\.date).sorted())
    }

    @Test func aKindSwitchedOffIsNotPlanned() {
        let entry = PlanEntry(day: day, slot: .dinner, recipe: pie)
        let notes = NotificationPlanner.plan(inputs(tuesday(9)) {
            $0.plan = [entry]
            $0.enabled = [.useBy]
        }, calendar: calendar)
        #expect(notes.isEmpty)
    }

    @Test func waterIsOffUntilTurnedOn() {
        let defaults = UserDefaults(suiteName: "notify-\(UUID().uuidString)")!
        #expect(NotificationKind.enabled(in: defaults) == [.meal, .useBy, .planWeek, .training, .shopping])
        defaults.set(true, forKey: NotificationKind.water.defaultsKey)
        defaults.set(false, forKey: NotificationKind.meal.defaultsKey)
        #expect(NotificationKind.enabled(in: defaults) == [.water, .useBy, .planWeek, .training, .shopping])
    }
}

/// Every notification button but "Not today" opens the app (Tommy, 09/12).
@Suite struct NotificationButtonTests {
    @Test @MainActor func buttonsOpenTheAppExceptNotToday() {
        let actions = LarderNotifications.categories.flatMap(\.actions)
        #expect(!actions.isEmpty)
        for action in actions {
            let opens = action.options.contains(.foreground)
            #expect(opens == (action.identifier != NotificationAction.notToday.rawValue), "\(action.identifier)")
        }
    }
}

/// The weekly shopping list reminder (LARD-151).
@Suite struct ShoppingReminderTests {
    private let calendar = Calendar(identifier: .gregorian)

    @Test func saturdayMorningWithACount() throws {
        // Wednesday 9 December 2026, 12:00.
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 12)))
        var inputs = NotificationInputs(now: now, enabled: [.shopping])
        inputs.shoppingCount = 6
        let notes = NotificationPlanner.plan(inputs, calendar: calendar)
        let note = try #require(notes.first { $0.kind == .shopping })
        #expect(note.title == "6 things on your shopping list")
        #expect(calendar.component(.weekday, from: note.date) == 7)
        #expect(calendar.component(.hour, from: note.date) == 9)
    }

    @Test func nothingWhenTheListIsEmpty() throws {
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 12)))
        let notes = NotificationPlanner.plan(NotificationInputs(now: now, enabled: [.shopping]), calendar: calendar)
        #expect(!notes.contains { $0.kind == .shopping })
    }
}
