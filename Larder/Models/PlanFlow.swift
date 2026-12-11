import Foundation

// The new "Plan my week" (Tommy, 11/12): pick the days, how you cook each meal, say what you're
// after, choose from a list of ideas, then put them on days yourself or with "Plan for me".
// Pure, so it's tested.

/// How a meal type is cooked across the plan.
enum CookStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case individual, prep, mix

    var id: Self { self }

    var title: String {
        switch self {
        case .individual: "Individual meals"
        case .prep: "Meal prep"
        case .mix: "Mix"
        }
    }

    var detail: String {
        switch self {
        case .individual: "Cook each one fresh."
        case .prep: "Cook a batch and eat it over a few days."
        case .mix: "Some of each."
        }
    }
}

/// The first choices: when, how long, which meals, how they're cooked, and what you're after.
struct PlanSetup: Codable, Equatable, Sendable {
    static let maxDays = 14
    static let key = "planSetup"

    /// Not remembered: it starts today each time.
    var start: Date = Calendar.current.startOfDay(for: .now)
    var length = 7
    var slots: Set<MealSlot> = [.dinner]
    var styles: [MealSlot: CookStyle] = [:]
    /// A mix only: how many meal-prep batches. Missing means Claude decides.
    var prepBatches: [MealSlot: Int] = [:]
    var servings = 2
    var guide = WeekGuide()

    init() {}

    private enum CodingKeys: String, CodingKey { case length, slots, styles, prepBatches, servings, guide }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        length = min(max(try values.decodeIfPresent(Int.self, forKey: .length) ?? 7, 1), Self.maxDays)
        slots = try values.decodeIfPresent(Set<MealSlot>.self, forKey: .slots) ?? [.dinner]
        styles = try values.decodeIfPresent([MealSlot: CookStyle].self, forKey: .styles) ?? [:]
        prepBatches = try values.decodeIfPresent([MealSlot: Int].self, forKey: .prepBatches) ?? [:]
        servings = try values.decodeIfPresent(Int.self, forKey: .servings) ?? 2
        guide = try values.decodeIfPresent(WeekGuide.self, forKey: .guide) ?? WeekGuide()
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(length, forKey: .length)
        try values.encode(slots, forKey: .slots)
        try values.encode(styles, forKey: .styles)
        try values.encode(prepBatches, forKey: .prepBatches)
        try values.encode(servings, forKey: .servings)
        try values.encode(guide, forKey: .guide)
    }

    /// Last time's answers. The first time, what the old planner remembered.
    static func load(_ defaults: UserDefaults = .standard) -> PlanSetup {
        if let data = defaults.data(forKey: key), let setup = try? JSONDecoder().decode(PlanSetup.self, from: data) {
            return setup
        }
        let old = WeekDraftOptions.load(defaults)
        var setup = PlanSetup()
        setup.slots = old.slots.isEmpty ? [.dinner] : old.slots
        setup.servings = old.servings
        setup.guide = old.guide
        return setup
    }

    func save(_ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }

    func style(_ slot: MealSlot) -> CookStyle { styles[slot] ?? .individual }

    var chosenSlots: [MealSlot] { MealSlot.allCases.filter(slots.contains) }

    func days(calendar: Calendar = .current) -> [Date] {
        let first = calendar.startOfDay(for: start)
        return (0..<min(max(length, 1), Self.maxDays)).compactMap { calendar.date(byAdding: .day, value: $0, to: first) }
    }

    /// Every chosen meal in the plan's days, in eating order.
    func keys(calendar: Calendar = .current) -> [DraftKey] {
        days(calendar: calendar).flatMap { day in chosenSlots.map { DraftKey(day: day, slot: $0) } }
    }

    /// The meals with nothing planned yet: what the ideas are for, and what "Plan for me" fills.
    func open(plan: [PlanEntry], calendar: Calendar = .current) -> [DraftKey] {
        keys(calendar: calendar).filter { WeekDraftOptions.planned(plan, $0.day, $0.slot, calendar) == nil }
    }

    /// "Mon 14 – Sun 20 Dec".
    func rangeText(calendar: Calendar = .current) -> String {
        let all = days(calendar: calendar)
        guard let first = all.first, let last = all.last else { return "" }
        let style = Date.FormatStyle.dateTime.weekday(.abbreviated).day().month(.abbreviated)
        return first == last ? first.formatted(style) : first.formatted(style) + " – " + last.formatted(style)
    }
}

/// How many ideas to ask for (Tommy, 11/12: about one and a half times what's needed, so some can go).
enum PlanIdeaCount {
    /// Meals one meal-prep batch covers on average, the cook included.
    static let portionsPerBatch = 3
    static let maxPerMeal = 12

    /// Different meals needed to fill `slots` meals cooked this way.
    static func meals(slots: Int, style: CookStyle, prepBatches: Int? = nil) -> Int {
        guard slots > 0 else { return 0 }
        switch style {
        case .individual: return slots
        case .prep: return Int((Double(slots) / Double(portionsPerBatch)).rounded(.up))
        case .mix:
            if let batches = prepBatches {
                let batches = min(max(batches, 0), slots)
                return batches + max(0, slots - batches * portionsPerBatch)
            }
            return Int((Double(slots) * 2 / 3).rounded(.up))
        }
    }

    static func toAsk(meals: Int) -> Int {
        guard meals > 0 else { return 0 }
        return min(max(Int((Double(meals) * 1.5).rounded(.up)), 2), maxPerMeal)
    }
}

/// One idea in the list, not on a day yet.
struct PlanIdea: Identifiable, Hashable, Sendable {
    enum Source: Hashable, Sendable { case claude, yours }

    var recipe: Recipe
    var slot: MealSlot
    /// Cooked as a batch and eaten over several meals.
    var prep = false
    /// Single portions one batch makes (Tommy, 11/12: "if there are 5 portions I can assign them
    /// to lunches"). A dinner takes one per person, a lunch one. 1 for individual meals.
    var portions = 1
    var kept = true
    var source: Source = .claude

    var id: UUID { recipe.id }

    static let maxPortions = 12
}

/// A meal on the board: which idea, and whether it's eaten from an earlier cook of it
/// (leftovers, or a meal-prep portion) rather than cooked again.
struct Placement: Hashable, Sendable {
    var idea: UUID
    var fromEarlier = false
}

/// What goes in the plan for one meal on the board.
struct BoardMeal: Equatable, Sendable {
    var key: DraftKey
    var idea: UUID
    /// The meal it's cooked at, or nil if it's cooked here.
    var cookedAt: DraftKey?
    /// Servings to cook: this meal's, plus every later meal eaten from it.
    var servings: Int
    /// Days since it was cooked, for meals eaten from an earlier cook.
    var daysLater = 0
}

/// The ideas on days (Tommy, 11/12). Drag them on yourself, or "Plan for me".
struct PlanBoard: Equatable, Sendable {
    var placements: [DraftKey: Placement] = [:]
    /// Meals left empty on purpose: "Plan for me" leaves them alone.
    var skipped: Set<DraftKey> = []

    /// Cooked food keeps this long in the fridge (FSA: eat leftovers within 2 days). Later
    /// portions are frozen on the day it's cooked.
    static let fridgeDays = 2

    /// Puts an idea on a meal. A meal-prep idea already on an earlier meal is eaten from that batch.
    mutating func place(_ idea: PlanIdea, on key: DraftKey) {
        skipped.remove(key)
        let earlier = placements.contains { $0.value.idea == idea.id && $0.key < key }
        placements[key] = Placement(idea: idea.id, fromEarlier: idea.prep && earlier)
        tidy()
    }

    mutating func remove(_ key: DraftKey) {
        placements[key] = nil
        tidy()
    }

    /// Moves a meal to another one, swapping with whatever was there. A meal eaten from a batch
    /// stays eaten from it.
    mutating func move(from: DraftKey, to: DraftKey) {
        guard from != to, let moving = placements[from] else { return }
        let other = placements[to]
        let current = placements
        let oneCook = { (idea: UUID) in current.values.filter { $0.idea == idea && !$0.fromEarlier }.count == 1 }
        let movingStays = moving.fromEarlier || oneCook(moving.idea)
        let otherStays = other.map { $0.fromEarlier || oneCook($0.idea) } ?? false
        placements[from] = other.map { Placement(idea: $0.idea, fromEarlier: otherStays) }
        if other == nil { skipped.remove(from) }
        skipped.remove(to)
        placements[to] = Placement(idea: moving.idea, fromEarlier: movingStays)
        tidy()
    }

    /// Portions of a meal-prep batch not on a meal yet: its latest cook's portions less what's eaten
    /// from it. Nil if it isn't on the board.
    func portionsLeft(_ idea: PlanIdea, household: Int) -> Int? {
        guard idea.prep, let cook = meals(household: household).last(where: { $0.idea == idea.id && $0.cookedAt == nil }) else { return nil }
        return idea.portions - cook.servings
    }

    /// Puts a batch's spare portions on these meals, in order, while there are enough left.
    mutating func fillRest(_ idea: PlanIdea, into keys: [DraftKey], household: Int) {
        for key in keys.sorted() where placements[key] == nil && !skipped.contains(key) {
            guard let cook = placements.filter({ $0.value.idea == idea.id && !$0.value.fromEarlier }).map(\.key).max(),
                  cook < key, let left = portionsLeft(idea, household: household),
                  left >= MealServings.servings(for: key.slot, household: household) else { continue }
            placements[key] = Placement(idea: idea.id, fromEarlier: true)
        }
    }

    mutating func skip(_ key: DraftKey) {
        placements[key] = nil
        skipped.insert(key)
        tidy()
    }

    mutating func unskip(_ key: DraftKey) { skipped.remove(key) }

    /// Only once the same idea is on an earlier meal.
    func canEatFromEarlier(_ key: DraftKey) -> Bool {
        guard let idea = placements[key]?.idea else { return false }
        return placements.contains { $0.value.idea == idea && $0.key < key }
    }

    mutating func setFromEarlier(_ key: DraftKey, _ value: Bool) {
        guard placements[key] != nil, !value || canEatFromEarlier(key) else { return }
        placements[key]?.fromEarlier = value
    }

    /// The next day's lunch, for "Leftovers for tomorrow's lunch".
    static func nextLunch(after key: DraftKey, calendar: Calendar = .current) -> DraftKey? {
        guard key.slot == .dinner, let next = calendar.date(byAdding: .day, value: 1, to: key.day) else { return nil }
        return DraftKey(day: calendar.startOfDay(for: next), slot: .lunch)
    }

    /// Cooks the dinner double, and the next day's lunch is the leftovers.
    mutating func leftovers(from dinner: DraftKey, into lunch: DraftKey) {
        guard let idea = placements[dinner]?.idea, dinner < lunch else { return }
        skipped.remove(lunch)
        placements[lunch] = Placement(idea: idea, fromEarlier: true)
        tidy()
    }

    /// How many meals an idea is on.
    func uses(_ idea: UUID) -> Int { placements.values.filter { $0.idea == idea }.count }

    /// Ideas that are no longer in the list come off, and an idea's first meal is always where it's cooked.
    mutating func tidy(keeping ideas: Set<UUID>? = nil) {
        if let ideas { placements = placements.filter { ideas.contains($0.value.idea) } }
        var seen = Set<UUID>()
        for key in placements.keys.sorted() {
            guard let placement = placements[key] else { continue }
            if seen.insert(placement.idea).inserted, placement.fromEarlier { placements[key]?.fromEarlier = false }
        }
    }

    /// Every meal on the board, with what's cooked where and for how many.
    func meals(household: Int, calendar: Calendar = .current) -> [BoardMeal] {
        var result: [BoardMeal] = []
        var cookIndex: [UUID: Int] = [:]
        for key in placements.keys.sorted() {
            guard let placement = placements[key] else { continue }
            let own = MealServings.servings(for: key.slot, household: household)
            if placement.fromEarlier, let index = cookIndex[placement.idea] {
                let cook = result[index].key
                result[index].servings += own
                let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: cook.day),
                                                   to: calendar.startOfDay(for: key.day)).day ?? 0
                result.append(BoardMeal(key: key, idea: placement.idea, cookedAt: cook, servings: own, daysLater: days))
            } else {
                cookIndex[placement.idea] = result.count
                result.append(BoardMeal(key: key, idea: placement.idea, cookedAt: nil, servings: own))
            }
        }
        return result
    }
}

/// "Plan for me" without Claude: used offline, in previews, and when Claude's answer is no good.
/// Meal-prep batches take a run of meals, individual ideas one each, and a lunch still empty after
/// a dinner is that dinner's leftovers.
enum PlanArranger {
    static func arrange(_ board: PlanBoard, ideas: [PlanIdea], open: [DraftKey], household: Int = 2,
                        calendar: Calendar = .current) -> PlanBoard {
        var board = board
        let kept = ideas.filter(\.kept)
        let free = open.filter { board.placements[$0] == nil && !board.skipped.contains($0) }
        // Dinners first, so lunches can be their leftovers.
        for slot in [MealSlot.dinner, .lunch, .breakfast] {
            var keys = free.filter { $0.slot == slot }.sorted()
            let unused = kept.filter { $0.slot == slot && board.uses($0.id) == 0 }
            for idea in unused.filter(\.prep) {
                guard !keys.isEmpty else { break }
                // A run of meals while the batch's portions last.
                board.place(idea, on: keys.removeFirst())
                while let next = keys.first, (board.portionsLeft(idea, household: household) ?? 0) >= MealServings.servings(for: slot, household: household) {
                    board.place(idea, on: next)
                    keys.removeFirst()
                }
            }
            for idea in unused.filter({ !$0.prep }) {
                guard !keys.isEmpty else { break }
                board.place(idea, on: keys.removeFirst())
            }
            // Spare portions of a batch cooked in the days before go on lunches.
            if slot == .lunch {
                for idea in kept.filter(\.prep) {
                    guard let cook = board.placements.filter({ $0.value.idea == idea.id && !$0.value.fromEarlier }).map(\.key).max() else { continue }
                    let soon = keys.filter { $0 > cook && (calendar.dateComponents([.day], from: cook.day, to: $0.day).day ?? 99) <= 3 }
                    board.fillRest(idea, into: soon, household: household)
                    keys.removeAll { board.placements[$0] != nil }
                }
            }
            for key in keys where slot == .lunch {
                if let dinner = leftoverDinner(before: key, in: board, ideas: kept, calendar: calendar) {
                    board.leftovers(from: dinner, into: key)
                }
            }
        }
        return board
    }

    /// The previous day's dinner, if it's cooked there (not itself leftovers) and no lunch eats from it yet.
    private static func leftoverDinner(before lunch: DraftKey, in board: PlanBoard, ideas: [PlanIdea], calendar: Calendar) -> DraftKey? {
        guard let previous = calendar.date(byAdding: .day, value: -1, to: lunch.day) else { return nil }
        let dinner = DraftKey(day: calendar.startOfDay(for: previous), slot: .dinner)
        guard let placement = board.placements[dinner], !placement.fromEarlier,
              ideas.first(where: { $0.id == placement.idea })?.prep == false,
              !board.placements.contains(where: { $0.key.slot == .lunch && $0.value.idea == placement.idea })
        else { return nil }
        return dinner
    }
}
