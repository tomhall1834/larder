import Foundation
import Observation

/// Meal ideas for this session. One model for the app, so ideas survive
/// moving between Kitchen and Plan, and folding or unfolding the phone.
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
    var filters: Set<IdeaFilter> = [.useItUp]
    var servings = 2

    private let service: any MealIdeasService
    private var task: Task<Void, Never>?

    init(service: (any MealIdeasService)? = nil) {
        self.service = service ?? (ClaudeFixtures.enabled("-LarderIdeasFixture")
            ? FixtureMealIdeasService() : ClaudeMealIdeasService())
    }

    var isLoading: Bool { phase == .loading }

    /// Fresh ideas, replacing the current ones.
    func refresh(pantry: [PantryItem]) {
        run(pantry: pantry, append: false)
    }

    /// "More ideas": adds to the list without repeating what's there.
    func more(pantry: [PantryItem]) {
        run(pantry: pantry, append: true)
    }

    func toggle(_ filter: IdeaFilter, pantry: [PantryItem]) {
        if filters.contains(filter) { filters.remove(filter) } else { filters.insert(filter) }
        refresh(pantry: pantry)
    }

    private func run(pantry: [PantryItem], append: Bool) {
        task?.cancel()
        let request = IdeasRequest(pantry: pantry, servings: servings, filters: filters,
                                   alreadySuggested: append ? ideas.map(\.title) : [])
        let service = service
        if !append { ideas = [] }
        phase = .loading
        task = Task {
            do throws(MealIdeasError) {
                let result = try await service.ideas(for: request)
                guard !Task.isCancelled else { return }
                ideas = append ? ideas + result.ideas : result.ideas
                skipped = result.skipped
                phase = result.ideas.isEmpty
                    ? .failed(append ? "No more ideas this time. Try changing the filters."
                                     : "Claude couldn't find a meal in what you have. Try fewer filters, or add more to the pantry.")
                    : .idle
            } catch {
                guard !Task.isCancelled else { return }
                phase = .failed(error.message)
            }
        }
    }
}
