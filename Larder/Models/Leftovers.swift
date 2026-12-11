import Foundation

/// Last night's dinner planned as the next day's lunch (LARD-83). It's an ordinary recipe with
/// nothing to buy: the dinner is saved at double the servings, so the shopping list covers both.
enum Leftovers {
    static let prefix = "Leftovers: "

    /// Leftovers, or a portion from a batch ("From the fridge: …").
    static func isLeftover(_ recipe: Recipe) -> Bool {
        recipe.title.hasPrefix(prefix) || StorageLocation.allCases.contains { recipe.title.hasPrefix(Batches.mealPrefix($0)) }
    }

    /// `daysLater` is how long after cooking it's eaten: past `PlanBoard.fridgeDays` it's frozen
    /// on the day (FSA: eat leftovers within 2 days). `prep` is a meal-prep batch (Tommy, 11/12).
    static func recipe(of dinner: Recipe, servings: Int, slot: MealSlot = .lunch, prep: Bool = false,
                       daysLater: Int = 1, cookedOn: Date? = nil, batch: StorageLocation? = nil) -> Recipe {
        let day = cookedOn.map { $0.formatted(.dateTime.weekday(.wide)) }
        let pitch = prep ? (daysLater == 0 ? "From the batch you make today." : "From the batch made \(day ?? "earlier").")
            : (daysLater <= 1 ? "Cooked double the night before." : "Cooked extra \(day ?? "earlier").")
        let keep = daysLater > PlanBoard.fridgeDays
            ? "Freeze this portion on the day it's cooked, once cool. Defrost it in the fridge the night before."
            : "Eat within \(PlanBoard.fridgeDays) days. If it's a hot dish, reheat until steaming hot all the way through."
        // A batch in Prep & bake reads like one from the larder: "From the fridge: Beef chilli".
        let title = (batch.map(Batches.mealPrefix) ?? prefix) + dinner.title
        return Recipe(title: title, minutes: 5, kcalPerServing: dinner.kcalPerServing, servings: servings,
                      ingredients: [Ingredient(name: "Leftover " + dinner.title, quantity: Double(servings), unit: "portion", isStaple: true)],
                      method: ["Cool the extra portions and get them into the fridge within 2 hours of cooking.", keep],
                      pitch: pitch, mealTypes: [slot.mealType],
                      proteinG: dinner.proteinG, carbsG: dinner.carbsG, fatG: dinner.fatG)
    }

    /// A lunch can be the leftovers of the dinner the day before, and each dinner feeds one lunch.
    static func canFollow(lunch: DraftKey, dinner: DraftKey, in days: [DraftDay], calendar: Calendar = .current) -> Bool {
        guard lunch.slot == .lunch, dinner.slot == .dinner,
              let before = calendar.date(byAdding: .day, value: -1, to: lunch.day),
              calendar.isDate(before, inSameDayAs: dinner.day),
              let source = days.first(where: { $0.id == dinner }), !source.removed, source.recipe != nil
        else { return false }
        return !days.contains { $0.id != lunch && $0.leftoverOf == dinner && !$0.removed }
    }

    /// Keeps leftover lunches in step with their dinners: renamed if the dinner changed,
    /// emptied if it's gone.
    static func sync(_ days: [DraftDay], servings: Int) -> [DraftDay] {
        days.map { day in
            guard let source = day.leftoverOf else { return day }
            var day = day
            if let dinner = days.first(where: { $0.id == source }), !dinner.removed, let recipe = dinner.recipe {
                if day.recipe?.title != prefix + recipe.title || day.recipe?.servings != servings {
                    day.recipe = Leftovers.recipe(of: recipe, servings: servings)
                }
            } else if !(days.first(where: { $0.id == source })?.pending ?? false) {
                day.recipe = nil
                day.reason = nil
                day.leftoverOf = nil
                day.locked = false
            }
            return day
        }
    }
}
