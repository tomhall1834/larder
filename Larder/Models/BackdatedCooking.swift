import Foundation

/// "Cooked it" on an earlier day (LARD-70): which days count, and the food log for that day.
/// Pure, so it's tested.
enum BackdatedCooking {
    /// How far back a meal can be marked cooked.
    static let daysBack = 14

    static func earliest(now: Date = .now, calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .day, value: -daysBack, to: calendar.startOfDay(for: now)) ?? now
    }

    /// The dates the picker allows: 14 days ago up to now. Never the future.
    static func allowedDates(now: Date = .now, calendar: Calendar = .current) -> ClosedRange<Date> {
        earliest(now: now, calendar: calendar)...now
    }

    static func isAllowed(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> Bool {
        allowedDates(now: now, calendar: calendar).contains(date)
    }

    /// Planned meals from the last 14 days for this slot, newest first. Skipped days are left out.
    static func earlier(_ plan: [PlanEntry], slot: MealSlot, now: Date = .now, calendar: Calendar = .current) -> [PlanEntry] {
        let start = earliest(now: now, calendar: calendar)
        let today = calendar.startOfDay(for: now)
        return plan
            .filter { $0.slot == slot && $0.recipe != nil && $0.day >= start && $0.day < today }
            .sorted { $0.day > $1.day }
    }

    /// When a cooked meal happened: breakfast at 08:00, lunch at 13:00 and dinner at 19:00 on that day,
    /// but never later than now.
    static func mealTime(on day: Date, slot: MealSlot, now: Date = .now, calendar: Calendar = .current) -> Date {
        let hour = slot.hour
        let time = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day
        return min(time, now)
    }

    /// What was eaten of the recipe in the food log, on that day. Nil if Claude gave no calories.
    /// The calorie target never changes for this; it's only a log entry.
    static func logEntry(for recipe: Recipe, slot: MealSlot, at date: Date, portions: Double = 1) -> FoodLogEntry? {
        guard let serving = recipe.nutritionPerServing, portions > 0 else { return nil }
        let eaten = serving * portions
        let entry = FoodLogEntry(name: String(recipe.title.prefix(80)), kcal: eaten.roundedKcal,
                                 proteinG: eaten.protein, carbsG: eaten.carbs, fatG: eaten.fat,
                                 meal: slot.mealType.rawValue,
                                 source: "Cooked it", loggedAt: date)
        entry.amount = portions == 1 ? "1 portion" : "\(portions.formatted()) portions"
        return entry
    }
}

/// What a "Cooked it" changed, kept on this phone for 14 days so it can be undone from the plan row:
/// the pantry items as they were, and any food log entry it made.
struct CookedRecord: Codable, Equatable, Identifiable {
    var id = UUID()
    var planEntry: UUID?
    var before: [PantryItem]
    var logHealthIDs: [String] = []
    var at: Date = .now
}

@MainActor
final class CookedRecords {
    static let shared = CookedRecords(file: try? FileManager.default
        .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        .appending(path: "cooked-records.json"))

    private let file: URL?
    private(set) var records: [CookedRecord]

    init(file: URL?) {
        self.file = file
        if let file, let data = try? Data(contentsOf: file),
           let saved = try? JSONDecoder().decode([CookedRecord].self, from: data) {
            records = saved
        } else {
            records = []
        }
    }

    func add(_ record: CookedRecord, now: Date = .now) {
        let cutoff = BackdatedCooking.earliest(now: now)
        records = records.filter { $0.at >= cutoff && $0.planEntry.map { $0 != record.planEntry } ?? true } + [record]
        persist()
    }

    func latest(forPlanEntry id: UUID) -> CookedRecord? {
        records.last { $0.planEntry == id }
    }

    func remove(_ id: CookedRecord.ID) {
        records.removeAll { $0.id == id }
        persist()
    }

    private func persist() {
        guard let file, let data = try? JSONEncoder().encode(records) else { return }
        try? data.write(to: file, options: .atomic)
    }
}
