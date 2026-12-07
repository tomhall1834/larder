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
