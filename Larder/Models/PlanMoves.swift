import Foundation

/// One planned meal changing place (LARD-80).
struct PlanMove: Equatable, Sendable {
    var id: PlanEntry.ID
    var day: Date
    var slot: MealSlot
}

/// Something fresh a moved meal uses that goes off before the new day.
struct UseByWarning: Equatable, Sendable {
    var meal: String
    var item: String
    var useBy: Date
    var day: Date

    /// "Chicken thighs (use by Tue)".
    var itemText: String { "\(item.lowercased()) (use by \(useBy.formatted(Date.FormatStyle().weekday(.abbreviated))))" }

    /// One line per meal: "Creamy pasta on Wed: spinach (use by Fri), double cream (use by Sat)."
    static func summary(_ warnings: [UseByWarning]) -> [String] {
        var order: [String] = []
        var byMeal: [String: [UseByWarning]] = [:]
        for warning in warnings {
            if byMeal[warning.meal] == nil { order.append(warning.meal) }
            byMeal[warning.meal, default: []].append(warning)
        }
        return order.map { meal in
            let items = byMeal[meal] ?? []
            let day = items.first.map { $0.day.formatted(Date.FormatStyle().weekday(.abbreviated)) } ?? ""
            return "\(meal) on \(day): \(items.map(\.itemText).joined(separator: ", "))."
        }
    }
}

/// Moving meals around the week by day and slot, and the "Not cooked?" banner (LARD-80). Pure, so it's tested.
enum PlanMoves {
    /// The meal planned for a day and slot, if any.
    static func entry(_ entries: [PlanEntry], day: Date, slot: MealSlot, calendar: Calendar = .current) -> PlanEntry? {
        entries.first { $0.slot == slot && calendar.isDate($0.day, inSameDayAs: day) }
    }

    /// Moves `entry` to a day and slot. If something's there already, the two swap, so nothing is lost.
    /// A meal coming from a past day (a missed meal) doesn't push the one it lands on into the past:
    /// that one goes to the next free day for its slot instead. Returns nil when that's not possible
    /// (the rest of the week is full), and no moves when it's already there.
    static func moveTo(_ entry: PlanEntry, day: Date, slot: MealSlot, entries: [PlanEntry],
                       now: Date = .now, calendar: Calendar = .current) -> [PlanMove]? {
        let target = calendar.startOfDay(for: day)
        if entry.slot == slot && calendar.isDate(entry.day, inSameDayAs: target) { return [] }
        var moves = [PlanMove(id: entry.id, day: target, slot: slot)]
        guard let other = Self.entry(entries, day: target, slot: slot, calendar: calendar), other.id != entry.id else {
            return moves
        }
        let today = calendar.startOfDay(for: now)
        if entry.day >= today {
            moves.append(PlanMove(id: other.id, day: calendar.startOfDay(for: entry.day), slot: entry.slot))
            return moves
        }
        // From the past: the displaced meal goes to the next free day for its slot.
        let later = WeekPlan.days(from: now, calendar: calendar).filter { $0 > target }
        guard let free = later.first(where: { Self.entry(entries, day: $0, slot: slot, calendar: calendar) == nil }) else {
            return nil
        }
        moves.append(PlanMove(id: other.id, day: free, slot: slot))
        return moves
    }

    /// How many days back the banner looks.
    static let missedDays = 3

    /// Meals from the last few days that weren't marked cooked or logged, oldest first. Skipped days are left out.
    static func missed(_ entries: [PlanEntry], logged: [Date: [MealSlot: LoggedMeal]] = [:],
                       now: Date = .now, calendar: Calendar = .current) -> [PlanEntry] {
        let today = calendar.startOfDay(for: now)
        guard let start = calendar.date(byAdding: .day, value: -missedDays, to: today) else { return [] }
        return entries
            .filter { $0.recipe != nil && $0.cookedAt == nil && $0.day >= start && $0.day < today }
            .filter { logged[calendar.startOfDay(for: $0.day)]?[$0.slot] == nil }
            .sorted { ($0.day, $0.slot) < ($1.day, $1.slot) }
    }

    /// Fresh things the moved meals use that go off before their new day.
    static func useByWarnings(_ moves: [PlanMove], entries: [PlanEntry], pantry: [PantryItem],
                              calendar: Calendar = .current) -> [UseByWarning] {
        moves.flatMap { move -> [UseByWarning] in
            guard let entry = entries.first(where: { $0.id == move.id }), let recipe = entry.recipe else { return [] }
            let before = calendar.startOfDay(for: entry.day)
            // Only what the move makes go off: things already past on the old day were a problem anyway.
            return useByWarnings(recipe, slot: move.slot, cookingOn: move.day, pantry: pantry, calendar: calendar)
                .filter { calendar.startOfDay(for: $0.useBy) >= before }
        }
    }

    static func useByWarnings(_ recipe: Recipe, slot: MealSlot, cookingOn day: Date, pantry: [PantryItem],
                              calendar: Calendar = .current) -> [UseByWarning] {
        let newDay = calendar.startOfDay(for: day)
        var seen = Set<UUID>()
        return recipe.ingredients.compactMap { ingredient -> UseByWarning? in
            guard !ingredient.isStaple,
                  let item = RecipeMatching.match(ingredient, in: pantry),
                  let useBy = item.useBy, calendar.startOfDay(for: useBy) < newDay,
                  seen.insert(item.id).inserted
            else { return nil }
            return UseByWarning(meal: recipe.title, item: item.name, useBy: useBy, day: newDay)
        }
    }
}

extension MealSlot {
    /// An icon for a meal with no photo.
    var symbol: String {
        switch self {
        case .breakfast: "cup.and.saucer"
        case .lunch: "takeoutbag.and.cup.and.straw"
        case .dinner: "fork.knife"
        }
    }
}
