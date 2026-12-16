import Foundation
import Testing
@testable import Larder

/// The iPhone widgets (Tommy, 10/12): today's snapshot, the next meal, calories left and the links.
@MainActor
struct TodayWidgetTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        return calendar
    }()

    /// Tuesday 8 December 2026 at the given time, London.
    private func tuesday(_ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: hour, minute: minute))!
    }

    private var day: Date { calendar.startOfDay(for: tuesday(9)) }

    private func snapshot(now: Date, logged: [String] = [], eaten: Int = 0, target: Int? = 2000,
                          foods: [TodayWidgetFeed.LoggedFood]? = nil) -> TodaySnapshot {
        let plan = [PlanEntry(day: day, slot: .lunch, recipe: Recipe.samples[1]),
                    PlanEntry(day: day, slot: .dinner, recipe: Recipe.samples[0])]
        // By default each logged meal is one food, and `eaten` goes on a snack.
        let foods = foods ?? logged.map { TodayWidgetFeed.LoggedFood(meal: $0, name: "Something", kcal: 0) }
            + (eaten > 0 ? [TodayWidgetFeed.LoggedFood(meal: "snack", name: "Snack", kcal: eaten)] : [])
        return TodayWidgetFeed.make(plan: plan, logged: foods, targetKcal: target,
                                    times: DayTimes(), now: now, calendar: calendar)
    }

    /// Once a meal's logged the widget shows what was eaten, and snacks show too (Tommy, 16/12).
    @Test func loggedMealsShowWhatWasEaten() {
        let foods: [TodayWidgetFeed.LoggedFood] = [
            .init(meal: "breakfast", name: "Toast", kcal: 250), .init(meal: "breakfast", name: "Flat white", kcal: 110),
            .init(meal: "lunch", name: "Soup", kcal: 300), .init(meal: "snack", name: "Apple", kcal: 80),
            .init(meal: "snack", name: "Crisps", kcal: 130), .init(meal: "snack", name: "Biscuit", kcal: 90)]
        let today = snapshot(now: tuesday(15), foods: foods)
        #expect(today.meals[0].logged)
        #expect(today.meals[0].shownTitle == "Toast, Flat white")
        #expect(today.meals[0].shownKcal == 360)
        // Lunch was planned but something else was eaten.
        #expect(today.meals[1].title == Recipe.samples[1].title)
        #expect(today.meals[1].shownTitle == "Soup")
        #expect(today.meals[1].shownKcal == 300)
        // Dinner isn't logged yet: the plan.
        #expect(!today.meals[2].logged)
        #expect(today.meals[2].shownTitle == Recipe.samples[0].title)
        #expect(today.meals[2].shownKcal == 650)
        #expect(today.snacks == "Apple + 2 more")
        #expect(today.snackKcal == 300)
        #expect(today.eatenKcal == 960)
    }

    @Test func oldSnapshotsStillLoad() throws {
        let json = #"{"day":0,"meals":[{"slot":"lunch","logged":false}],"eatenKcal":0}"#
        let old = try JSONDecoder().decode(TodaySnapshot.self, from: Data(json.utf8))
        #expect(old.snacks == nil)
        #expect(old.meals[0].ate == nil)
    }

    @Test func todaysMealsInOrderWithWhatsPlanned() {
        let today = snapshot(now: tuesday(9))
        #expect(today.meals.map(\.slot) == ["breakfast", "lunch", "dinner"])
        #expect(today.meals[0].title == nil)
        #expect(today.meals[0].entryID == nil)
        #expect(today.meals[2].title == Recipe.samples[0].title)
        #expect(today.meals[2].kcal == 650)
        #expect(today.meals[2].entryID != nil)
    }

    @Test func nextIsTheFirstPlannedMealNotLoggedUntilAnHourAfter() {
        let morning = snapshot(now: tuesday(9))
        #expect(morning.next(at: tuesday(9))?.slot == "lunch")
        let lunchLogged = snapshot(now: tuesday(12), logged: ["lunch"])
        #expect(lunchLogged.next(at: tuesday(12))?.slot == "dinner")
        // Lunch not logged, but long past its time: dinner is next.
        let lunchTime = morning.meals[1].time!
        #expect(morning.next(at: lunchTime.addingTimeInterval(3 * 3600))?.slot == "dinner")
        let allLogged = snapshot(now: tuesday(21), logged: ["lunch", "dinner"])
        #expect(allLogged.next(at: tuesday(21)) == nil)
    }

    @Test func caloriesLeftInNeutralWords() {
        #expect(snapshot(now: tuesday(9), eaten: 600).calorieText == "1,400 kcal left")
        #expect(snapshot(now: tuesday(9), eaten: 2120).calorieText == "120 above target")
        #expect(snapshot(now: tuesday(9), target: nil).calorieText == nil)
    }

    @Test func refreshesAfterEachMealAndAtMidnight() {
        // At 09:30 breakfast (08:00) has passed: an hour after lunch, after dinner, then midnight.
        let dates = snapshot(now: tuesday(9, 30)).refreshDates(after: tuesday(9, 30), calendar: calendar)
        #expect(dates == [tuesday(14, 0).addingTimeInterval(1), tuesday(20, 0).addingTimeInterval(1),
                          calendar.date(byAdding: .day, value: 1, to: day)!])
    }

    @Test func savesOnlyWhenChangedAndLoadsBack() throws {
        let defaults = try #require(UserDefaults(suiteName: "TodayWidgetTests"))
        defaults.removePersistentDomain(forName: "TodayWidgetTests")
        let today = snapshot(now: tuesday(9))
        #expect(today.save(to: defaults))
        #expect(!today.save(to: defaults))
        #expect(TodaySnapshot.load(from: defaults) == today)
        #expect(today.isFor(tuesday(23), calendar: calendar))
        #expect(!today.isFor(tuesday(23).addingTimeInterval(3600 * 2), calendar: calendar))
    }

    @Test func widgetLinksOpenLogFoodForTheirMeal() {
        let notifications = LarderNotifications.shared
        notifications.open(StockfitLink.log("snack"))
        #expect(notifications.takeLogMeal() == .snack)
        #expect(notifications.takeDestination()?.action == .logFood)
        notifications.open(StockfitLink.logFood)
        #expect(notifications.takeLogMeal() == nil)
        #expect(notifications.takeDestination()?.tab == "today")
    }
}
