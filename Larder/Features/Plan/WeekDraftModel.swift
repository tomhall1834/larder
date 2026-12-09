import Foundation
import Observation

/// "Plan my week" (LARD-74, LARD-79): drafts the chosen meals of the week, lets the person change
/// any of them, and only writes them to the plan on Accept. Cancel, or closing the sheet, leaves
/// the plan exactly as it was.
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
    /// One per meal being planned, in eating order.
    private(set) var days: [DraftDay] = []
    private(set) var phase: Phase = .setup
    /// Shown under the draft: Claude couldn't fill some meals, or Accept failed.
    private(set) var message: String?

    private let service: any MealIdeasService
    private let defaults: UserDefaults
    private var context = Context()
    private var task: Task<Void, Never>?
    private var runID = UUID()
    /// Repeats and leftovers still waiting for the meal they come from.
    private var links: [PlannedMeal] = []
    /// On "Regenerate": the meals just cleared. New ideas with these titles are only used
    /// if nothing else comes back, so a regenerated meal changes when it can but isn't left empty.
    private var avoid: Set<String> = []
    private var fallback: [(recipe: Recipe, slot: MealSlot)] = []
    /// Cooking from what's in: titles known meals mustn't use when they fill what Claude left.
    private var knownExclude: Set<String> = []

    /// What the draft was made from.
    private struct Context {
        var pantry: [PantryItem] = []
        var favourites: [Recipe] = []
        /// Every meal cooked before, thumbs-down ones included, for "Pick a meal".
        var cookedBefore: [Recipe] = []
        var ideas: [Recipe] = []
        /// The recipe book (LARD-94), used for open meals before Claude.
        var book: [Recipe] = []
        /// Title keys that mustn't be drafted: cooked in the last 7 days, or planned elsewhere this week.
        var exclude: Set<String> = []
        /// The same, as titles, for Claude's "Already suggested" list.
        var excludeTitles: [String] = []
        /// Ideas Claude gave that weren't needed, offered as swaps.
        var spare: [Recipe] = []
        var guide = WeekGuide()
    }

    init(service: (any MealIdeasService)? = nil, defaults: UserDefaults = .standard) {
        self.service = service ?? (ClaudeFixtures.enabled("-LarderIdeasFixture")
            ? FixtureMealIdeasService(delay: .milliseconds(400)) : ClaudeMealIdeasService())
        self.defaults = defaults
        self.options = WeekDraftOptions.load(defaults)
    }

    var isDrafting: Bool { phase == .drafting }
    var stock: [DraftKey: DraftStock] {
        options.fromStock ? StockPlanner.stock(for: days, pantry: context.pantry, servings: options.servings)
            : WeekDrafter.stock(for: days, pantry: context.pantry)
    }
    var mealCount: Int { days.filter { !$0.removed && $0.recipe != nil }.count }

    /// Meals in the week that already have something planned and would be replaced.
    static func plannedCount(week: [Date], plan: [PlanEntry], options: WeekDraftOptions, calendar: Calendar = .current) -> Int {
        var replacing = options
        replacing.mode = .replace
        return replacing.keys(week: week, plan: plan, calendar: calendar)
            .filter { WeekDraftOptions.planned(plan, $0.day, $0.slot, calendar) != nil }.count
    }

    // MARK: Drafting

    /// Makes the draft: meals cooked before, then saved ideas, then Claude for the gaps,
    /// one call per meal type, at the same time.
    func start(week: [Date], plan: [PlanEntry], pantry: [PantryItem], savedIdeas: [Recipe], book: [Recipe] = [],
               now: Date = .now, calendar: Calendar = .current) {
        options.save(defaults)
        let chosen = options.keys(week: week, plan: plan, calendar: calendar)
        let chosenSet = Set(chosen)

        // Meals staying in the plan this week can't be drafted again.
        let staying = plan.compactMap { entry -> Recipe? in
            guard week.contains(where: { calendar.isDate($0, inSameDayAs: entry.day) }) else { return nil }
            let key = DraftKey(day: calendar.startOfDay(for: entry.day), slot: entry.slot)
            return chosenSet.contains(key) ? nil : entry.recipe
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
                          book: book.filter { !disliked.contains(WeekDrafter.key($0.title)) },
                          exclude: recent.union(disliked).union(staying.map { WeekDrafter.key($0.title) }),
                          excludeTitles: Array(Set(recentTitles + dislikedTitles + staying.map(\.title))),
                          guide: options.guide)
        days = chosen.map { DraftDay(day: $0.day, slot: $0.slot) }
        message = nil
        knownExclude = context.exclude
        // Cooking from what's in, Claude plans from the latest larder first; known meals only fill
        // what it leaves (LARD-103). Otherwise known meals go first, to save on Claude (LARD-94).
        if !options.fromStock { fillKnown(exclude: context.exclude, now: now, calendar: calendar) }
        askClaudeForGaps(avoiding: [])
    }

    /// Redoes every meal that isn't locked or removed, trying different ones.
    func regenerate(now: Date = .now, calendar: Calendar = .current) {
        let (reset, cleared) = WeekDrafter.clearUnlocked(days)
        days = reset
        message = nil
        // Try for different meals: the cleared ones are left out, and Claude is asked to avoid them too.
        var exclude = context.exclude
        exclude.formUnion(cleared)
        // Meals left free because the food ran out get another go.
        if options.fromStock {
            for index in days.indices where days[index].removed && days[index].recipe == nil { days[index].removed = false }
        }
        knownExclude = exclude
        if !options.fromStock { fillKnown(exclude: exclude, now: now, calendar: calendar) }
        avoid = cleared
        fallback = []
        askClaudeForGaps(avoiding: cleared)
    }

    /// Meals known already, before Claude: a few cooked before then the recipe book; or, cooking
    /// from what's in (LARD-95), whichever known meals the stock covers, counting amounts.
    private func fillKnown(exclude: Set<String>, now: Date, calendar: Calendar) {
        if options.fromStock {
            let candidates = context.favourites.map { (recipe: $0, reason: $0.rating == .up ? DraftReason.liked : .favourite) }
                + context.ideas.map { (recipe: $0, reason: DraftReason.usesStock) }
                + context.book.map { (recipe: $0, reason: DraftReason.book) }
            days = StockPlanner.fill(days, candidates: candidates, pantry: context.pantry, servings: options.servings,
                                     exclude: exclude, guide: context.guide, now: now, calendar: calendar)
            return
        }
        days = WeekDrafter.fill(days, favourites: context.favourites, pantry: context.pantry,
                                exclude: exclude, guide: context.guide, now: now, calendar: calendar)
        days = RecipeBook.fill(days, book: context.book, pantry: context.pantry, exclude: exclude,
                               guide: context.guide, now: now, calendar: calendar)
    }

    /// One Claude call plans every open meal together (LARD-83). Meals fill in as they stream in.
    private func askClaudeForGaps(avoiding extra: Set<String>) {
        task?.cancel()
        links = []
        let gaps = days.indices.filter { days[$0].isOpen }
        guard !gaps.isEmpty else { sync(); phase = .ready; return }
        // Only the stock the drafted meals haven't claimed (LARD-76), by amount when cooking from what's in.
        let leftover = options.fromStock
            ? StockPlanner.ledger(after: days, pantry: context.pantry, servings: options.servings)
            : WeekDrafter.leftover(days, pantry: context.pantry)
        if options.fromStock, !StockPlanner.enoughLeft(leftover) {
            for index in gaps { days[index].pending = true }
            finishDrafting()
            return
        }
        for index in gaps { days[index].pending = true }
        phase = .drafting

        let meals = days.filter { !$0.removed && ($0.pending || $0.recipe != nil) }.map { day in
            guard !day.pending, let recipe = day.recipe else { return WeekPlanRequest.Meal(key: day.id) }
            return WeekPlanRequest.Meal(key: day.id, chosen: recipe.title,
                                        buys: WeekDrafter.stockLine(recipe, ledger: context.pantry).buy)
        }
        let request = WeekPlanRequest(pantry: leftover.isEmpty ? context.pantry : leftover, servings: options.servings,
                                      meals: meals, alreadySuggested: context.excludeTitles + Array(extra),
                                      guide: context.guide, fromStock: options.fromStock)
        let service = service
        let id = UUID()
        runID = id
        task = Task {
            var failure: String?
            do throws(MealIdeasError) {
                try await service.week(for: request) { [weak self] meal in await self?.receive(meal, run: id) }
            } catch {
                failure = error.message
            }
            guard !Task.isCancelled, runID == id else { return }
            finishDrafting(error: failure)
        }
    }

    private func receive(_ meal: PlannedMeal, run: UUID) {
        guard run == runID else { return }
        switch meal {
        case .meal(let recipe, let slot, let key): place(recipe, slot: slot, key: key, run: run)
        case .same, .leftovers: links.append(meal)
        }
        resolveLinks()
    }

    /// Repeats and leftovers wait until the meal they come from has arrived.
    private func resolveLinks() {
        links.removeAll { link in
            switch link {
            case .leftovers(let lunch, let dinner):
                guard let index = days.firstIndex(where: { $0.id == lunch && $0.pending }),
                      Leftovers.canFollow(lunch: lunch, dinner: dinner, in: days),
                      let source = days.first(where: { $0.id == dinner })?.recipe else { return false }
                days[index].recipe = Leftovers.recipe(of: source, servings: options.servings)
                days[index].leftoverOf = dinner
                days[index].reason = .leftovers
                days[index].pending = false
                return true
            case .same(let key, let earlier):
                // Dinners aren't repeated.
                guard key.slot != .dinner, earlier.slot == key.slot,
                      let index = days.firstIndex(where: { $0.id == key && $0.pending }),
                      let source = days.first(where: { $0.id == earlier && !$0.removed }), source.leftoverOf == nil,
                      let recipe = source.recipe else { return false }
                days[index].recipe = recipe
                days[index].reason = .again
                days[index].pending = false
                return true
            case .meal:
                return true
            }
        }
    }

    /// Puts a new idea on its meal (or the next one of its slot waiting), unless it repeats something,
    /// isn't for that meal, or has something to avoid.
    private func place(_ idea: Recipe, slot: MealSlot, key target: DraftKey?, run: UUID) {
        guard run == runID else { return }
        let key = WeekDrafter.key(idea.title)
        let used = Set(days.compactMap { $0.recipe.map { WeekDrafter.key($0.title) } })
        guard !used.contains(key), !context.exclude.contains(key), WeekDrafter.suits(idea, slot),
              !context.guide.avoids(idea, pantry: context.pantry),
              !context.spare.contains(where: { WeekDrafter.key($0.title) == key }) else { return }
        // Cooking from what's in: only meals that use the stock and need a few things at most.
        if options.fromStock,
           !StockPlanner.suitable(idea, cover: StockPlanner.cover(idea, servings: options.servings,
                                                                  ledger: StockPlanner.ledger(after: days, pantry: context.pantry,
                                                                                              servings: options.servings))) { return }
        guard !avoid.contains(key) else {
            if !fallback.contains(where: { WeekDrafter.key($0.recipe.title) == key }) { fallback.append((idea, slot)) }
            return
        }
        if let index = days.firstIndex(where: { $0.pending && $0.recipe == nil && $0.slot == slot && (target == nil || $0.id == target) }) {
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
        for (idea, slot) in repeats { place(idea, slot: slot, key: nil, run: runID) }
        resolveLinks()
        links = []
        let unfilled = days.indices.filter { days[$0].pending }
        for index in unfilled { days[index].pending = false }
        let meals = "\(unfilled.count) meal\(unfilled.count == 1 ? "" : "s")"
        if options.fromStock, !unfilled.isEmpty {
            // Known meals the stock still covers fill what Claude didn't, offline too.
            fillKnown(exclude: knownExclude, now: .now, calendar: .current)
            let left = unfilled.filter { days[$0].recipe == nil }
            sync()
            if let error, !left.isEmpty {
                message = "Couldn't get ideas for \(left.count) meal\(left.count == 1 ? "" : "s"). \(error)"
            } else if !left.isEmpty {
                // The food ran out: those meals stay free rather than needing a big shop.
                for index in left { days[index].removed = true }
                message = StockPlanner.leftFreeText(covered: mealCount, free: left.count)
            }
            phase = .ready
            return
        }
        sync()
        if let error, !unfilled.isEmpty {
            message = "Couldn't get ideas for \(meals). \(error)"
        } else if !unfilled.isEmpty {
            message = "Nothing fitted \(meals). Pick a meal, or leave it empty."
        }
        phase = .ready
    }

    private func sync() { days = Leftovers.sync(days, servings: options.servings) }

    /// "Got it" on something a draft meal says to buy (LARD-97): it goes in the larder, and the
    /// draft counts it as in from now on.
    @discardableResult
    func gotIt(_ name: String, for key: DraftKey, store: HouseholdStore, now: Date = .now) -> PantryItem? {
        let recipe = days.first { $0.id == key }?.recipe
        let item = GotIt.pantryItem(name, recipe: recipe, servings: options.servings, now: now)
        do { try store.add(item) } catch { return nil }
        context.pantry.append(item)
        // Short ideas list what to buy by name; that one now uses the larder item instead.
        for index in days.indices where days[index].recipe?.id == recipe?.id {
            if let outline = days[index].recipe { days[index].recipe = GotIt.outline(outline, using: item, for: name) }
        }
        return item
    }

    /// The larder the draft was made from, plus anything added with "I've got this".
    var pantry: [PantryItem] { context.pantry }

    /// "Use … instead" (LARD-100): the meal uses a larder item in place of something to buy.
    func useInstead(_ name: String, item: PantryItem, for key: DraftKey) {
        guard let recipe = days.first(where: { $0.id == key })?.recipe else { return }
        let changed = GotIt.substitute(name, with: item, in: recipe)
        for index in days.indices where days[index].recipe?.id == recipe.id { days[index].recipe = changed }
    }

    /// The dinner is cooked double for a leftover lunch.
    func isCookedDouble(_ key: DraftKey) -> Bool { days.contains { $0.leftoverOf == key && !$0.removed } }

    /// What the whole draft needs buying.
    var shop: (items: [String], shared: [String]) { WeekDrafter.shop(for: days, pantry: context.pantry) }

    /// A tweak on the draft (LARD-84): remembers the answer and redoes the unlocked meals with it.
    func tweak(now: Date = .now, calendar: Calendar = .current, _ change: (inout WeekGuide) -> Void) {
        change(&options.guide)
        options.save(defaults)
        context.guide = options.guide
        regenerate(now: now, calendar: calendar)
    }

    /// Keeps the answers as they're given, so closing the sheet doesn't forget them.
    func remember() { options.save(defaults) }

    // MARK: Changing a meal

    func toggleLock(_ key: DraftKey) {
        update(key) { $0.locked.toggle() }
    }

    func remove(_ key: DraftKey) {
        update(key) { $0.removed = true; $0.locked = false }
        sync()
    }

    func restore(_ key: DraftKey) {
        update(key) { $0.removed = false }
        sync()
    }

    func choose(_ recipe: Recipe, reason: DraftReason, for key: DraftKey) {
        // Picking a dinner that's elsewhere in the draft moves it here instead of doubling it up.
        // Breakfasts and lunches can repeat.
        let title = WeekDrafter.key(recipe.title)
        for index in days.indices where key.slot == .dinner && days[index].id != key && days[index].slot == .dinner
            && days[index].recipe.map({ WeekDrafter.key($0.title) }) == title {
            days[index].recipe = nil
            days[index].reason = nil
            days[index].locked = false
        }
        update(key) {
            $0.recipe = recipe
            $0.reason = reason
            $0.removed = false
            $0.pending = false
            $0.leftoverOf = nil
        }
        sync()
    }

    /// Up to 3 meals to swap in, from what's already known. No Claude call.
    func alternatives(for key: DraftKey, limit: Int = 3, now: Date = .now) -> [(recipe: Recipe, reason: DraftReason)] {
        WeekDrafter.alternatives(for: key, in: days, favourites: context.favourites,
                                 ideas: context.ideas + context.spare, book: context.book, pantry: context.pantry,
                                 exclude: context.exclude, guide: context.guide, limit: limit, now: now)
    }

    /// Three new ideas from Claude for a swap, when nothing known is left, or for what the person
    /// typed (LARD-89). A typed request is their call, so the guide and meal rules don't filter it.
    func newAlternatives(for key: DraftKey, wish: String? = nil) async -> Result<[Recipe], MealIdeasError> {
        let taken = days.compactMap { $0.recipe?.title } + context.spare.map(\.title)
        let wish = wish?.trimmingCharacters(in: .whitespacesAndNewlines)
        let request = IdeasRequest(pantry: context.pantry, servings: options.servings, filters: [.useItUp],
                                   alreadySuggested: taken + context.excludeTitles, count: 3,
                                   meal: key.slot.mealType, guide: context.guide,
                                   wish: wish?.isEmpty == false ? wish : nil)
        do throws(MealIdeasError) {
            let result = try await service.ideas(for: request) { _ in }
            let fresh = result.ideas.filter { idea in
                let title = WeekDrafter.key(idea.title)
                let fits = request.wish != nil
                    || (WeekDrafter.suits(idea, key.slot) && !context.guide.avoids(idea, pantry: context.pantry))
                return fits && !context.exclude.contains(title)
                    && !days.contains { $0.recipe.map { WeekDrafter.key($0.title) } == title }
            }
            context.spare += fresh
            return .success(fresh)
        } catch {
            return .failure(error)
        }
    }

    /// Everything known that could go in a meal, for "Pick a meal". Meals for that slot first; others
    /// can still be picked by hand (pancakes for dinner is the person's call). Avoids are never shown.
    func pickable(for slot: MealSlot) -> [(recipe: Recipe, reason: DraftReason)] {
        var seen = Set<String>()
        let all = (context.cookedBefore.map { ($0, $0.rating == .up ? DraftReason.liked : DraftReason.favourite) }
                   + (context.ideas + context.spare).map { ($0, DraftReason.usesStock) })
            .filter { !context.guide.avoids($0.0, pantry: context.pantry) && seen.insert(WeekDrafter.key($0.0.title)).inserted }
            .map { (recipe: $0.0, reason: $0.1) }
        return all.filter { $0.recipe.fits(slot) } + all.filter { !$0.recipe.fits(slot) }
    }

    private func update(_ key: DraftKey, _ change: (inout DraftDay) -> Void) {
        guard let index = days.firstIndex(where: { $0.id == key }) else { return }
        change(&days[index])
    }

    // MARK: Accept and cancel

    /// Writes the draft to the plan, then builds the shopping list from it, covering every meal.
    /// Short ideas get their full recipe first (at the same time), so the list has every ingredient.
    /// If anything fails, nothing is written and the draft stays as it is.
    /// Returns how many things are on the shopping list for the plan.
    func accept(store: HouseholdStore,
                fullRecipe: @escaping @MainActor (Recipe, [PantryItem]) async throws(MealIdeasError) -> Recipe) async -> Int? {
        task?.cancel()
        phase = .accepting
        message = nil
        let pantry = context.pantry
        sync()
        // The servings each day is planned at: double for a dinner with leftovers (LARD-83).
        let servings = options.servings
        // Lunch is for one (Tommy, 09/12).
        let wanted = Dictionary(uniqueKeysWithValues: days.map { day in
            let base = MealServings.servings(for: day.slot, household: servings)
            return (day.id, isCookedDouble(day.id) ? servings * 2 : base)
        })
        // One fetch per meal, however many days repeat it.
        var asked = Set<UUID>()
        let fetches = days.filter { !$0.removed && $0.recipe?.isOutline == true && asked.insert($0.recipe!.id).inserted }.map { day in
            var outline = day.recipe!
            if let want = wanted[day.id], want > 0 { outline.servings = want }
            return (outline.id, outline.title, Task<Recipe, any Error> { [outline] in try await fullRecipe(outline, pantry) })
        }
        var failed: [String] = []
        for (id, title, fetch) in fetches {
            do {
                let recipe = try await fetch.value
                for index in days.indices where days[index].recipe?.id == id { days[index].recipe = recipe }
            } catch {
                failed.append(title)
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
                if let want = wanted[day.id], want > 0, recipe.servings != want {
                    // A new copy at these servings, so the meal as cooked before keeps its amounts.
                    recipe.ingredients = recipe.ingredients(forServings: want)
                    recipe.servings = want
                    recipe.id = UUID()
                }
                try store.addToPlan(recipe, on: day.day, slot: day.slot)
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
