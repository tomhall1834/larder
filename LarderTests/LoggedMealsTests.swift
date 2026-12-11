import Foundation
import Testing
@testable import Larder

/// Meals logged with Log food show as eaten in the week plan (Tommy, 11/12).
struct LoggedMealsTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        return calendar
    }()
    private func time(_ day: Int, _ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    @Test func groupsByDayAndMealAndSkipsSnacks() {
        let foods: [LoggedMeals.Food] = [
            .init(at: time(11, 8), meal: "breakfast", name: "Porridge", kcal: 300),
            .init(at: time(11, 8), meal: "breakfast", name: "Banana", kcal: 100),
            .init(at: time(11, 15), meal: "snack", name: "Biscuit", kcal: 80),
            .init(at: time(10, 19), meal: "dinner", name: "Curry", kcal: 650),
        ]
        let byDay = LoggedMeals.byDay(foods, calendar: calendar)
        let today = calendar.startOfDay(for: time(11, 8))
        #expect(byDay[today]?[.breakfast]?.kcal == 400)
        #expect(byDay[today]?[.breakfast]?.names == ["Porridge", "Banana"])
        #expect(byDay[today]?.count == 1)
        #expect(byDay[calendar.startOfDay(for: time(10, 19))]?[.dinner]?.detail == "Logged · 650 kcal")
    }

    @Test func aLoggedMealIsntMissed() {
        let yesterday = calendar.startOfDay(for: time(10, 0))
        let plan = [PlanEntry(day: yesterday, slot: .dinner, recipe: Recipe.samples[0]),
                    PlanEntry(day: yesterday, slot: .lunch, recipe: Recipe.samples[1])]
        let logged = LoggedMeals.byDay([.init(at: time(10, 19), meal: "dinner", name: "Curry", kcal: 650)], calendar: calendar)
        let missed = PlanMoves.missed(plan, logged: logged, now: time(11, 9), calendar: calendar)
        #expect(missed.map(\.slot) == [.lunch])
    }
}
