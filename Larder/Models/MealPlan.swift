import Foundation

enum MealSlot: String, Codable, CaseIterable, Identifiable, Comparable, Sendable {
    // In the order they're eaten (LARD-79/80). Raw values are stored, so never rename them.
    case breakfast, lunch, dinner

    var id: Self { self }
    var title: String {
        switch self {
        case .breakfast: "Breakfasts"
        case .lunch: "Lunches"
        case .dinner: "Dinners"
        }
    }
    var singular: String { rawValue }
    var label: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    /// What a recipe must be good for to go in this slot.
    var mealType: MealType {
        switch self {
        case .breakfast: .breakfast
        case .lunch: .lunch
        case .dinner: .dinner
        }
    }
    /// The hour a meal in this slot is usually eaten, for back-dated "Cooked it".
    var hour: Int {
        switch self {
        case .breakfast: 8
        case .lunch: 13
        case .dinner: 19
        }
    }

    static func < (a: MealSlot, b: MealSlot) -> Bool {
        allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)!
    }
}

/// One planned meal: a recipe, or a skipped day ("Out / takeaway").
/// Stored as a `PlanEntryEntity` in the shared household store.
struct PlanEntry: Identifiable, Hashable, Sendable {
    var id = UUID()
    /// Start of the day it's planned for.
    var day: Date
    var slot: MealSlot = .dinner
    /// Nil means the day is skipped (eating out, takeaway).
    var recipe: Recipe?
    var note: String?
    var cookedAt: Date?

    var title: String { recipe?.title ?? (note?.isEmpty == false ? note! : "Out / takeaway") }
}

/// The rolling week the Plan tab shows. Pure, so it's tested.
enum WeekPlan {
    /// "Clear the week" (LARD-99): this week's meals not cooked yet. Cooked meals are a record and stay.
    static func clearable(_ plan: [PlanEntry], days: [Date], calendar: Calendar = .current) -> [PlanEntry] {
        plan.filter { entry in
            entry.cookedAt == nil && days.contains { calendar.isDate($0, inSameDayAs: entry.day) }
        }
    }

    static let length = 7

    /// Today and the next six days, each at start of day.
    static func days(from now: Date = .now, calendar: Calendar = .current) -> [Date] {
        let start = calendar.startOfDay(for: now)
        return (0..<length).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    /// One row per day: that day's entry for the slot, if any.
    static func rows(_ entries: [PlanEntry], slot: MealSlot, days: [Date],
                     calendar: Calendar = .current) -> [PlanEntry?] {
        days.map { day in
            entries.first { $0.slot == slot && calendar.isDate($0.day, inSameDayAs: day) }
        }
    }

    /// After dragging a row: the meals keep their new order and each takes the day of the row
    /// it landed on. Empty rows move too, so dragging a meal onto an empty day works.
    /// Returns the entries whose day changed, with their new day.
    static func move(_ rows: [PlanEntry?], days: [Date], fromOffsets source: IndexSet, toOffset destination: Int) -> [(id: PlanEntry.ID, day: Date)] {
        // Same result as SwiftUI's `move(fromOffsets:toOffset:)`, without importing SwiftUI here.
        let moving = source.filter { rows.indices.contains($0) }.map { rows[$0] }
        var reordered = rows.enumerated().filter { !source.contains($0.offset) }.map(\.element)
        let insertAt = destination - source.filter { $0 < destination }.count
        reordered.insert(contentsOf: moving, at: max(0, min(insertAt, reordered.count)))
        return zip(reordered, days).compactMap { entry, day in
            guard let entry, entry.day != day else { return nil }
            return (entry.id, day)
        }
    }

    /// "Move to Thursday": swaps with whatever is planned there, so nothing is lost.
    static func moveTo(_ entry: PlanEntry, day: Date, rows: [PlanEntry?], days: [Date],
                       calendar: Calendar = .current) -> [(id: PlanEntry.ID, day: Date)] {
        guard !calendar.isDate(entry.day, inSameDayAs: day) else { return [] }
        var moves: [(id: PlanEntry.ID, day: Date)] = [(entry.id, calendar.startOfDay(for: day))]
        if let index = days.firstIndex(where: { calendar.isDate($0, inSameDayAs: day) }),
           rows.indices.contains(index), let other = rows[index] {
            moves.append((other.id, entry.day))
        }
        return moves
    }

    /// The first day in the week with nothing planned for the slot.
    static func firstEmptyDay(_ entries: [PlanEntry], slot: MealSlot, days: [Date], calendar: Calendar = .current) -> Date? {
        zip(rows(entries, slot: slot, days: days, calendar: calendar), days).first { $0.0 == nil }?.1
    }

    /// "30 Nov – 6 Dec".
    static func rangeText(_ days: [Date]) -> String {
        guard let first = days.first, let last = days.last else { return "" }
        let style = Date.FormatStyle().day().month(.abbreviated)
        return "\(first.formatted(style)) – \(last.formatted(style))"
    }
}
