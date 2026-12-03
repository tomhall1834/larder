import Foundation
import Observation

/// "Plan my week" (LARD-74): drafts the week, lets the person change it, and only writes it to the
/// plan on Accept. Cancel, or closing the sheet, leaves the plan exactly as it was.
@MainActor
@Observable
final class WeekDraftModel {
    enum Phase: Equatable {
        case setup
        case drafting
        case ready
        case accepting
    }

    var options: WeekDraftOptions
    private(set) var days: [DraftDay] = []
    private(set) var phase: Phase = .setup
    /// Shown under the draft: Claude couldn't fill some days, or Accept failed.
    private(set) var message: String?

    private let service: any MealIdeasService
    private let defaults: UserDefaults
    private var context = Context()
    private var task: Task<Void, Never>?
    private var runID = UUID()
    /// On "Regenerate": the meals just cleared. New ideas with these titles are only used
    /// if nothing else comes back, so a regenerated day changes when it can but isn't left empty.
    private var avoid: Set<String> = []
    private var fallback: [Recipe] = []

    /// What the draft was made from.
    private struct Context {
        var pantry: [PantryItem] = []
        var favourites: [Recipe] = []
        /// Every meal cooked before, thumbs-down ones included, for "Pick a meal".
        var cookedBefore: [Recipe] = []
        var ideas: [Recipe] = []
        /// Title keys that mustn't be drafted: cooked in the last 7 days, or planned elsewhere this week.
        var exclude: Set<String> = []
        /// The same, as titles, for Claude's "Already suggested" list.
        var excludeTitles: [String] = []
        /// Ideas Claude gave that weren't needed, offered as swaps.
        var spare: [Recipe] = []
    }

    init(service: (any MealIdeasService)? = nil, defaults: UserDefaults = .standard) {
        self.service = service ?? (ClaudeFixtures.enabled("-LarderIdeasFixture")
            ? FixtureMealIdeasService(delay: .milliseconds(400)) : ClaudeMealIdeasService())
        self.defaults = defaults
        self.options = WeekDraftOptions.load(defaults)
    }

    var isDrafting: Bool { phase == .drafting }
    var stock: [Date: DraftStock] { WeekDrafter.stock(for: days, pantry: context.pantry) }
    var mealCount: Int { days.filter { !$0.removed && $0.recipe != nil }.count }

    /// Days in the week that already have something planned and would be replaced.
    static func plannedCount(week: [Date], plan: [PlanEntry], slot: MealSlot, options: WeekDraftOptions) -> Int {
        let rows = WeekPlan.rows(plan, slot: slot, days: week)
        var replacing = options
        replacing.mode = .replace
        let chosen = Set(replacing.days(week: week, planned: rows))
        return zip(week, rows).filter { chosen.contains($0.0) && $0.1 != nil }.count
    }

    // MARK: Drafting

    /// Makes the draft: meals cooked before, then saved ideas, then one Claude call for the gaps.
    func start(week: [Date], plan: [PlanEntry], pantry: [PantryItem], savedIdeas: [Recipe],
               slot: MealSlot, now: Date = .now, calendar: Calendar = .current) {
        options.save(defaults)
        let rows = WeekPlan.rows(plan, slot: slot, days: week, calendar: calendar)
        let chosen = options.days(week: week, planned: rows, calendar: calendar)
        let chosenSet = Set(chosen)

        // Meals staying in the plan this week can't be drafted again.
        let staying = zip(week, rows).compactMap { day, entry -> Recipe? in
            chosenSet.contains(day) ? nil : entry?.recipe
        }
        let recent = WeekDrafter.recentlyCooked(plan, now: now, calendar: calendar)
        let recentTitles = plan.compactMap { entry -> String? in
            guard let title = entry.recipe?.title, recent.contains(WeekDrafter.key(title)) else { return nil }
            return title
        }
        // Thumbs-down meals are never drafted, and Claude is asked to avoid them too (LARD-75).
        let cookedBefore = WeekDrafter.favourites(from: plan)
        let disliked = WeekDrafter.disliked(plan)
        let dislikedTitles = WeekDrafter.dislikedTitles(plan)
        context = Context(pantry: pantry,
                          favourites: WeekDrafter.reusable(from: plan),
                          cookedBefore: cookedBefore,
                          ideas: savedIdeas.filter { !disliked.contains(WeekDrafter.key($0.title)) },
                          exclude: recent.union(disliked).union(staying.map { WeekDrafter.key($0.title) }),
                          excludeTitles: Array(Set(recentTitles + dislikedTitles + staying.map(\.title))))
        days = chosen.map { DraftDay(day: $0) }
        message = nil
        fillAndAsk(now: now, calendar: calendar)
    }

    /// Redoes every day that isn't locked or removed, trying different meals.
    func regenerate(now: Date = .now, calendar: Calendar = .current) {
        let (reset, cleared) = WeekDrafter.clearUnlocked(days)
        days = reset
        message = nil
        // Try for different meals: the cleared ones are left out, and Claude is asked to avoid them too.
        let before = context.exclude
        context.exclude.formUnion(cleared)
        days = WeekDrafter.fill(days, favourites: context.favourites, ideas: context.ideas + context.spare,
                                pantry: context.pantry, exclude: context.exclude, now: now, calendar: calendar)
        context.exclude = before
        avoid = cleared
        fallback = []
        askClaudeForGaps(avoiding: cleared)
    }

    private func fillAndAsk(now: Date, calendar: Calendar) {
        days = WeekDrafter.fill(days, favourites: context.favourites, ideas: context.ideas, pantry: context.pantry,
                                exclude: context.exclude, now: now, calendar: calendar)
        askClaudeForGaps(avoiding: [])
    }

    /// One Claude call for every open day. Days fill in as the ideas stream in.
    private func askClaudeForGaps(avoiding extra: Set<String>) {
        task?.cancel()
        let gaps = days.indices.filter { days[$0].isOpen }
        guard !gaps.isEmpty else { phase = .ready; return }
        for index in gaps { days[index].pending = true }
        phase = .drafting

        let taken = days.compactMap { $0.recipe?.title }
        // Only the stock the drafted days haven't claimed, and Claude spreads it over the week (LARD-76).
        let leftover = WeekDrafter.leftover(days, pantry: context.pantry)
        let request = IdeasRequest(pantry: leftover.isEmpty ? context.pantry : leftover,
                                   servings: options.servings, filters: [.useItUp],
                                   alreadySuggested: taken + context.excludeTitles + Array(extra), count: gaps.count,
                                   sharedWeek: true)
        let service = service
        let id = UUID()
        runID = id
        task = Task {
            do throws(MealIdeasError) {
                let result = try await service.ideas(for: request) { [weak self] idea in
                    await self?.place(idea, run: id)
                }
                guard !Task.isCancelled, runID == id else { return }
                for idea in result.ideas { place(idea, run: id) }
                finishDrafting()
            } catch {
                guard !Task.isCancelled, runID == id else { return }
                finishDrafting(error: error.message)
            }
        }
    }

    /// Puts a new idea on the next day waiting for one, unless it repeats something.
    private func place(_ idea: Recipe, run: UUID) {
        guard run == runID else { return }
        let key = WeekDrafter.key(idea.title)
        let used = Set(days.compactMap { $0.recipe.map { WeekDrafter.key($0.title) } })
        guard !used.contains(key), !context.exclude.contains(key),
              !context.spare.contains(where: { WeekDrafter.key($0.title) == key }) else { return }
        guard !avoid.contains(key) else {
            if !fallback.contains(where: { WeekDrafter.key($0.title) == key }) { fallback.append(idea) }
            return
        }
        if let index = days.firstIndex(where: { $0.pending && $0.recipe == nil }) {
            days[index].recipe = idea
            days[index].reason = .new
            days[index].pending = false
        } else {
            context.spare.append(idea)
        }
    }

    private func finishDrafting(error: String? = nil) {
        // Repeats of what was cleared, only where nothing new came back.
        let repeats = fallback
        avoid = []
        fallback = []
        for idea in repeats { place(idea, run: runID) }
        let unfilled = days.indices.filter { days[$0].pending }
        for index in unfilled { days[index].pending = false }
        if let error {
            message = "Couldn't get ideas for \(unfilled.count) day\(unfilled.count == 1 ? "" : "s"). \(error)"
        } else if !unfilled.isEmpty {
            message = "Nothing fitted \(unfilled.count) day\(unfilled.count == 1 ? "" : "s"). Pick a meal, or leave it empty."
        }
        phase = .ready
    }

    // MARK: Changing a day

    func toggleLock(_ day: Date) {
        update(day) { $0.locked.toggle() }
    }

    func remove(_ day: Date) {
        update(day) { $0.removed = true; $0.locked = false }
    }

    func restore(_ day: Date) {
        update(day) { $0.removed = false }
    }

    func choose(_ recipe: Recipe, reason: DraftReason, for day: Date) {
        // Picking a meal that's on another day moves it here instead of doubling it up.
        let key = WeekDrafter.key(recipe.title)
        for index in days.indices where days[index].day != day && days[index].recipe.map({ WeekDrafter.key($0.title) }) == key {
            days[index].recipe = nil
            days[index].reason = nil
            days[index].locked = false
        }
        update(day) {
            $0.recipe = recipe
            $0.reason = reason
            $0.removed = false
            $0.pending = false
        }
    }

    /// Up to 3 meals to swap in, from what's already known. No Claude call.
    func alternatives(for day: Date, now: Date = .now) -> [(recipe: Recipe, reason: DraftReason)] {
        WeekDrafter.alternatives(for: day, in: days, favourites: context.favourites,
                                 ideas: context.ideas + context.spare, pantry: context.pantry,
                                 exclude: context.exclude, now: now)
    }

    /// Three new ideas from Claude for a swap, when nothing known is left.
    func newAlternatives() async -> Result<[Recipe], MealIdeasError> {
        let taken = days.compactMap { $0.recipe?.title } + context.spare.map(\.title)
        let request = IdeasRequest(pantry: context.pantry, servings: options.servings, filters: [.useItUp],
                                   alreadySuggested: taken + context.excludeTitles, count: 3)
        do throws(MealIdeasError) {
            let result = try await service.ideas(for: request) { _ in }
            let fresh = result.ideas.filter { idea in
                let key = WeekDrafter.key(idea.title)
                return !context.exclude.contains(key) && !days.contains { $0.recipe.map { WeekDrafter.key($0.title) } == key }
            }
            context.spare += fresh
            return .success(fresh)
        } catch {
            return .failure(error)
        }
    }

    /// Everything known that could go on a day, for "Pick a meal".
    var pickable: [(recipe: Recipe, reason: DraftReason)] {
        var seen = Set<String>()
        return (context.cookedBefore.map { ($0, $0.rating == .up ? DraftReason.liked : DraftReason.favourite) }
                + (context.ideas + context.spare).map { ($0, DraftReason.usesStock) })
            .filter { seen.insert(WeekDrafter.key($0.0.title)).inserted }
            .map { (recipe: $0.0, reason: $0.1) }
    }

    private func update(_ day: Date, _ change: (inout DraftDay) -> Void) {
        guard let index = days.firstIndex(where: { $0.day == day }) else { return }
        change(&days[index])
    }

    // MARK: Accept and cancel

    /// Writes the draft to the plan, then builds the shopping list from it. Short ideas get their
    /// full recipe first (at the same time), so the list has every ingredient. If anything fails,
    /// nothing is written and the draft stays as it is.
    /// Returns how many things are on the shopping list for the plan.
    func accept(store: HouseholdStore, slot: MealSlot,
                fullRecipe: @escaping @MainActor (Recipe, [PantryItem]) async throws(MealIdeasError) -> Recipe) async -> Int? {
        task?.cancel()
        phase = .accepting
        message = nil
        let pantry = context.pantry
        let fetches = days.filter { !$0.removed && $0.recipe?.isOutline == true }.map { day in
            (day.day, Task<Recipe, any Error> { try await fullRecipe(day.recipe!, pantry) })
        }
        var failed: [String] = []
        for (day, fetch) in fetches {
            do {
                let recipe = try await fetch.value
                update(day) { $0.recipe = recipe }
            } catch {
                if let title = days.first(where: { $0.day == day })?.recipe?.title { failed.append(title) }
            }
        }
        guard failed.isEmpty else {
            message = "Couldn't get the recipe for \(failed.formatted(.list(type: .and))), so nothing was saved. Try again."
            phase = .ready
            return nil
        }

        do {
            for day in days where !day.removed {
                guard var recipe = day.recipe else { continue }
                if recipe.servings != options.servings, options.servings > 0 {
                    // A new copy at these servings, so the meal as cooked before keeps its amounts.
                    recipe.ingredients = recipe.ingredients(forServings: options.servings)
                    recipe.servings = options.servings
                    recipe.id = UUID()
                }
                try store.addToPlan(recipe, on: day.day, slot: slot)
            }
            try store.updateShoppingFromPlan()
        } catch {
            message = "The plan couldn't be saved. Please try again."
            phase = .ready
            return nil
        }
        options.save(defaults)
        return store.shopping.filter { $0.origin == .plan && !$0.isBought }.count
    }

    /// Drops the draft. The plan was never touched.
    func cancel() {
        task?.cancel()
        runID = UUID()
        days = []
        message = nil
        phase = .setup
    }
}
