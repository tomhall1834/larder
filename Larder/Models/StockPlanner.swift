import Foundation

/// "Cook from what's in" (LARD-95): plans meals from the food in the kitchen, counting amounts,
/// so the same 6 eggs or 500 g of mince aren't planned into more meals than they cover. Each meal
/// may need a few things bought. When the stock runs out, the rest of the week is left free rather
/// than filled with meals that need a full shop. Pure, so it's tested.
enum StockPlanner {
    /// The most things a meal may need buying.
    static let maxBuy = 3
    /// A meal must use at least this many things from the kitchen (fewer if the recipe is that short).
    static let minUses = 2

    /// What one meal takes from the stock left, and what it needs buying.
    struct Cover: Equatable, Sendable {
        var have: [String] = []
        /// Not in, or not enough of it.
        var buy: [String] = []

        var fits: Bool { buy.count <= StockPlanner.maxBuy && !have.isEmpty }
    }

    /// The recipe's ingredients at the servings being planned.
    static func ingredients(_ recipe: Recipe, servings: Int) -> [Ingredient] {
        servings > 0 && servings != recipe.servings ? recipe.ingredients(forServings: servings) : recipe.ingredients
    }

    /// How much of `item` one ingredient line needs, in the item's unit. Amounts that don't compare
    /// (2 cloves of a 1-pack garlic, "some" cheese) take one ordinary use, so the item still runs out.
    static func need(_ ingredient: Ingredient, of item: PantryItem) -> Double {
        guard let quantity = ingredient.quantity else { return 0 }
        return PantryUnits.convert(quantity, from: ingredient.unit, to: item.unit)
            ?? min(PantryUse.step(for: item.unit), item.quantity)
    }

    static func cover(_ recipe: Recipe, servings: Int, ledger: [PantryItem]) -> Cover {
        if recipe.isOutline {
            let ids = Set(recipe.usesPantryIDs ?? [])
            return Cover(have: ledger.filter { ids.contains($0.id) }.map { $0.name.lowercased() },
                         buy: (recipe.toBuy ?? []).map { $0.lowercased() })
        }
        var left = ledger
        var cover = Cover()
        var seen = Set<UUID>()
        for ingredient in ingredients(recipe, servings: servings) {
            guard let item = RecipeMatching.match(ingredient, in: left),
                  let index = left.firstIndex(where: { $0.id == item.id }) else {
                if !ingredient.isStaple, !cover.buy.contains(ingredient.name.lowercased()) {
                    cover.buy.append(ingredient.name.lowercased())
                }
                continue
            }
            let needed = need(ingredient, of: item)
            if needed > item.quantity * 1.05 {
                // Some in, not enough: buying more counts as a thing to buy.
                if !cover.buy.contains(ingredient.name.lowercased()) { cover.buy.append(ingredient.name.lowercased()) }
            } else if seen.insert(item.id).inserted {
                cover.have.append(item.name.lowercased())
            }
            left[index].quantity -= min(needed, item.quantity)
            if PantryDeduction.isEmpty(left[index].quantity, unit: item.unit) { left.remove(at: index) }
        }
        return cover
    }

    /// The stock after cooking this.
    static func take(_ recipe: Recipe, servings: Int, from ledger: [PantryItem]) -> [PantryItem] {
        if recipe.isOutline {
            // A short idea has no amounts yet: it takes half of each thing it uses, or all of it
            // when there's only a meal's worth left (three ordinary uses). 12 chicken thighs cover
            // three meals, 500 g of rice two, 6 eggs two.
            let ids = Set(recipe.usesPantryIDs ?? [])
            return ledger.compactMap { item in
                guard ids.contains(item.id) else { return item }
                guard item.quantity > 3 * PantryUse.step(for: item.unit) else { return nil }
                var copy = item
                copy.quantity = PantryUnits.tidy(item.quantity / 2, unit: item.unit.rawValue)
                return copy
            }
        }
        var left = ledger
        for ingredient in ingredients(recipe, servings: servings) {
            guard let item = RecipeMatching.match(ingredient, in: left),
                  let index = left.firstIndex(where: { $0.id == item.id }) else { continue }
            left[index].quantity -= min(need(ingredient, of: item), item.quantity)
            if PantryDeduction.isEmpty(left[index].quantity, unit: item.unit) { left.remove(at: index) }
        }
        return left
    }

    /// Uses enough of the kitchen to count as "from what's in".
    static func suitable(_ recipe: Recipe, cover: Cover) -> Bool {
        let wanted = recipe.isOutline ? 1 : min(minUses, max(1, recipe.ingredients.filter { !$0.isStaple }.count))
        return cover.buy.count <= maxBuy && cover.have.count >= wanted
    }

    /// Whether there's enough left for another meal: at least two things that aren't used up.
    static func enoughLeft(_ ledger: [PantryItem]) -> Bool {
        ledger.filter { !PantryDeduction.isEmpty($0.quantity, unit: $0.unit) }.count >= minUses
    }

    /// The stock left after every meal in the draft, earliest first.
    static func ledger(after days: [DraftDay], pantry: [PantryItem], servings: Int, except: DraftKey? = nil) -> [PantryItem] {
        var seen = Set<UUID>()
        return days.filter { !$0.removed && $0.id != except }
            .sorted { $0.id < $1.id }
            .compactMap(\.recipe)
            .filter { seen.insert($0.id).inserted } // a repeat or leftovers shares the first one's food
            .reduce(pantry) { take($1, servings: servings, from: $0) }
    }

    /// Each meal's cover against what the earlier meals left, for the draft cards.
    static func stock(for days: [DraftDay], pantry: [PantryItem], servings: Int) -> [DraftKey: DraftStock] {
        var ledger = pantry
        var seen = Set<UUID>()
        var result: [DraftKey: DraftStock] = [:]
        for day in days.sorted(by: { $0.id < $1.id }) where !day.removed {
            guard let recipe = day.recipe else { continue }
            guard seen.insert(recipe.id).inserted else { result[day.id] = DraftStock(uses: [], buy: []); continue }
            let cover = cover(recipe, servings: servings, ledger: ledger)
            result[day.id] = DraftStock(uses: cover.have, buy: cover.buy)
            ledger = take(recipe, servings: servings, from: ledger)
        }
        return result
    }

    /// Fills open meals from known recipes (cooked before, the recipe book, saved ideas) that use
    /// what's in and need at most `maxBuy` things. Dinners first, then lunches, then breakfasts,
    /// each picking the meal that uses the most, soonest-to-go-off food. Stops when the stock runs out.
    static func fill(_ days: [DraftDay], candidates: [(recipe: Recipe, reason: DraftReason)], pantry: [PantryItem],
                     servings: Int, exclude: Set<String>, guide: WeekGuide = .init(),
                     now: Date = .now, calendar: Calendar = .current) -> [DraftDay] {
        var result = days.sorted { $0.id < $1.id }
        var taken = exclude.union(result.compactMap { $0.recipe.map { WeekDrafter.key($0.title) } })
        var ledger = ledger(after: result, pantry: pantry, servings: servings)
        let order = [MealSlot.dinner, .lunch, .breakfast].flatMap { slot in result.indices.filter { result[$0].slot == slot } }
            + result.indices.filter { ![MealSlot.dinner, .lunch, .breakfast].contains(result[$0].slot) }
        for index in order where result[index].isOpen {
            guard enoughLeft(ledger) else { break }
            let slot = result[index].slot
            var best: (recipe: Recipe, reason: DraftReason, score: Double)?
            for (offset, candidate) in candidates.enumerated() {
                let recipe = candidate.recipe
                guard !taken.contains(WeekDrafter.key(recipe.title)), WeekDrafter.suits(recipe, slot),
                      !guide.avoids(recipe, pantry: pantry) else { continue }
                let cover = cover(recipe, servings: servings, ledger: ledger)
                guard suitable(recipe, cover: cover) else { continue }
                let score = WeekDrafter.score(recipe, ledger: ledger, now: now, calendar: calendar)
                    + 0.3 * Double(cover.have.count) - 0.4 * Double(cover.buy.count)
                    + guide.bonus(recipe, pantry: pantry) - Double(offset) * 0.0001
                if best == nil || score > best!.score { best = (recipe, candidate.reason, score) }
            }
            guard let best else { continue }
            result[index].recipe = best.recipe
            result[index].reason = best.reason
            taken.insert(WeekDrafter.key(best.recipe.title))
            ledger = take(best.recipe, servings: servings, from: ledger)
        }
        return result
    }
}

extension StockPlanner {
    static func leftFreeText(covered: Int, free: Int) -> String {
        let meals = "\(free) meal\(free == 1 ? "" : "s")"
        guard covered > 0 else {
            return "There isn't enough in to make a meal from. Add what you've bought, or plan a full week instead."
        }
        return "What's in covers \(covered) meal\(covered == 1 ? "" : "s"). \(meals) left free: tap Add back to plan \(free == 1 ? "it" : "one") anyway."
    }
}

/// "Plan meals" on the Larder tab asks the Week tab to open Plan my week from what's in.
enum PlanFromStock {
    static let key = "week.planFromStock"
}
