import SwiftUI

/// The household's recipe book (LARD-94): the bundled starter recipes and ideas added from Claude.
/// Swaps and Plan my week use it before asking Claude. "Refresh" adds a few new ideas in one go;
/// "Not for us" takes one out for both of you, as does a thumbs down after cooking.
struct RecipeBookView: View {
    @Environment(HouseholdStore.self) private var store
    @State private var search = ""
    @State private var meal: MealType?
    @State private var refreshing = false
    @State private var message: String?
    @State private var route: RecipeRoute?

    private var all: [Recipe] { store.recipeBook }
    private var shown: [Recipe] {
        RecipeBookFilter.apply(all, search: search, meal: meal)
    }
    private var removed: [Recipe] {
        RecipeBook.removedRecipes(added: store.bookAdded, removed: store.bookRemoved)
    }

    var body: some View {
        List {
            Section {
                Picker("Meal", selection: $meal) {
                    Text("All").tag(MealType?.none)
                    ForEach([MealType.breakfast, .lunch, .dinner]) { Text($0.label).tag(Optional($0)) }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            } footer: {
                Text(RecipeBookText.summary(total: all.count, added: store.bookAdded.count))
            }
            if let message {
                Section { Label(message, systemImage: "sparkles").font(.dm(.subheadline)).foregroundStyle(.ink2) }
            }
            Section {
                ForEach(shown) { recipe in
                    Button { route = RecipeRoute(recipe: recipe, planEntry: nil) } label: { row(recipe) }
                        .buttonStyle(.pressable)
                        .swipeActions {
                            Button("Not for us", systemImage: "hand.thumbsdown") { remove(recipe) }
                                .tint(.danger)
                        }
                        .contextMenu {
                            Button("Not for us", systemImage: "hand.thumbsdown") { remove(recipe) }
                        }
                        .accessibilityAction(named: "Not for us") { remove(recipe) }
                }
                if shown.isEmpty {
                    Text(search.isEmpty ? "Nothing here yet. Tap Refresh to add some." : "No recipes match “\(search)”.")
                        .foregroundStyle(.muted)
                }
            }
            if !removed.isEmpty {
                Section {
                    ForEach(removed) { recipe in
                        HStack {
                            Text(recipe.title).foregroundStyle(.muted)
                            Spacer()
                            Button("Put back") { try? store.restoreToBook(recipe.title) }
                                .buttonStyle(.pressable(tinted: true))
                                .foregroundStyle(.accenttext)
                                .frame(minHeight: 44)
                        }
                    }
                } header: {
                    Text("Taken out")
                } footer: {
                    Text("Meals you gave a thumbs down after cooking stay out of the book too.")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.bg)
        .searchable(text: $search, prompt: "Search recipes or ingredients")
        .navigationTitle("Recipe book")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { Task { await refresh() } } label: {
                    if refreshing { ProgressView() } else { Label("Refresh", systemImage: "arrow.clockwise") }
                }
                .disabled(refreshing)
                .accessibilityLabel("Refresh the recipe book")
                .accessibilityHint("Asks Claude for \(RecipeBook.refreshCount) new ideas")
            }
        }
        .navigationDestination(item: $route) { RecipeView(route: $0) }
    }

    private func row(_ recipe: Recipe) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(recipe.title).font(.dm(.headline)).foregroundStyle(.ink)
            if let pitch = recipe.pitch { Text(pitch).font(.dm(.subheadline)).foregroundStyle(.ink2) }
            Text([recipe.timeAndKcal, recipe.isOutline ? "Recipe written when you plan it" : nil]
                .compactMap { $0 }.joined(separator: " · "))
                .font(.dm(.caption))
                .foregroundStyle(.muted)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(.rect)
    }

    private func remove(_ recipe: Recipe) {
        withLarderAnimation { try? store.removeFromBook(recipe.title) }
        Feedback.play(.success)
    }

    /// One Claude call for dinners and one for breakfasts and lunches, at the same time.
    private func refresh() async {
        refreshing = true
        message = nil
        let service: any MealIdeasService = ClaudeFixtures.enabled("-LarderIdeasFixture")
            ? FixtureMealIdeasService(delay: .milliseconds(400)) : ClaudeMealIdeasService()
        let options = WeekDraftOptions.load(.standard)
        let known = (RecipeBook.bundled + store.bookAdded).map(\.title)
        let avoid = Array(store.bookRemoved) + WeekDrafter.dislikedTitles(store.plan)
        func request(_ meal: MealType, _ count: Int) -> IdeasRequest {
            IdeasRequest(pantry: store.pantry, servings: options.servings, filters: [], alreadySuggested: Array(known.suffix(80)),
                         avoid: avoid, count: count, meal: meal, guide: options.guide)
        }
        async let dinners = try? service.ideas(for: request(.dinner, 4)) { _ in }
        async let lunches = try? service.ideas(for: request(.lunch, 2)) { _ in }
        let found = ((await dinners)?.ideas ?? []) + ((await lunches)?.ideas ?? [])
        let added = (try? store.addToBook(found)) ?? 0
        message = RecipeBookText.refreshed(added: added, failed: found.isEmpty)
        refreshing = false
        Feedback.play(added > 0 ? .success : .error)
    }
}

/// Searching the book. Pure, so it's tested.
enum RecipeBookFilter {
    static func apply(_ recipes: [Recipe], search: String, meal: MealType?) -> [Recipe] {
        let words = search.lowercased().split(separator: " ").map(String.init)
        return recipes.filter { recipe in
            if let meal, !recipe.meals.contains(meal) { return false }
            let text = ([recipe.title, recipe.pitch ?? ""] + recipe.ingredients.map(\.name)).joined(separator: " ").lowercased()
            return words.allSatisfy { text.contains($0) }
        }
    }
}

enum RecipeBookText {
    static func summary(total: Int, added: Int) -> String {
        "\(total) recipes\(added > 0 ? ", \(added) added by Refresh" : ""). Swaps and Plan my week use these before asking Claude. Shared with your household."
    }

    static func refreshed(added: Int, failed: Bool) -> String {
        if failed { return "Couldn't reach Claude just now. Try again in a moment." }
        if added == 0 { return "Claude's ideas were all ones you have already. Try again later." }
        return "Added \(added) new idea\(added == 1 ? "" : "s"). Each recipe is written in full the first time you plan it."
    }
}

#Preview("Recipe book · light") {
    NavigationStack { RecipeBookView() }
        .environment(HouseholdStore.preview(withPlan: true))
        .environment(IdeasModel(service: FixtureMealIdeasService(delay: .zero)))
        .preferredColorScheme(.light)
}

#Preview("Recipe book · dark") {
    NavigationStack { RecipeBookView() }
        .environment(HouseholdStore.preview(withPlan: true))
        .environment(IdeasModel(service: FixtureMealIdeasService(delay: .zero)))
        .preferredColorScheme(.dark)
}
