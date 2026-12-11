import Foundation
import Observation

/// "Plan my week", redesigned (Tommy, 11/12): when and how long, how each meal is cooked, what
/// you're after, a list of ideas to keep or drop, then a board to put them on days, by hand or
/// with "Plan for me". Nothing is written to the plan until Save.
@MainActor
@Observable
final class PlanFlowModel {
    enum Step: Int, CaseIterable, Comparable {
        case when, cooking, request, ideas, board

        static func < (a: Step, b: Step) -> Bool { a.rawValue < b.rawValue }

        var title: String {
            switch self {
            case .when: "When?"
            case .cooking: "How do you want to cook?"
            case .request: "What are you after?"
            case .ideas: "Pick your ideas"
            case .board: "Put them on days"
            }
        }
    }

    var step: Step = .when
    var setup: PlanSetup
    private(set) var ideas: [PlanIdea] = []
    var board = PlanBoard()
    private(set) var loadingIdeas = false
    private(set) var loadingMore: MealSlot?
    private(set) var arranging = false
    private(set) var saving = false
    var message: String?

    private let service: any PlanIdeasService
    private let defaults: UserDefaults
    /// The setup the ideas were made for: going back and changing it asks again.
    private var ideasFor: PlanSetup?
    private var notLiked: [String] = []
    private var recent: [String] = []

    init(service: (any PlanIdeasService)? = nil, defaults: UserDefaults = .standard) {
        self.service = service ?? (ClaudeFixtures.enabled("-LarderIdeasFixture")
            ? FixturePlanIdeasService() : ClaudePlanIdeasService())
        self.defaults = defaults
        self.setup = PlanSetup.load(defaults)
    }

    /// Keeps the answers as they're given, so closing the sheet doesn't forget them.
    func remember() { setup.save(defaults) }

    var kept: [PlanIdea] { ideas.filter(\.kept) }

    func ideas(for slot: MealSlot) -> [PlanIdea] { ideas.filter { $0.slot == slot } }

    func idea(_ id: UUID) -> PlanIdea? { ideas.first { $0.id == id } }

    /// Meals of this kind with nothing planned yet.
    func openCount(_ slot: MealSlot, plan: [PlanEntry]) -> Int {
        setup.open(plan: plan).filter { $0.slot == slot }.count
    }

    /// Roughly how many different meals the plan needs, for "You'll need about 5".
    func needed(_ slot: MealSlot, plan: [PlanEntry]) -> Int {
        PlanIdeaCount.meals(slots: openCount(slot, plan: plan), style: setup.style(slot), prepBatches: setup.prepBatches[slot])
    }

    func go(to step: Step) {
        remember()
        self.step = step
    }

    // MARK: Ideas

    /// Asks Claude for the list, unless it was already made for these answers.
    func loadIdeas(pantry: [PantryItem], plan: [PlanEntry], now: Date = .now, calendar: Calendar = .current) async {
        remember()
        guard ideasFor != setup || ideas.isEmpty else { return }
        loadingIdeas = true
        message = nil
        defer { loadingIdeas = false }
        notLiked = WeekDrafter.dislikedTitles(plan)
        let cooked = WeekDrafter.recentlyCooked(plan, now: now, calendar: calendar)
        recent = Array(Set(plan.compactMap { entry -> String? in
            guard let title = entry.recipe?.title, cooked.contains(WeekDrafter.key(title)) else { return nil }
            return title
        }))
        let meals = setup.chosenSlots.map { slot -> PlanIdeasRequest.Meal in
            let open = openCount(slot, plan: plan)
            return PlanIdeasRequest.Meal(slot: slot, count: open, style: setup.style(slot), prepBatches: setup.prepBatches[slot],
                                         ideas: PlanIdeaCount.toAsk(meals: needed(slot, plan: plan)))
        }
        guard meals.contains(where: { $0.ideas > 0 }) else {
            message = "Every meal in these days is already planned. Go back to change the days or meals."
            return
        }
        // Your own picks stay when the list is made again.
        let yours = ideas.filter { $0.source == .yours }
        let request = PlanIdeasRequest(pantry: pantry, days: setup.days(calendar: calendar), servings: setup.servings,
                                       meals: meals, guide: setup.guide, alreadySuggested: recent, notLiked: notLiked)
        do throws(MealIdeasError) {
            let fresh = try await service.ideas(for: request)
            ideas = yours + fresh
            ideasFor = setup
            board.tidy(keeping: Set(ideas.map(\.id)))
            if fresh.isEmpty { message = "Claude didn't come back with any ideas. Try again, or add your own." }
        } catch {
            message = error.message
        }
    }

    /// Three more for one kind of meal, optionally for something in particular.
    func moreIdeas(for slot: MealSlot, wish: String? = nil, pantry: [PantryItem]) async {
        guard loadingMore == nil else { return }
        loadingMore = slot
        message = nil
        defer { loadingMore = nil }
        let meal = PlanIdeasRequest.Meal(slot: slot, count: max(1, setup.open(plan: []).filter { $0.slot == slot }.count),
                                         style: setup.style(slot), prepBatches: nil, ideas: 3)
        let request = PlanIdeasRequest(pantry: pantry, days: setup.days(), servings: setup.servings, meals: [meal],
                                       guide: setup.guide, wish: wish,
                                       alreadySuggested: recent + ideas.map(\.recipe.title), notLiked: notLiked)
        do throws(MealIdeasError) {
            let fresh = try await service.ideas(for: request)
            ideas += fresh
            if fresh.isEmpty { message = "No new \(slot.singular) ideas came back. Try asking for something in particular." }
        } catch {
            message = error.message
        }
    }

    func toggleKeep(_ id: UUID) {
        guard let index = ideas.firstIndex(where: { $0.id == id }) else { return }
        ideas[index].kept.toggle()
        if !ideas[index].kept { board.tidy(keeping: Set(kept.map(\.id))) }
    }

    /// A meal you've cooked before or from the recipe book, added to the list.
    func addOwn(_ recipe: Recipe, slot: MealSlot) {
        guard !ideas.contains(where: { WeekDrafter.key($0.recipe.title) == WeekDrafter.key(recipe.title) && $0.slot == slot }) else { return }
        var copy = recipe
        copy.id = UUID()
        ideas.insert(PlanIdea(recipe: copy, slot: slot, source: .yours), at: 0)
    }

    /// Switches a kept idea between cooked fresh and a meal-prep batch.
    func setPrep(_ id: UUID, portions: Int?) {
        guard let index = ideas.firstIndex(where: { $0.id == id }) else { return }
        if let portions {
            ideas[index].prep = true
            ideas[index].portions = min(max(portions, 2), PlanIdea.maxPortions)
        } else {
            ideas[index].prep = false
            ideas[index].portions = 1
        }
    }

    // MARK: Board

    func place(_ id: UUID, on key: DraftKey) {
        guard let idea = idea(id) else { return }
        board.place(idea, on: key)
    }

    /// Claude fills the empty meals from the kept ideas. If it can't, the simple version does.
    func planForMe(plan: [PlanEntry]) async {
        guard !arranging else { return }
        arranging = true
        message = nil
        defer { arranging = false }
        let keys = setup.keys()
        var planned: [DraftKey: String] = [:]
        for key in keys {
            if let entry = WeekDraftOptions.planned(plan, key.day, key.slot, .current) { planned[key] = entry.title }
        }
        let request = PlanArrangeRequest(keys: keys, planned: planned, board: board, ideas: kept, note: setup.guide.note,
                                         servings: setup.servings)
        do throws(MealIdeasError) {
            board = try await service.arrange(request)
        } catch {
            board = PlanArranger.arrange(board, ideas: kept, open: keys.filter { planned[$0] == nil }, household: setup.servings)
            message = "Claude couldn't plan it (\(error.message)), so it's filled in order. Move anything you like."
        }
    }

    var mealCount: Int { board.placements.count }

    // MARK: Save

    /// Writes the board to the plan, then builds the shopping list. Short ideas get their full
    /// recipe first, cooked for every meal eaten from them. If anything fails, nothing is written.
    /// Returns how many things are on the shopping list for the plan.
    func save(store: HouseholdStore, pantry: [PantryItem],
              fullRecipe: @escaping @MainActor (Recipe, [PantryItem]) async throws(MealIdeasError) -> Recipe) async -> Int? {
        guard !saving else { return nil }
        saving = true
        message = nil
        defer { saving = false }
        let meals = board.meals(household: setup.servings)
        let cooks = meals.filter { $0.cookedAt == nil }
        // One fetch per idea, at its first cook's servings (a batch's, for meal prep).
        var fetched: [UUID: Recipe] = [:]
        var tasks: [(UUID, String, Task<Recipe, any Error>)] = []
        for cook in cooks where fetched[cook.idea] == nil && !tasks.contains(where: { $0.0 == cook.idea }) {
            guard let idea = idea(cook.idea) else { continue }
            guard idea.recipe.isOutline else { fetched[idea.id] = idea.recipe; continue }
            var outline = idea.recipe
            outline.servings = idea.prep ? max(idea.portions, cook.servings) : cook.servings
            tasks.append((idea.id, outline.title, Task { [outline] in try await fullRecipe(outline, pantry) }))
        }
        var failed: [String] = []
        for (id, title, task) in tasks {
            do { fetched[id] = try await task.value } catch { failed.append(title) }
        }
        guard failed.isEmpty else {
            message = "Couldn't get the recipe for \(failed.formatted(.list(type: .and))), so nothing was saved. Try again."
            return nil
        }
        var cooked: [DraftKey: Recipe] = [:]
        // Meal prep (Tommy, 11/12): the batch goes in Prep & bake on the day it's made, and every
        // meal from it, the first included, is a portion from it with nothing more to buy.
        var batchAt: [DraftKey: StorageLocation] = [:]
        var usedIDs = Set<UUID>()
        do {
            for meal in meals {
                guard let idea = idea(meal.idea), let base = fetched[meal.idea] else { continue }
                if let cookKey = meal.cookedAt, let source = cooked[cookKey] {
                    let leftovers = Leftovers.recipe(of: source, servings: meal.servings, slot: meal.key.slot, prep: idea.prep,
                                                     daysLater: meal.daysLater, cookedOn: cookKey.day, batch: batchAt[cookKey])
                    try store.addToPlan(leftovers, on: meal.key.day, slot: meal.key.slot)
                    continue
                }
                var recipe = base
                let servings = idea.prep ? max(idea.portions, meal.servings) : meal.servings
                if recipe.servings != servings {
                    recipe.ingredients = recipe.ingredients(forServings: servings)
                    recipe.servings = servings
                }
                // Each cook is its own copy, so a meal cooked twice keeps its own amounts.
                if !usedIDs.insert(recipe.id).inserted || idea.source == .yours { recipe.id = UUID() }
                cooked[meal.key] = recipe
                if idea.prep {
                    let lastDay = meals.filter { $0.cookedAt == meal.key }.map(\.daysLater).max() ?? 0
                    let location: StorageLocation = lastDay > PlanBoard.fridgeDays ? .freezer : .fridge
                    batchAt[meal.key] = location
                    try store.addBatch(recipe, on: meal.key.day, location: location)
                    let own = MealServings.servings(for: meal.key.slot, household: setup.servings)
                    try store.addToPlan(Leftovers.recipe(of: recipe, servings: own, slot: meal.key.slot, prep: true, daysLater: 0,
                                                         cookedOn: meal.key.day, batch: location),
                                        on: meal.key.day, slot: meal.key.slot)
                    continue
                }
                try store.addToPlan(recipe, on: meal.key.day, slot: meal.key.slot)
            }
            try store.updateShoppingFromPlan()
        } catch {
            message = "The plan couldn't be saved. Please try again."
            return nil
        }
        remember()
        return store.shopping.filter { $0.origin == .plan && !$0.isBought }.count
    }

    /// Starts again from the first step next time. Your answers are remembered.
    func reset() {
        step = .when
        ideas = []
        board = PlanBoard()
        ideasFor = nil
        message = nil
        setup.start = Calendar.current.startOfDay(for: .now)
    }
}
