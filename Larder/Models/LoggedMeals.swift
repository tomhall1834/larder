import Foundation

/// What's been logged for one meal on one day, from the food log (Tommy, 11/12).
struct LoggedMeal: Equatable, Sendable {
    var names: [String]
    var kcal: Int

    var title: String { UsualBook.comboName(names) }
    var detail: String { "Logged · \(kcal.formatted()) kcal" }
}

/// The food log by day and meal, so the week plan shows meals logged with Log food as eaten,
/// not only ones marked cooked from the plan. Pure, so it's tested.
enum LoggedMeals {
    struct Food: Sendable {
        var at: Date
        var meal: String
        var name: String
        var kcal: Int
    }

    /// Breakfast, lunch and dinner by day; snacks aren't plan meals.
    static func byDay(_ foods: [Food], calendar: Calendar = .current) -> [Date: [MealSlot: LoggedMeal]] {
        var result: [Date: [MealSlot: LoggedMeal]] = [:]
        for food in foods.sorted(by: { $0.at < $1.at }) {
            guard let slot = MealSlot(rawValue: food.meal) else { continue }
            let day = calendar.startOfDay(for: food.at)
            var meal = result[day]?[slot] ?? LoggedMeal(names: [], kcal: 0)
            meal.names.append(food.name)
            meal.kcal += food.kcal
            result[day, default: [:]][slot] = meal
        }
        return result
    }
}
