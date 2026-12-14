import Foundation

/// The household's recipe book (LARD-94): a starter set bundled with the app (written once by
/// Claude, never scraped), plus ideas added from Claude with "Refresh", minus anything taken out
/// ("Not for us") or given a thumbs down after cooking. Swaps and Plan my week use it before asking
/// Claude, so Claude is only needed for what the book can't cover. Pure parts, so they're tested.
enum RecipeBook {
    /// The most ideas kept from Refresh, so the shared record stays small.
    static let maxAdded = 150
    /// Ideas asked for on each Refresh.
    static let refreshCount = 6

    static let bundled: [Recipe] = load()

    static func load(bundle: Bundle = .main) -> [Recipe] {
        guard let url = bundle.url(forResource: "recipe-book", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Recipe].self, from: data)) ?? []
    }

    /// What's in the book now, bundled first then added, without removed or disliked meals.
    static func recipes(bundled: [Recipe] = RecipeBook.bundled, added: [Recipe], removed: Set<String>,
                        plan: [PlanEntry]) -> [Recipe] {
        let out = removed.union(WeekDrafter.disliked(plan))
        var seen = Set<String>()
        return (bundled + added).filter {
            let key = RecipeMatching.normalised($0.title)
            return !out.contains(key) && seen.insert(key).inserted
        }
    }

    /// The book's recipes that were taken out, for "Put back".
    static func removedRecipes(bundled: [Recipe] = RecipeBook.bundled, added: [Recipe], removed: Set<String>) -> [Recipe] {
        (bundled + added).filter { removed.contains(RecipeMatching.normalised($0.title)) }
    }

    // MARK: Saved recipes (Tommy, 14/12)

    /// The titles saved with the bookmark, normalised.
    static func savedKeys(_ added: [Recipe]) -> Set<String> {
        Set(added.filter { $0.saved == true }.map { RecipeMatching.normalised($0.title) })
    }

    static func isSaved(_ title: String, added: [Recipe]) -> Bool {
        savedKeys(added).contains(RecipeMatching.normalised(title))
    }

    /// Saves a recipe to the book, or unsaves it. Saving keeps a full copy for both of you (any left-out
    /// ingredients go back in, the rating comes off). Unsaving keeps a Claude recipe in the book, just not
    /// under Saved; a saved built-in recipe goes back to being only built-in.
    static func toggleSaved(_ recipe: Recipe, added: [Recipe], bundled: [Recipe] = RecipeBook.bundled) -> [Recipe] {
        let key = RecipeMatching.normalised(recipe.title)
        var added = added
        let index = added.firstIndex { RecipeMatching.normalised($0.title) == key }
        if let index, added[index].saved == true {
            if bundled.contains(where: { RecipeMatching.normalised($0.title) == key }) {
                added.remove(at: index)
            } else {
                added[index].saved = nil
            }
            return added
        }
        var copy = recipe
        copy.ingredients += copy.leftOut ?? []
        copy.leftOut = nil
        copy.rating = nil
        copy.saved = true
        if let index {
            if added[index].isOutline || copy.isOutline == false { added[index] = copy } else { added[index].saved = true }
        } else {
            added.append(copy)
        }
        return added
    }

    /// The newest `maxAdded` Refresh ideas, and every saved recipe, in their order.
    static func trimmed(_ added: [Recipe], max: Int = RecipeBook.maxAdded) -> [Recipe] {
        let unsaved = added.filter { $0.saved != true }
        let drop = Set(unsaved.prefix(Swift.max(0, unsaved.count - max)).map(\.id))
        return added.filter { !drop.contains($0.id) }
    }

    // MARK: Suggested from stock (Tommy, 14/12)

    struct Suggestion: Identifiable, Hashable, Sendable {
        var recipe: Recipe
        /// Food in the larder it uses (not spices and staples), to use first at the front.
        var uses: [String]
        /// How many things it needs buying.
        var toBuy: Int
        var id: Recipe.ID { recipe.id }
    }

    /// Book recipes that make good use of what's in: at least two foods in stock, weighted to the
    /// soonest use-by, then the fewest things to buy.
    static func suggested(_ book: [Recipe], pantry: [PantryItem], meal: MealType? = nil, limit: Int = 5,
                          now: Date = .now, calendar: Calendar = .current) -> [Suggestion] {
        let food = pantry.filter { !$0.isStaple && !$0.isCookedMeal }
        let scored: [(Suggestion, Double)] = book.compactMap { recipe in
            if let meal, !recipe.meals.contains(meal) { return nil }
            let items: [PantryItem]
            let toBuy: Int
            if recipe.isOutline {
                items = (recipe.usesPantryIDs ?? []).compactMap { id in food.first { $0.id == id } }
                toBuy = recipe.toBuy?.count ?? 0
            } else {
                items = recipe.ingredients.compactMap { RecipeMatching.match($0, in: food) }
                toBuy = RecipeMatching.missing(recipe.ingredients, in: pantry).count
            }
            var seen = Set<UUID>()
            let used = PantrySorting.sorted(items.filter { seen.insert($0.id).inserted })
            guard used.count >= 2 else { return nil }
            let score = WeekDrafter.score(recipe, ledger: food, now: now, calendar: calendar)
            return (Suggestion(recipe: recipe, uses: used.map { $0.name.lowercased() }, toBuy: toBuy), score)
        }
        return scored.sorted { a, b in
            a.1 != b.1 ? a.1 > b.1 : a.0.toBuy != b.0.toBuy ? a.0.toBuy < b.0.toBuy : a.0.recipe.title < b.0.recipe.title
        }
        .prefix(limit).map(\.0)
    }

    static func encode(_ recipes: [Recipe]) -> String {
        (try? JSONEncoder().encode(recipes)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
    }

    static func decode(_ json: String?) -> [Recipe] {
        guard let data = json?.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([Recipe].self, from: data)) ?? []
    }

    static func keys(_ text: String?) -> Set<String> {
        Set((text ?? "").split(separator: "\n").map(String.init).filter { !$0.isEmpty })
    }

    /// Fills open meals in a draft from the book (LARD-94), best use of stock first, so Claude only
    /// plans what's left. Each recipe once; locked, removed and filled days are left alone.
    static func fill(_ days: [DraftDay], book: [Recipe], pantry: [PantryItem], exclude: Set<String>,
                     guide: WeekGuide = .init(), now: Date = .now, calendar: Calendar = .current) -> [DraftDay] {
        var result = days.sorted { $0.id < $1.id }
        var taken = exclude.union(result.compactMap { $0.recipe.map { WeekDrafter.key($0.title) } })
        for index in result.indices where result[index].isOpen {
            let target = DraftKey(day: result[index].day, slot: result[index].slot)
            let options = WeekDrafter.alternatives(for: target, in: result, favourites: [], ideas: [], book: book,
                                                   pantry: pantry, exclude: taken, guide: guide, limit: 1,
                                                   now: now, calendar: calendar)
            guard let best = options.first else { continue }
            result[index].recipe = best.recipe
            result[index].reason = .book
            taken.insert(WeekDrafter.key(best.recipe.title))
        }
        return result
    }
}
