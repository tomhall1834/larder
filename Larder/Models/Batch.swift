import Foundation

/// Prep and bake (Tommy, 07/12): something made in bulk on a day, like a sourdough loaf or a pot of
/// soup, that goes into the fridge, freezer or cupboard once made. Shared with the household.
struct Batch: Identifiable, Hashable, Sendable {
    var id = UUID()
    /// Start of the day it's planned to be made.
    var day: Date
    var recipe: Recipe?
    var location: StorageLocation = .freezer
    var madeAt: Date?
    var createdAt: Date = .now

    var title: String { recipe?.title ?? "Batch" }
    /// What it makes, from the recipe's servings: 6 portions of soup, 12 slices of bread.
    var portions: Int { max(recipe?.servings ?? 1, 1) }
    var isMade: Bool { madeAt != nil }
}

/// The rules for batches. Pure, so it's tested.
enum Batches {
    /// Prefix on a meal planned from a batch, like `Leftovers.prefix`.
    static func mealPrefix(_ location: StorageLocation) -> String {
        switch location {
        case .freezer: "From the freezer: "
        case .fridge: "From the fridge: "
        case .cupboard: "From the cupboard: "
        }
    }

    /// Still to make, from yesterday on (a missed one stays a day so it can be ticked late), by day.
    static func upcoming(_ batches: [Batch], now: Date = .now, calendar: Calendar = .current) -> [Batch] {
        let from = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now)) ?? now
        return batches.filter { !$0.isMade && $0.day >= from }.sorted { $0.day < $1.day }
    }

    /// Batches still to make, as plan entries, so their ingredients go on the shopping list.
    static func shoppingEntries(_ batches: [Batch]) -> [PlanEntry] {
        batches.filter { !$0.isMade && $0.recipe != nil }
            .map { PlanEntry(id: $0.id, day: $0.day, slot: .dinner, recipe: $0.recipe) }
    }

    /// Suggested use-by for something home-made, from the day it's made. Changeable when it's made.
    /// Fridge: 2 days, the FSA's advice for cooked leftovers. Freezer: 3 months, a quality guide
    /// (food stays safe frozen; it slowly loses flavour). Cupboard: 4 days, homemade bread.
    static func suggestedUseBy(_ location: StorageLocation, madeOn day: Date, calendar: Calendar = .current) -> Date {
        let start = calendar.startOfDay(for: day)
        return switch location {
        case .fridge: calendar.date(byAdding: .day, value: 2, to: start) ?? start
        case .freezer: calendar.date(byAdding: .month, value: 3, to: start) ?? start
        case .cupboard: calendar.date(byAdding: .day, value: 4, to: start) ?? start
        }
    }

    /// Where it probably goes: bread and bakes in the cupboard, everything else in the freezer.
    static func suggestedLocation(for title: String) -> StorageLocation {
        let words = CoFIDSearch.words(title)
        let bakes = ["bread", "loaf", "sourdough", "focaccia", "rolls", "buns", "cake", "cookies", "biscuits", "flapjack",
                     "flapjacks", "brownies", "muffins", "scones", "granola", "bagels", "baguette", "ciabatta"]
        return words.contains(where: bakes.contains) ? .cupboard : .freezer
    }

    /// The larder item a made batch becomes: its portions, where it went and when to eat it by.
    static func pantryItem(for batch: Batch, portions: Double, location: StorageLocation, useBy: Date?,
                           now: Date = .now) -> PantryItem {
        PantryItem(name: batch.title, location: location, quantity: max(portions, 0.5), unit: .portion,
                   useBy: useBy, source: .batch, addedAt: now)
    }

    /// Larder items that came from batches, with the batch they came from when it's still known.
    static func inLarder(_ pantry: [PantryItem], batches: [Batch]) -> [(item: PantryItem, batch: Batch?)] {
        pantry.filter { $0.source == .batch && $0.quantity > 0 }
            .sorted { ($0.location == .freezer ? 1 : 0, $0.useBy ?? .distantFuture) < ($1.location == .freezer ? 1 : 0, $1.useBy ?? .distantFuture) }
            .map { item in
                (item, batches.filter(\.isMade).last { RecipeMatching.normalised($0.title) == RecipeMatching.normalised(item.name) })
            }
    }

    /// A meal from a made batch, e.g. "From the freezer: Leek & potato soup". Nothing to buy; "Cooked
    /// it" takes the portions out of the larder.
    static func mealRecipe(from item: PantryItem, batch: Batch?, servings: Int) -> Recipe {
        let source = batch?.recipe
        let reheat: [String] = switch item.location {
        case .freezer:
            ["Defrost in the fridge overnight, or in the microwave on defrost.",
             "Reheat until steaming hot all the way through. Only reheat it once."]
        case .fridge:
            ["Reheat until steaming hot all the way through, or serve cold if it's meant to be."]
        case .cupboard:
            ["Serve as it is, or warm or toast it."]
        }
        return Recipe(title: mealPrefix(item.location) + item.name, minutes: item.location == .freezer ? 15 : 5,
                      kcalPerServing: source?.kcalPerServing, servings: servings,
                      ingredients: [Ingredient(name: item.name, quantity: Double(servings), unit: "portion",
                                               pantryID: item.id, isStaple: true)],
                      method: reheat, pitch: "Made in a batch.",
                      mealTypes: source?.mealTypes ?? [.lunch, .dinner],
                      proteinG: source?.proteinG, carbsG: source?.carbsG, fatG: source?.fatG)
    }

    /// "Sat · Makes 6 portions · Freezer".
    static func line(_ batch: Batch, calendar: Calendar = .current) -> String {
        let day = calendar.isDateInToday(batch.day) ? "Today"
            : calendar.isDateInTomorrow(batch.day) ? "Tomorrow"
            : batch.day.formatted(.dateTime.weekday(.abbreviated).locale(Locale(identifier: "en_GB")))
        return "\(day) · Makes \(batch.portions) portion\(batch.portions == 1 ? "" : "s") · \(batch.location.title)"
    }
}

extension Batch {
    static var samples: [Batch] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let soup = Recipe(title: "Leek & potato soup", minutes: 50, kcalPerServing: 240, servings: 6,
                          ingredients: [Ingredient(name: "Leeks", quantity: 3, unit: "count"),
                                        Ingredient(name: "Potatoes", quantity: 600, unit: "g"),
                                        Ingredient(name: "Vegetable stock", quantity: 1.2, unit: "l")],
                          method: ["Soften the leeks in butter for 10 minutes.", "Add the potatoes and stock and simmer for 20 minutes.",
                                   "Blend, season, and cool quickly before freezing in portions."],
                          pitch: "Freezes well in portions.", mealTypes: [.lunch])
        let bread = Recipe(title: "Classic sourdough loaf", minutes: 1_440, kcalPerServing: 130, servings: 12,
                           ingredients: [Ingredient(name: "Strong white flour", quantity: 500, unit: "g"),
                                         Ingredient(name: "Sourdough starter", quantity: 100, unit: "g")],
                           method: ["Mix, rest, then stretch and fold over 3 hours.", "Shape, then prove overnight in the fridge.",
                                    "Bake at 240°C in a lidded pot for 20 minutes, then 20 minutes uncovered."],
                           pitch: "Overnight prove for a crisp crust.", mealTypes: [.breakfast, .snack])
        return [
            Batch(day: calendar.date(byAdding: .day, value: 2, to: today) ?? today, recipe: soup, location: .freezer),
            Batch(day: calendar.date(byAdding: .day, value: 5, to: today) ?? today, recipe: bread, location: .cupboard),
        ]
    }
}
