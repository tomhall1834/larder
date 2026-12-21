import SwiftUI

/// The household's recipe book (LARD-94): the bundled starter recipes, ideas added from Claude, and
/// recipes saved with the bookmark (Tommy, 14/12). It lives in the Larder tab beside Shopping, and the
/// Week tab still opens it. "Suggested from your stock" leads with book recipes that use what's in.
/// Swaps and Plan my week use the book before asking Claude. "Refresh" adds a few new ideas in one go;
/// "Not for us" takes one out for both of you, as does a thumbs down after cooking.
/// Unfolded, it's one list, with the suggestions as a row of cards across the top.
struct RecipeBookView: View {
    /// True inside the Larder tab: the band above shows the title, the bar keeps search.
    var embedded = false

    @Environment(HouseholdStore.self) private var store
    @Environment(\.horizontalSizeClass) private var sizeClass
    // SceneStorage keeps these across fold/unfold and relaunch.
    @SceneStorage("book.search") private var search = ""
    @SceneStorage("book.source") private var sourceRaw = RecipeBookSource.all.rawValue
    @SceneStorage("book.meal") private var mealRaw = ""
    @State private var refreshing = false
    @State private var message: String?
    @State private var route: RecipeRoute?
    @State private var showingIdeas = false
    @State private var browsingGoodFood = false

    private var source: RecipeBookSource { RecipeBookSource(rawValue: sourceRaw) ?? .all }
    private var meal: MealType? { MealType(rawValue: mealRaw) }
    private var all: [Recipe] { store.recipeBook }
    private var savedKeys: Set<String> { RecipeBook.savedKeys(store.bookAdded) }
    private var shown: [Recipe] {
        RecipeBookFilter.apply(all, search: search, meal: meal, source: source, saved: savedKeys)
    }
    private var suggestions: [RecipeBook.Suggestion] {
        RecipeBook.suggested(all, pantry: store.pantry, meal: meal, limit: sizeClass == .regular ? 8 : 4)
    }
    private var removed: [Recipe] {
        RecipeBook.removedRecipes(added: store.bookAdded, removed: store.bookRemoved)
    }
    private var showsSuggestions: Bool { search.isEmpty && source == .all }

    var body: some View {
        content
            .scrollContentBackground(.hidden)
            .background(Color.bg)
            .navigationTitle(embedded ? "Recipes" : "Recipe book")
            .navigationBarTitleDisplayMode(embedded ? .inline : .automatic)
            .toolbar {
                if embedded {
                    // The title band above shows "Larder"; the bar keeps search and Refresh.
                    ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { Task { await refresh() } } label: {
                        if refreshing { ProgressView() } else { Label("Refresh", systemImage: "arrow.clockwise") }
                    }
                    .disabled(refreshing)
                    .accessibilityLabel("Refresh the recipe book")
                    .accessibilityHint("Asks Claude for \(RecipeBook.refreshCount) new ideas")
                }
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: embedded ? .always : .automatic),
                        prompt: "Search recipes or ingredients")
            .safeAreaInset(edge: .top, spacing: 0) { filterChips }
            .navigationDestination(item: $route) { RecipeView(route: $0) }
            .navigationDestination(isPresented: $showingIdeas) { IdeasView() }
            .fullScreenCover(isPresented: $browsingGoodFood) { RecipeBrowserView() }
    }

    @ViewBuilder
    private var content: some View {
        if sizeClass == .regular {
            // One list (Tommy, 21/12): the suggestions are a row of cards across the top.
            List {
                if showsSuggestions { suggestedRow }
                browseSections
            }
            .clearOfTabBars()
        } else {
            List {
                if showsSuggestions { suggestedSection }
                browseSections
            }
            .clearOfTabBars()
        }
    }

    // MARK: Filters

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(RecipeBookSource.allCases) { option in
                    chip(option.title, count: option == .saved ? savedKeys.count : nil, selected: source == option) {
                        sourceRaw = option.rawValue
                    }
                }
                Rectangle().fill(Color.line).frame(width: StyleC.border, height: 24).padding(.horizontal, 4)
                ForEach([MealType.breakfast, .lunch, .dinner]) { option in
                    chip(option.label, count: nil, selected: meal == option) {
                        mealRaw = meal == option ? "" : option.rawValue
                    }
                    .accessibilityHint(meal == option ? "Shows every meal again" : "Shows only \(option.label.lowercased()) recipes")
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 6)
        }
        .background(Color.bg)
    }

    private func chip(_ title: String, count: Int?, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Feedback.play(.tap)
            action()
        } label: {
            Text(count.map { "\(title) \($0)" } ?? title)
                .font(.dm(.subheadline).weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.onaccent : Color.ink)
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .background(selected ? Color.hero : Color.surface, in: .capsule)
                .frame(minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    // MARK: Suggested from your stock

    @ViewBuilder
    private var suggestedSection: some View {
        Section {
            ForEach(suggestions) { suggestion in
                Button { route = RecipeRoute(recipe: suggestion.recipe, planEntry: nil) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        titleLine(suggestion.recipe)
                        Text("Uses " + suggestion.uses.prefix(4).joined(separator: ", "))
                            .font(.dm(.subheadline))
                            .foregroundStyle(.accenttext)
                        Text(RecipeBookText.suggestionDetail(suggestion))
                            .font(.dm(.caption))
                            .foregroundStyle(.muted)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.pressable)
                .swipeActions(edge: .leading) { saveAction(suggestion.recipe) }
            }
            if suggestions.isEmpty {
                Text(RecipeBookText.noSuggestions(pantryIsEmpty: store.pantry.allSatisfy(\.isStaple)))
                    .font(.dm(.subheadline))
                    .foregroundStyle(.muted)
            }
            Button { showingIdeas = true } label: {
                Label("More ideas from Claude", systemImage: "sparkles")
                    .font(.dm(.subheadline).weight(.semibold))
                    .foregroundStyle(.accenttext)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(.rect)
            }
            .buttonStyle(.pressable)
            .accessibilityHint("Asks Claude for meals from what's in the larder")
        } header: {
            Text("Suggested from your stock")
        } footer: {
            Text("Book recipes that use at least two things you have, the soonest use-by first.")
        }
    }

    /// Unfolded: the suggestions side by side, scrolling sideways, so the page keeps one up-and-down list.
    private var suggestedRow: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(suggestions) { suggestion in
                        Button { route = RecipeRoute(recipe: suggestion.recipe, planEntry: nil) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                titleLine(suggestion.recipe)
                                    .lineLimit(2)
                                Text("Uses " + suggestion.uses.prefix(4).joined(separator: ", "))
                                    .font(.dm(.subheadline))
                                    .foregroundStyle(.accenttext)
                                    .lineLimit(2)
                                Spacer(minLength: 0)
                                Text(RecipeBookText.suggestionDetail(suggestion))
                                    .font(.dm(.caption))
                                    .foregroundStyle(.muted)
                            }
                            .padding(14)
                            .frame(width: 240, height: 150, alignment: .topLeading)
                            .background(Color.surface, in: .rect(cornerRadius: StyleC.radius))
                            .contentShape(.rect)
                        }
                        .buttonStyle(.pressable)
                        .contextMenu { saveAction(suggestion.recipe) }
                    }
                    Button { showingIdeas = true } label: {
                        Label("More ideas from Claude", systemImage: "sparkles")
                            .font(.dm(.subheadline).weight(.semibold))
                            .foregroundStyle(.accenttext)
                            .padding(14)
                            .frame(width: 160, height: 150)
                            .background(Color.accenttint, in: .rect(cornerRadius: StyleC.radius))
                            .contentShape(.rect)
                    }
                    .buttonStyle(.pressable)
                    .accessibilityHint("Asks Claude for meals from what's in the larder")
                }
                .padding(.horizontal, 20)
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            if suggestions.isEmpty {
                Text(RecipeBookText.noSuggestions(pantryIsEmpty: store.pantry.allSatisfy(\.isStaple)))
                    .font(.dm(.subheadline))
                    .foregroundStyle(.muted)
            }
        } header: {
            Text("Suggested from your stock")
        }
    }

    // MARK: Browse

    @ViewBuilder
    private var browseSections: some View {
        if search.isEmpty {
            // One recipe at a time from BBC Good Food, read only when tapped (Tommy, 21/12).
            Section {
                Button { browsingGoodFood = true } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Add from \(RecipeImport.siteName)")
                                .font(.dm(.body).weight(.semibold))
                                .foregroundStyle(.ink)
                            Text("Open a recipe there and add its ingredients")
                                .font(.dm(.caption))
                                .foregroundStyle(.muted)
                        }
                    } icon: {
                        Image(systemName: "globe").foregroundStyle(.accenttext)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.pressable)
                .accessibilityHint("Opens BBC Good Food inside Stockfit")
            }
        }
        if let message {
            Section { Label(message, systemImage: "sparkles").font(.dm(.subheadline)).foregroundStyle(.ink2) }
        }
        Section {
            ForEach(shown) { recipe in
                Button { route = RecipeRoute(recipe: recipe, planEntry: nil) } label: { row(recipe) }
                    .buttonStyle(.pressable)
                    .swipeActions(edge: .leading) { saveAction(recipe) }
                    .swipeActions {
                        Button("Not for us", systemImage: "hand.thumbsdown") { remove(recipe) }
                            .tint(.danger)
                    }
                    .contextMenu {
                        saveAction(recipe)
                        Button("Not for us", systemImage: "hand.thumbsdown") { remove(recipe) }
                    }
                    .accessibilityAction(named: isSaved(recipe) ? "Unsave" : "Save") { toggleSaved(recipe) }
                    .accessibilityAction(named: "Not for us") { remove(recipe) }
            }
            if shown.isEmpty {
                Text(RecipeBookText.empty(source: source, search: search))
                    .foregroundStyle(.muted)
            }
        } header: {
            Text(source == .all ? "All recipes" : source.title)
        } footer: {
            Text(RecipeBookText.summary(total: all.count, added: store.bookAdded.filter { $0.saved != true }.count,
                                        saved: savedKeys.count))
        }
        if !removed.isEmpty, source == .all {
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

    private func titleLine(_ recipe: Recipe) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(recipe.title).font(.dm(.headline)).foregroundStyle(.ink)
            if isSaved(recipe) {
                Image(systemName: "bookmark.fill")
                    .font(.dm(.caption))
                    .foregroundStyle(.accenttext)
                    .accessibilityLabel("Saved")
            }
        }
    }

    private func row(_ recipe: Recipe) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            titleLine(recipe)
            if let pitch = recipe.pitch { Text(pitch).font(.dm(.subheadline)).foregroundStyle(.ink2) }
            Text([recipe.timeAndKcal, recipe.isOutline ? "Recipe written when you open it" : nil]
                .compactMap { $0 }.joined(separator: " · "))
                .font(.dm(.caption))
                .foregroundStyle(.muted)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(.rect)
    }

    private func saveAction(_ recipe: Recipe) -> some View {
        Button(isSaved(recipe) ? "Unsave" : "Save", systemImage: isSaved(recipe) ? "bookmark.slash" : "bookmark") {
            toggleSaved(recipe)
        }
        .tint(.accent)
    }

    // MARK: Actions

    private func isSaved(_ recipe: Recipe) -> Bool { savedKeys.contains(RecipeMatching.normalised(recipe.title)) }

    private func toggleSaved(_ recipe: Recipe) {
        withLarderAnimation { try? store.toggleSaved(recipe) }
        Feedback.play(.success)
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

/// Which part of the book to show.
enum RecipeBookSource: String, CaseIterable, Identifiable, Sendable {
    case all, saved, builtIn

    var id: Self { self }
    var title: String {
        switch self {
        case .all: "All"
        case .saved: "Saved"
        case .builtIn: "Built-in"
        }
    }
}

/// Searching the book. Pure, so it's tested.
enum RecipeBookFilter {
    static func apply(_ recipes: [Recipe], search: String, meal: MealType?, source: RecipeBookSource = .all,
                      saved: Set<String> = [], bundled: [Recipe] = RecipeBook.bundled) -> [Recipe] {
        let words = search.lowercased().split(separator: " ").map(String.init)
        let builtIn = source == .builtIn ? Set(bundled.map { RecipeMatching.normalised($0.title) }) : []
        return recipes.filter { recipe in
            if let meal, !recipe.meals.contains(meal) { return false }
            switch source {
            case .all: break
            case .saved: if !saved.contains(RecipeMatching.normalised(recipe.title)) { return false }
            case .builtIn: if !builtIn.contains(RecipeMatching.normalised(recipe.title)) { return false }
            }
            let text = ([recipe.title, recipe.pitch ?? ""] + recipe.ingredients.map(\.name)).joined(separator: " ").lowercased()
            return words.allSatisfy { text.contains($0) }
        }
    }
}

enum RecipeBookText {
    static func summary(total: Int, added: Int, saved: Int = 0) -> String {
        var parts = ["\(total) recipes"]
        if saved > 0 { parts.append("\(saved) saved") }
        if added > 0 { parts.append("\(added) added by Refresh") }
        return parts.joined(separator: ", ") + ". Swaps and Plan my week use these before asking Claude. Shared with your household."
    }

    static func refreshed(added: Int, failed: Bool) -> String {
        if failed { return "Couldn't reach Claude just now. Try again in a moment." }
        if added == 0 { return "Claude's ideas were all ones you have already. Try again later." }
        return "Added \(added) new idea\(added == 1 ? "" : "s"). Each recipe is written in full the first time you open it."
    }

    /// "Need 2 things · 25 min · ~520 kcal each", or "Nothing to buy · …".
    static func suggestionDetail(_ suggestion: RecipeBook.Suggestion) -> String {
        let buy = suggestion.toBuy == 0 ? "Nothing to buy"
            : "Need \(suggestion.toBuy) thing\(suggestion.toBuy == 1 ? "" : "s")"
        return ([buy, suggestion.recipe.timeAndKcal] as [String?]).compactMap { $0 }.joined(separator: " · ")
    }

    static func noSuggestions(pantryIsEmpty: Bool) -> String {
        pantryIsEmpty ? "Add what's in the fridge and cupboards, and recipes that use it show here."
            : "Nothing in the book uses two things you have yet. Claude can suggest some."
    }

    static func empty(source: RecipeBookSource, search: String) -> String {
        if !search.isEmpty { return "No recipes match “\(search)”." }
        switch source {
        case .saved: return "Nothing saved yet. Tap the bookmark on any recipe to keep it here."
        case .builtIn, .all: return "Nothing here yet. Tap Refresh to add some."
        }
    }
}

#Preview("Recipes in the Larder tab · light") {
    NavigationStack { RecipeBookView(embedded: true) }
        .environment(HouseholdStore.preview(withPlan: true))
        .environment(IdeasModel(service: FixtureMealIdeasService(delay: .zero)))
        .preferredColorScheme(.light)
}

#Preview("Recipes in the Larder tab · dark") {
    NavigationStack { RecipeBookView(embedded: true) }
        .environment(HouseholdStore.preview(withPlan: true))
        .environment(IdeasModel(service: FixtureMealIdeasService(delay: .zero)))
        .preferredColorScheme(.dark)
}

#Preview("Recipe book from Week · light") {
    NavigationStack { RecipeBookView() }
        .environment(HouseholdStore.preview(withPlan: true))
        .environment(IdeasModel(service: FixtureMealIdeasService(delay: .zero)))
        .preferredColorScheme(.light)
}

#Preview("Recipe book from Week · dark") {
    NavigationStack { RecipeBookView() }
        .environment(HouseholdStore.preview(withPlan: true))
        .environment(IdeasModel(service: FixtureMealIdeasService(delay: .zero)))
        .preferredColorScheme(.dark)
}
