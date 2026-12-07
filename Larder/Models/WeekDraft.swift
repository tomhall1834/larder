import Foundation

/// Why a meal is in the draft week (LARD-74), shown on each day.
enum DraftReason: String, Codable, Hashable, Sendable {
    /// Cooked before and given a thumbs up (LARD-75). No Claude call.
    case liked
    /// Cooked before, not rated. No Claude call.
    case favourite
    /// From saved meal ideas for the current pantry. No Claude call.
    case usesStock
    /// New from Claude.
    case new
    /// The same breakfast or lunch as earlier in the week (LARD-83).
    case again
    /// Last night's dinner, cooked double (LARD-83).
    case leftovers
    /// Picked by hand.
    case yourPick
    /// From the recipe book (LARD-94). No Claude call.
    case book

    var title: String {
        switch self {
        case .liked: "You liked this"
        case .favourite: "Cooked before"
        case .usesStock: "Uses your stock"
        case .new: "New idea"
        case .again: "Same as earlier"
        case .leftovers: "Leftovers"
        case .yourPick: "Your pick"
        case .book: "From your recipe book"
        }
    }
}

/// One meal of the draft: a day and a slot (LARD-79), in eating order.
struct DraftKey: Hashable, Comparable, Sendable {
    var day: Date
    var slot: MealSlot

    static func < (a: DraftKey, b: DraftKey) -> Bool {
        a.day == b.day ? a.slot < b.slot : a.day < b.day
    }
}

/// One meal of the draft (a day and a slot). Nothing here is in the plan until Accept.
struct DraftDay: Identifiable, Hashable, Sendable {
    var day: Date
    var slot: MealSlot = .dinner
    var recipe: Recipe?
    var reason: DraftReason?
    /// Locked days keep their meal when the draft is regenerated.
    var locked = false
    /// Removed days get no meal from the draft (anything already planned there stays).
    var removed = false
    /// Waiting for Claude to fill it.
    var pending = false

    /// The dinner this lunch is the leftovers of (LARD-83).
    var leftoverOf: DraftKey? = nil

    var id: DraftKey { DraftKey(day: day, slot: slot) }
    /// Open for the drafter to fill.
    var isOpen: Bool { recipe == nil && !locked && !removed }
}

/// What a draft day uses from the pantry and what it needs buying, after the days before it.
struct DraftStock: Equatable, Sendable {
    var uses: [String]
    var buy: [String]
}

/// Drafts a week of meals: a few cooked before, then one Claude call plans the rest as a week
/// (LARD-83). Pure, so it's tested.
///
/// Fill order: 1) up to `maxFavourites` meals cooked before (thumbs up, then unrated; never thumbs
/// down), dinners first, 2) Claude for everything else, using what's in first and sharing what's bought.
/// Saved ideas are offered in "Swap" and "Pick a meal", but not drafted.
/// No dinner twice in the week, and nothing cooked in the last 7 days unless picked or locked.
enum WeekDrafter {
    static let recentDays = 7
    /// "A couple of favourites" a week; at most `maxOtherFavourites` of them aren't dinners.
    static let maxFavourites = 3
    static let maxOtherFavourites = 1
    /// A lunch longer than this is a dinner. The prompt asks for 20; a little slack.
    static let maxLunchMinutes = 30

    static func key(_ title: String) -> String { RecipeMatching.normalised(title) }

    /// Fits the slot, and, for lunch, is quick enough to be one.
    static func suits(_ recipe: Recipe, _ slot: MealSlot) -> Bool {
        guard recipe.fits(slot) else { return false }
        guard slot == .lunch else { return true }
        if let minutes = recipe.minutes { return minutes <= maxLunchMinutes }
        // No time given: only meals whose title says lunch, not the "could be either" default.
        return recipe.mealTypes != nil || MealTypeRules.guess(recipe) != [.lunch, .dinner]
    }

    /// Meals cooked before, newest first, once each. Only full recipes (they have ingredients).
    static func favourites(from plan: [PlanEntry]) -> [Recipe] {
        var seen = Set<String>()
        return plan
            .filter { $0.cookedAt != nil }
            .sorted { ($0.cookedAt ?? $0.day) > ($1.cookedAt ?? $1.day) }
            .compactMap { entry -> Recipe? in
                guard let recipe = entry.recipe, !recipe.isOutline, !Leftovers.isLeftover(recipe),
                      seen.insert(key(recipe.title)).inserted else { return nil }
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

    /// Puts a few meals cooked before into the open days, dinners first. The rest stay open:
    /// those are for Claude.
    static func fill(_ days: [DraftDay], favourites: [Recipe], pantry: [PantryItem],
                     exclude: Set<String>, guide: WeekGuide = .init(),
                     now: Date = .now, calendar: Calendar = .current) -> [DraftDay] {
        var result = days.sorted { $0.id < $1.id }
        var taken = exclude.union(result.compactMap { $0.recipe.map { key($0.title) } })
        var ledger = result.compactMap(\.recipe).reduce(pantry) { consume($1, from: $0) }
        var used = result.filter { $0.reason == .liked || $0.reason == .favourite }.count
        var usedOther = result.filter { ($0.reason == .liked || $0.reason == .favourite) && $0.slot != .dinner }.count
        let tiers = [favourites.filter { $0.rating == .up }, favourites.filter { $0.rating != .up && $0.rating != .down }]

        let dinnersFirst = result.indices.filter { result[$0].slot == .dinner } + result.indices.filter { result[$0].slot != .dinner }
        for index in dinnersFirst where result[index].isOpen {
            let slot = result[index].slot
            guard used < maxFavourites, slot == .dinner || usedOther < maxOtherFavourites else { continue }
            for tier in tiers {
                let pool = tier.filter { !taken.contains(key($0.title)) && suits($0, slot) && !guide.avoids($0, pantry: pantry) }
                guard let best = best(in: pool, ledger: ledger, guide: guide, pantry: pantry,
                                      now: now, calendar: calendar) else { continue }
                result[index].recipe = best
                result[index].reason = best.rating == .up ? .liked : .favourite
                taken.insert(key(best.title))
                ledger = consume(best, from: ledger)
                used += 1
                if slot != .dinner { usedOther += 1 }
                break
            }
        }
        return result
    }

    /// Meals not yet in the draft, best first, for "Swap".
    static func alternatives(for target: DraftKey, in days: [DraftDay], favourites: [Recipe], ideas: [Recipe],
                             book: [Recipe] = [],
                             pantry: [PantryItem], exclude: Set<String>, guide: WeekGuide = .init(), limit: Int = 3,
                             now: Date = .now, calendar: Calendar = .current) -> [(recipe: Recipe, reason: DraftReason)] {
        let taken = exclude.union(days.compactMap { $0.recipe.map { key($0.title) } })
        let ledger = ledgerBefore(target, in: days, pantry: pantry)
        var seen = taken
        var result: [(recipe: Recipe, reason: DraftReason)] = []
        let reusable = favourites.filter { $0.rating != .down }
        for (recipes, reason) in [(reusable, DraftReason.favourite), (ideas, .usesStock), (book, .book)] {
            let pool = recipes.filter {
                suits($0, target.slot) && !guide.avoids($0, pantry: pantry) && seen.insert(key($0.title)).inserted
            }
            let ranked = pool.enumerated().sorted {
                let a = score($0.element, ledger: ledger, now: now, calendar: calendar) + guide.bonus($0.element, pantry: pantry)
                let b = score($1.element, ledger: ledger, now: now, calendar: calendar) + guide.bonus($1.element, pantry: pantry)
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
            open.leftoverOf = nil
            return open
        }
        return (reset, cleared)
    }

    /// What each day uses from stock and needs buying, with earlier days' use taken off first,
    /// so the same eggs aren't counted for two meals.
    static func stock(for days: [DraftDay], pantry: [PantryItem]) -> [DraftKey: DraftStock] {
        var ledger = pantry
        var result: [DraftKey: DraftStock] = [:]
        var seen = Set<UUID>()
        for day in days.sorted(by: { $0.id < $1.id }) where !day.removed {
            guard let recipe = day.recipe else { continue }
            // A repeat shares the first one's ingredients (LARD-83): the shopping list adds up the amounts.
            guard seen.insert(recipe.id).inserted else {
                result[day.id] = DraftStock(uses: [], buy: [])
                continue
            }
            result[day.id] = stockLine(recipe, ledger: ledger, pantry: pantry)
            ledger = consume(recipe, from: ledger)
        }
        return result
    }

    /// What the draft needs buying, each thing once, and which of them more than one meal uses.
    static func shop(for days: [DraftDay], pantry: [PantryItem]) -> (items: [String], shared: [String]) {
        let stock = stock(for: days, pantry: pantry)
        var order: [String] = []
        var names: [String: String] = [:]
        var counts: [String: Int] = [:]
        for day in days.sorted(by: { $0.id < $1.id }) where !day.removed {
            guard let recipe = day.recipe, let line = stock[day.id], !line.buy.isEmpty || !line.uses.isEmpty else { continue }
            // For a short idea, only what Claude said to buy: a pantry item two meals share isn't a purchase.
            let buy = recipe.isOutline ? (recipe.toBuy ?? []).map { $0.lowercased() } : line.buy
            for name in Set(buy).sorted() {
                let id = key(name)
                if names[id] == nil { names[id] = name; order.append(id) }
                counts[id, default: 0] += 1
            }
        }
        return (order.compactMap { names[$0] }, order.filter { counts[$0, default: 0] > 1 }.compactMap { names[$0] })
    }

    /// The pantry left after every meal in the draft, for the Claude call that fills the gaps.
    static func leftover(_ days: [DraftDay], pantry: [PantryItem]) -> [PantryItem] {
        days.filter { !$0.removed }
            .sorted { $0.id < $1.id }
            .compactMap(\.recipe)
            .reduce(pantry) { consume($1, from: $0) }
    }

    /// The pantry left before this meal, after the draft's earlier meals.
    static func ledgerBefore(_ target: DraftKey, in days: [DraftDay], pantry: [PantryItem]) -> [PantryItem] {
        days.filter { $0.id < target && !$0.removed }
            .sorted { $0.id < $1.id }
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

    private static func best(in pool: [Recipe], ledger: [PantryItem], guide: WeekGuide, pantry: [PantryItem],
                             now: Date, calendar: Calendar) -> Recipe? {
        pool.enumerated().max { a, b in
            let sa = score(a.element, ledger: ledger, now: now, calendar: calendar) + guide.bonus(a.element, pantry: pantry)
            let sb = score(b.element, ledger: ledger, now: now, calendar: calendar) + guide.bonus(b.element, pantry: pantry)
            return sa == sb ? a.offset > b.offset : sa < sb
        }?.element
    }
}

/// The choices before drafting, remembered between uses (UserDefaults on this phone).
struct WeekDraftOptions: Codable, Equatable, Sendable {
    enum Mode: String, Codable, Sendable { case fillGaps, replace }

    /// Which meals to plan (LARD-79).
    var slots: Set<MealSlot> = [.dinner]
    /// Meals left out on particular weekdays, e.g. weekday lunches: "2-lunch" (1 = Sunday … 7 = Saturday).
    var skipped: Set<String> = []
    var servings = 2
    var mode: Mode = .fillGaps
    /// The last guide used (LARD-79).
    var guide = WeekGuide()
    /// "Cook from what's in" (LARD-95): only as many meals as the food in covers, each needing
    /// at most a few things bought.
    var fromStock = false

    static let key = "weekDraftOptions"

    init() {}

    private enum CodingKeys: String, CodingKey { case slots, skipped, skippedWeekdays, servings, mode, guide, standing, fromStock }


    /// Options saved before LARD-79 had weekdays only, which were dinners.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        slots = try values.decodeIfPresent(Set<MealSlot>.self, forKey: .slots) ?? [.dinner]
        skipped = try values.decodeIfPresent(Set<String>.self, forKey: .skipped)
            ?? Set((try values.decodeIfPresent(Set<Int>.self, forKey: .skippedWeekdays) ?? []).map { "\($0)-dinner" })
        servings = try values.decodeIfPresent(Int.self, forKey: .servings) ?? 2
        mode = try values.decodeIfPresent(Mode.self, forKey: .mode) ?? .fillGaps
        // "Always start with these" went away when everything became remembered (LARD-84).
        let standing = try values.decodeIfPresent(WeekGuide.self, forKey: .standing) ?? WeekGuide()
        guide = (try values.decodeIfPresent(WeekGuide.self, forKey: .guide) ?? WeekGuide())
            .merging(standing).movingStylesToAnswers()
        fromStock = try values.decodeIfPresent(Bool.self, forKey: .fromStock) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(slots, forKey: .slots)
        try values.encode(skipped, forKey: .skipped)
        try values.encode(servings, forKey: .servings)
        try values.encode(mode, forKey: .mode)
        try values.encode(guide, forKey: .guide)
        try values.encode(fromStock, forKey: .fromStock)
    }

    static func load(_ defaults: UserDefaults = .standard) -> WeekDraftOptions {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(WeekDraftOptions.self, from: $0) } ?? .init()
    }

    func save(_ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }

    private static func skipKey(_ day: Date, _ slot: MealSlot, _ calendar: Calendar) -> String {
        "\(calendar.component(.weekday, from: day))-\(slot.rawValue)"
    }

    /// Whether this meal on this weekday is included (ignoring what's already planned).
    func includes(_ day: Date, _ slot: MealSlot, calendar: Calendar = .current) -> Bool {
        slots.contains(slot) && !skipped.contains(Self.skipKey(day, slot, calendar))
    }

    mutating func toggle(_ day: Date, _ slot: MealSlot, calendar: Calendar = .current) {
        let key = Self.skipKey(day, slot, calendar)
        if skipped.contains(key) { skipped.remove(key) } else { skipped.insert(key) }
    }

    /// The meals to draft: chosen meals on the days they're on, and, when filling gaps,
    /// only where nothing is planned yet.
    func keys(week: [Date], plan: [PlanEntry], calendar: Calendar = .current) -> [DraftKey] {
        week.flatMap { day in
            MealSlot.allCases.compactMap { slot -> DraftKey? in
                guard includes(day, slot, calendar: calendar) else { return nil }
                if mode == .fillGaps, Self.planned(plan, day, slot, calendar) != nil { return nil }
                return DraftKey(day: day, slot: slot)
            }
        }
    }

    static func planned(_ plan: [PlanEntry], _ day: Date, _ slot: MealSlot, _ calendar: Calendar) -> PlanEntry? {
        plan.first { $0.slot == slot && calendar.isDate($0.day, inSameDayAs: day) }
    }
}
