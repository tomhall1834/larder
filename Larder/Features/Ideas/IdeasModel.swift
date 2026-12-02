import Foundation
import Observation

/// Meal ideas. One model for the app, so ideas survive moving between Kitchen and Plan, and
/// folding or unfolding the phone. Ideas are saved (LARD-69): opening the screen again shows
/// the saved set with no Claude call, unless the pantry has changed since.
@MainActor
@Observable
final class IdeasModel {
    enum Phase: Equatable {
        case idle
        case loading
        case failed(String)
    }

    private(set) var ideas: [Recipe] = []
    private(set) var phase: Phase = .idle
    private(set) var skipped = 0
    /// The ideas on screen were made for an older pantry; a refresh is on its way or one tap away.
    private(set) var pantryChanged = false
    var filters: Set<IdeaFilter> = [.useItUp]
    var servings = 2
    /// Thumbs-down meals (LARD-75): Claude is told to avoid them, and any that come back are dropped.
    var avoidTitles: [String] = []
    private var avoidKeys: Set<String> { Set(avoidTitles.map(RecipeMatching.normalised)) }

    private let service: any MealIdeasService
    private let details: any RecipeDetailService
    /// Full recipes being fetched, so opening and planning the same idea makes one call.
    private var fetching: [Recipe.ID: Task<Recipe, any Error>] = [:]
    private let cache: IdeasCache
    private let spend: ClaudeSpendLedger
    private var task: Task<Void, Never>?
    /// Which pantry, filters and servings the ideas on screen belong to.
    private var shownKey: ShownKey?
    /// Ideas streamed in by the current request, and which request that is.
    private var streamed: [Recipe] = []
    private var runID = UUID()

    private struct ShownKey: Equatable {
        var pantry: String
        var filters: Set<IdeaFilter>
        var servings: Int
    }

    init(service: (any MealIdeasService)? = nil, details: (any RecipeDetailService)? = nil,
         cache: IdeasCache? = nil, spend: ClaudeSpendLedger = .shared) {
        self.service = service ?? Self.defaultService()
        self.details = details ?? (service is FixtureMealIdeasService || (service == nil && ClaudeFixtures.enabled("-LarderIdeasFixture"))
            ? FixtureRecipeDetailService() : ClaudeRecipeDetailService())
        self.cache = cache ?? IdeasCache(file: service == nil ? IdeasCache.standardFile : nil)
        self.spend = spend
    }

    private static func defaultService() -> any MealIdeasService {
        if ClaudeFixtures.enabled("-LarderIdeasFixture") { return FixtureMealIdeasService() }
        return ClaudeMealIdeasService()
    }

    var isLoading: Bool { phase == .loading }

    /// Opening the screen, or changing a filter: saved ideas if they still fit, otherwise ask Claude.
    /// A changed pantry shows the old ideas with a notice and refreshes; nothing refreshes on
    /// pantry edits by themselves, only when the screen opens.
    func open(pantry: [PantryItem]) {
        guard !pantry.isEmpty else { return }
        let key = ShownKey(pantry: PantryFingerprint.of(pantry), filters: filters, servings: servings)
        if key == shownKey, !ideas.isEmpty || isLoading { return }

        if let saved = cache.exact(pantry: key.pantry, filters: filters, servings: servings) {
            task?.cancel()
            ideas = saved.ideas.filter { !avoidKeys.contains(RecipeMatching.normalised($0.title)) }
            skipped = 0
            pantryChanged = false
            phase = .idle
            shownKey = key
            spend.addReused(.mealIdeas)
            return
        }
        if let older = cache.latest(filters: filters, servings: servings) {
            ideas = older.ideas
            pantryChanged = true
        } else {
            ideas = []
            pantryChanged = false
        }
        run(pantry: pantry, key: key, append: false)
    }

    /// Fresh ideas, replacing the current ones. Always asks Claude.
    func refresh(pantry: [PantryItem]) {
        guard !pantry.isEmpty else { return }
        let key = ShownKey(pantry: PantryFingerprint.of(pantry), filters: filters, servings: servings)
        run(pantry: pantry, key: key, append: false)
    }

    /// "More ideas": adds to the list without repeating what's there.
    func more(pantry: [PantryItem]) {
        let key = ShownKey(pantry: PantryFingerprint.of(pantry), filters: filters, servings: servings)
        run(pantry: pantry, key: key, append: true)
    }

    func toggle(_ filter: IdeaFilter, pantry: [PantryItem]) {
        if filters.contains(filter) { filters.remove(filter) } else { filters.insert(filter) }
        open(pantry: pantry)
    }

    private func run(pantry: [PantryItem], key: ShownKey, append: Bool) {
        task?.cancel()
        let request = IdeasRequest(pantry: pantry, servings: key.servings, filters: key.filters,
                                   alreadySuggested: append ? ideas.map(\.title) : [], avoid: avoidTitles)
        let avoid = avoidKeys
        let service = service
        let previous = append ? ideas : []
        // Old ideas stay on screen (marked as for an older pantry) until the first new one arrives.
        if !append, !pantryChanged { ideas = [] }
        phase = .loading
        shownKey = key
        streamed = []
        let id = UUID()
        runID = id
        task = Task {
            do throws(MealIdeasError) {
                let result = try await service.ideas(for: request) { [weak self] recipe in
                    await self?.receive(recipe, previous: previous, run: id)
                }
                guard !Task.isCancelled, runID == id else { return }
                // Anything the stream didn't hand over (e.g. a fixture) is added here.
                let final = previous + result.ideas.filter { !avoid.contains(RecipeMatching.normalised($0.title)) }
                if ideas.map(\.id) != final.map(\.id) { ideas = final }
                skipped = result.skipped
                pantryChanged = false
                if result.ideas.isEmpty {
                    phase = .failed(append ? "No more ideas this time. Try changing the filters."
                                           : "Claude couldn't find a meal in what you have. Try fewer filters, or add more to the pantry.")
                } else {
                    phase = .idle
                    cache.save(ideas, pantry: key.pantry, filters: key.filters, servings: key.servings)
                }
            } catch {
                guard !Task.isCancelled, runID == id else { return }
                phase = .failed(error.message)
            }
        }
    }

    /// Saved ideas that fit the pantry as it is now, for "Plan my week" (LARD-74). No Claude call.
    func savedIdeas(pantry: [PantryItem]) -> [Recipe] {
        let fingerprint = PantryFingerprint.of(pantry)
        var all = shownKey?.pantry == fingerprint && !isLoading ? ideas : []
        all += cache.ideas(forPantry: fingerprint)
        var seen = Set<String>()
        let avoid = avoidKeys
        return all.filter { !avoid.contains(RecipeMatching.normalised($0.title)) && seen.insert(RecipeMatching.normalised($0.title)).inserted }
    }

    /// The full recipe for an idea (LARD-72): straight back if it has one, otherwise fetched once,
    /// put in place of the short idea, and saved with the ideas so it isn't fetched again.
    func fullRecipe(_ idea: Recipe, pantry: [PantryItem]) async throws(MealIdeasError) -> Recipe {
        if let current = ideas.first(where: { $0.id == idea.id }), !current.isOutline { return current }
        guard idea.isOutline else { return idea }
        let task = fetching[idea.id] ?? {
            let details = details
            let new = Task<Recipe, any Error> { try await details.details(for: idea, pantry: pantry) }
            fetching[idea.id] = new
            return new
        }()
        let recipe: Recipe
        do {
            recipe = try await task.value
        } catch let error as MealIdeasError {
            fetching[idea.id] = nil
            throw error
        } catch {
            fetching[idea.id] = nil
            throw .unreadable
        }
        fetching[idea.id] = nil
        if let index = ideas.firstIndex(where: { $0.id == idea.id }) {
            ideas[index] = recipe
            if !isLoading, let shownKey {
                cache.save(ideas, pantry: shownKey.pantry, filters: shownKey.filters, servings: shownKey.servings)
            }
        }
        return recipe
    }

    private func receive(_ recipe: Recipe, previous: [Recipe], run: UUID) {
        guard run == runID, !avoidKeys.contains(RecipeMatching.normalised(recipe.title)) else { return }
        streamed.append(recipe)
        ideas = previous + streamed
        pantryChanged = false
    }
}
