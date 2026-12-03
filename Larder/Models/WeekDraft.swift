import Foundation

/// Why a meal is in the draft week (LARD-74), shown on each day.
enum DraftReason: String, Codable, Hashable, Sendable {
    /// Cooked before and given a thumbs up (LARD-75). No Claude call.
    case liked
    /// Cooked before, not rated. No Claude call.
    case favourite
    /// From saved meal ideas for the current pantry. No Claude call.
    case usesStock
    /// New from Claude, for a day nothing else fitted.
    case new
    /// Picked by hand.
    case yourPick

    var title: String {
        switch self {
        case .liked: "You liked this"
        case .favourite: "Cooked before"
        case .usesStock: "Uses your stock"
        case .new: "New idea"
        case .yourPick: "Your pick"
        }
    }
}

/// One day of the draft. Nothing here is in the plan until Accept.
struct DraftDay: Identifiable, Hashable, Sendable {
    var day: Date
    var recipe: Recipe?
    var reason: DraftReason?
    /// Locked days keep their meal when the draft is regenerated.
    var locked = false
    /// Removed days get no meal from the draft (anything already planned there stays).
    var removed = false
    /// Waiting for Claude to fill it.
    var pending = false

    var id: Date { day }
    /// Open for the drafter to fill.
    var isOpen: Bool { recipe == nil && !locked && !removed }
}

/// What a draft day uses from the pantry and what it needs buying, after the days before it.
struct DraftStock: Equatable, Sendable {
    var uses: [String]
    var buy: [String]
}

/// Drafts a week of meals from what's already known, then leaves gaps for one Claude call.
/// Pure, so it's tested.
///
/// Fill order: 1) meals cooked before (thumbs up, then unrated; never thumbs down), 2) saved ideas for the current pantry, 3) Claude for the gaps.
/// Within each, meals that use the soonest use-by stock go first and get the earliest days.
/// No meal twice in the week, and nothing cooked in the last 7 days unless picked or locked.
enum WeekDrafter {
    static let recentDays = 7

    static func key(_ title: String) -> String { RecipeMatching.normalised(title) }

    /// Meals cooked before, newest first, once each. Only full recipes (they have ingredients).
    static func favourites(from plan: [PlanEntry]) -> [Recipe] {
        var seen = Set<String>()
        return plan
            .filter { $0.cookedAt != nil }
            .sorted { ($0.cookedAt ?? $0.day) > ($1.cookedAt ?? $1.day) }
            .compactMap { entry -> Recipe? in
                guard let recipe = entry.recipe, !recipe.isOutline, seen.insert(key(recipe.title)).inserted else { return nil }
                return recipe
            }
    }

    /// Meals cooked before that the draft may reuse: thumbs up first, then unrated, newest first
    /// within each. Thumbs-down meals are left out (they can still be picked by hand).
    static func reusable(from plan: [PlanEntry]) -> [Recipe] {
        let all = favourites(from: plan)
        return all.filter { $0.rating == .up } + all.filter { $0.rating == nil }
    }

    /// Title keys of meals given a thumbs down: never drafted, and Claude is asked to avoid them.
    static func disliked(_ plan: [PlanEntry]) -> Set<String> {
        Set(favourites(from: plan).filter { $0.rating == .down }.map { key($0.title) })
    }

    /// The thumbs-down meals' titles, for Claude's "never suggest" list.
    static func dislikedTitles(_ plan: [PlanEntry]) -> [String] {
        favourites(from: plan).filter { $0.rating == .down }.map(\.title)
    }

    /// Titles cooked in the last 7 days, which the draft leaves out.
    static func recentlyCooked(_ plan: [PlanEntry], now: Date = .now, calendar: Calendar = .current) -> Set<String> {
        let since = calendar.date(byAdding: .day, value: -recentDays, to: calendar.startOfDay(for: now)) ?? now
        return Set(plan.compactMap { entry in
            guard let cooked = entry.cookedAt, cooked >= since, let recipe = entry.recipe else { return nil }
            return key(recipe.title)
        })
    }

    /// Fills the open days, in day order, from favourites then saved ideas.
    /// Days it can't fill stay open: those are the gaps for Claude.
    static func fill(_ days: [DraftDay], favourites: [Recipe], ideas: [Recipe], pantry: [PantryItem],
                     exclude: Set<String>, now: Date = .now, calendar: Calendar = .current) -> [DraftDay] {
        var result = days.sorted { $0.day < $1.day }
        var taken = exclude.union(result.compactMap { $0.recipe.map { key($0.title) } })
        var ledger = pantry
        // Liked meals, then unrated ones, then saved ideas: each tier is used up before the next.
        let tiers: [(recipes: [Recipe], reason: DraftReason)] = [
            (favourites.filter { $0.rating == .up }, .favourite),
            (favourites.filter { $0.rating != .up && $0.rating != .down }, .favourite),
            (ideas, .usesStock),
        ]

        for index in result.indices {
            if let recipe = result[index].recipe {
                ledger = consume(recipe, from: ledger)
                continue
            }
            guard result[index].isOpen else { continue }
            for tier in tiers {
                var pool = tier.recipes.filter { !taken.contains(key($0.title)) }
                // A saved idea only "uses your stock" if some of it is still unclaimed (LARD-76);
                // otherwise the day is left for Claude, who sees what's left.
                if tier.reason == .usesStock {
                    pool = pool.filter { score($0, ledger: ledger, now: now, calendar: calendar) > 0 }
                }
                guard let best = best(in: pool, ledger: ledger, now: now, calendar: calendar) else { continue }
                result[index].recipe = best
                result[index].reason = tier.reason == .favourite && best.rating == .up ? .liked : tier.reason
                taken.insert(key(best.title))
                ledger = consume(best, from: ledger)
                break
            }
        }
        return result
    }

    /// Meals not yet in the draft, best first, for "Swap".
    static func alternatives(for day: Date, in days: [DraftDay], favourites: [Recipe], ideas: [Recipe],
                             pantry: [PantryItem], exclude: Set<String>, limit: Int = 3,
                             now: Date = .now, calendar: Calendar = .current) -> [(recipe: Recipe, reason: DraftReason)] {
        let taken = exclude.union(days.compactMap { $0.recipe.map { key($0.title) } })
        let ledger = ledgerBefore(day, in: days, pantry: pantry)
        var seen = taken
        var result: [(recipe: Recipe, reason: DraftReason)] = []
        let reusable = favourites.filter { $0.rating != .down }
        for (recipes, reason) in [(reusable, DraftReason.favourite), (ideas, .usesStock)] {
            let pool = recipes.filter { seen.insert(key($0.title)).inserted }
            let ranked = pool.enumerated().sorted {
                let a = score($0.element, ledger: ledger, now: now, calendar: calendar)
                let b = score($1.element, ledger: ledger, now: now, calendar: calendar)
                return a == b ? $0.offset < $1.offset : a > b
            }
            result += ranked.map { ($0.element, reason == .favourite && $0.element.rating == .up ? .liked : reason) }
        }
        return Array(result.prefix(limit))
    }

    /// The draft cleared for "Regenerate": locked and removed days stay, everything else is open again.
    /// Returns the titles that were cleared, so the new draft can try something different.
    static func clearUnlocked(_ days: [DraftDay]) -> (days: [DraftDay], cleared: Set<String>) {
        var cleared = Set<String>()
        let reset = days.map { day -> DraftDay in
            guard !day.locked, !day.removed else { return day }
            if let recipe = day.recipe { cleared.insert(key(recipe.title)) }
            var open = day
            open.recipe = nil
            open.reason = nil
            open.pending = false
            return open
        }
        return (reset, cleared)
    }

    /// What each day uses from stock and needs buying, with earlier days' use taken off first,
    /// so the same eggs aren't counted for two meals.
    static func stock(for days: [DraftDay], pantry: [PantryItem]) -> [Date: DraftStock] {
        var ledger = pantry
        var result: [Date: DraftStock] = [:]
        for day in days.sorted(by: { $0.day < $1.day }) where !day.removed {
            guard let recipe = day.recipe else { continue }
            result[day.day] = stockLine(recipe, ledger: ledger, pantry: pantry)
            ledger = consume(recipe, from: ledger)
        }
        return result
    }

    /// The pantry left after every meal in the draft, for the Claude call that fills the gaps.
    static func leftover(_ days: [DraftDay], pantry: [PantryItem]) -> [PantryItem] {
        days.filter { !$0.removed }
            .sorted { $0.day < $1.day }
            .compactMap(\.recipe)
            .reduce(pantry) { consume($1, from: $0) }
    }

    /// The pantry left before `day`, after the draft's earlier meals.
    static func ledgerBefore(_ day: Date, in days: [DraftDay], pantry: [PantryItem]) -> [PantryItem] {
        days.filter { $0.day < day && !$0.removed }
            .sorted { $0.day < $1.day }
            .compactMap(\.recipe)
            .reduce(pantry) { consume($1, from: $0) }
    }

    // MARK: Stock

    /// `pantry` is the stock before the draft: a short idea's item that an earlier day has
    /// already claimed shows under "Buy" (LARD-76), as a full recipe's would.
    static func stockLine(_ recipe: Recipe, ledger: [PantryItem], pantry: [PantryItem] = []) -> DraftStock {
        if recipe.isOutline {
            var seen = Set<UUID>()
            let ids = (recipe.usesPantryIDs ?? []).filter { seen.insert($0).inserted }
            let uses = ids.compactMap { id in ledger.first { $0.id == id }?.name.lowercased() }
            let claimed = ids.filter { id in !ledger.contains { $0.id == id } }
                .compactMap { id in pantry.first { $0.id == id }?.name.lowercased() }
            return DraftStock(uses: uses, buy: claimed + (recipe.toBuy ?? []).map { $0.lowercased() })
        }
        var seen = Set<UUID>()
        var uses: [String] = []
        var buy: [String] = []
        for ingredient in recipe.ingredients {
            switch RecipeMatching.status(of: ingredient, in: ledger) {
            case .have(let item): if seen.insert(item.id).inserted { uses.append(item.name.lowercased()) }
            case .buy: buy.append(ingredient.name.lowercased())
            case .staple: break
            }
        }
        return DraftStock(uses: uses, buy: buy)
    }

    /// The pantry after cooking this, as "Cooked it" would leave it. Short ideas have no
    /// amounts yet, so they claim everything they use (LARD-76): later days in the draft
    /// don't count on it, so the week spreads the stock instead of using the same items daily.
    static func consume(_ recipe: Recipe, from pantry: [PantryItem]) -> [PantryItem] {
        if recipe.isOutline {
            let used = Set(recipe.usesPantryIDs ?? [])
            return pantry.filter { !used.contains($0.id) }
        }
        var left = pantry
        for change in PantryDeduction.changes(for: recipe.ingredients, pantry: pantry) {
            switch change.action {
            case .useUp: left.removeAll { $0.id == change.item.id }
            case .reduce(let quantity):
                if let index = left.firstIndex(where: { $0.id == change.item.id }) { left[index].quantity = quantity }
            case .keep: break
            }
        }
        return left
    }

    /// How much a meal uses stock that's still there, weighted to the soonest use-by.
    static func score(_ recipe: Recipe, ledger: [PantryItem], now: Date, calendar: Calendar) -> Double {
        let items: [PantryItem]
        if recipe.isOutline {
            items = (recipe.usesPantryIDs ?? []).compactMap { id in ledger.first { $0.id == id } }
        } else {
            items = recipe.ingredients.compactMap { RecipeMatching.match($0, in: ledger) }
        }
        var seen = Set<UUID>()
        return items.filter { seen.insert($0.id).inserted }.reduce(0) { total, item in
            guard let useBy = item.useBy else { return total + 0.1 }
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                               to: calendar.startOfDay(for: useBy)).day ?? 0
            return total + 1 / Double(1 + max(0, days))
        }
    }

    private static func best(in pool: [Recipe], ledger: [PantryItem], now: Date, calendar: Calendar) -> Recipe? {
        pool.enumerated().max { a, b in
            let sa = score(a.element, ledger: ledger, now: now, calendar: calendar)
            let sb = score(b.element, ledger: ledger, now: now, calendar: calendar)
            return sa == sb ? a.offset > b.offset : sa < sb
        }?.element
    }
}

/// The choices before drafting, remembered between uses (UserDefaults on this phone).
struct WeekDraftOptions: Codable, Equatable, Sendable {
    enum Mode: String, Codable, Sendable { case fillGaps, replace }

    /// Weekdays (1 = Sunday … 7 = Saturday) left out of the draft.
    var skippedWeekdays: Set<Int> = []
    var servings = 2
    var mode: Mode = .fillGaps

    static let key = "weekDraftOptions"

    static func load(_ defaults: UserDefaults = .standard) -> WeekDraftOptions {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(WeekDraftOptions.self, from: $0) } ?? .init()
    }

    func save(_ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }

    /// The days to draft: the week minus skipped weekdays, and, when filling gaps, minus days already planned.
    func days(week: [Date], planned: [PlanEntry?], calendar: Calendar = .current) -> [Date] {
        zip(week, planned).compactMap { day, entry in
            guard !skippedWeekdays.contains(calendar.component(.weekday, from: day)) else { return nil }
            if mode == .fillGaps, entry != nil { return nil }
            return day
        }
    }
}
