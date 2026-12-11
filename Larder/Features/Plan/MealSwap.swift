import Foundation
import Observation
import SwiftUI

/// Which known meals could go in a planned meal instead (LARD-88). Pure, so it's tested.
enum MealSwap {
    /// Liked and cooked-before meals first, then saved ideas for the pantry. Leaves out meals cooked
    /// in the last week, thumbs-down meals, leftovers, and anything already planned this week.
    static func known(for target: DraftKey, plan: [PlanEntry], savedIdeas: [Recipe], book: [Recipe] = [],
                      pantry: [PantryItem], guide: WeekGuide, week: [Date], limit: Int = 3,
                      now: Date = .now, calendar: Calendar = .current) -> [(recipe: Recipe, reason: DraftReason)] {
        let disliked = WeekDrafter.disliked(plan)
        let exclude = WeekDrafter.recentlyCooked(plan, now: now, calendar: calendar)
            .union(disliked)
            .union(plannedTitles(plan, week: week, calendar: calendar).map(WeekDrafter.key))
        let ideas = savedIdeas.filter { !disliked.contains(WeekDrafter.key($0.title)) && !Leftovers.isLeftover($0) }
        let favourites = WeekDrafter.reusable(from: plan).filter { !Leftovers.isLeftover($0) }
        return WeekDrafter.alternatives(for: target, in: [], favourites: favourites, ideas: ideas, book: book, pantry: pantry,
                                        exclude: exclude, guide: guide, limit: limit, now: now, calendar: calendar)
    }

    /// A meal from before, with when it was last planned (Tommy, 09/12).
    struct Past: Identifiable, Equatable {
        let recipe: Recipe
        let lastDay: Date
        var id: Recipe.ID { recipe.id }
    }

    /// Meals planned before the target day, most recent first, one per dish. Leftovers and
    /// thumbs-down meals are left out.
    static func hadBefore(plan: [PlanEntry], before day: Date, calendar: Calendar = .current) -> [Past] {
        let start = calendar.startOfDay(for: day)
        let disliked = WeekDrafter.disliked(plan)
        var seen: Set<String> = []
        return plan.filter { $0.day < start }
            .sorted { $0.day > $1.day }
            .compactMap { entry -> Past? in
                guard let recipe = entry.recipe, !Leftovers.isLeftover(recipe) else { return nil }
                let key = WeekDrafter.key(recipe.title)
                guard !disliked.contains(key), seen.insert(key).inserted else { return nil }
                return Past(recipe: recipe, lastDay: entry.day)
            }
    }

    /// Everything that can be planned without Claude: meals had before, saved ideas and the recipe
    /// book, one per dish, each with where it's from.
    static func library(plan: [PlanEntry], savedIdeas: [Recipe], book: [Recipe], before day: Date,
                        calendar: Calendar = .current) -> [(recipe: Recipe, source: String)] {
        let disliked = WeekDrafter.disliked(plan)
        var seen: Set<String> = []
        var result: [(recipe: Recipe, source: String)] = []
        func add(_ recipe: Recipe, _ source: String) {
            let key = WeekDrafter.key(recipe.title)
            guard !Leftovers.isLeftover(recipe), !disliked.contains(key), seen.insert(key).inserted else { return }
            result.append((recipe, source))
        }
        for past in hadBefore(plan: plan, before: day, calendar: calendar) {
            add(past.recipe, "Had " + past.lastDay.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
        }
        for idea in savedIdeas { add(idea, "Saved idea") }
        for recipe in book { add(recipe, "Recipe book") }
        return result
    }

    /// Recipes matching what's typed, best first: the more words found in the title, description
    /// or ingredients, the higher. A word with a small typo ("sandwhich") still counts, and a
    /// recipe matching only some of the words is still shown, below those matching all.
    static func search(_ query: String, in library: [(recipe: Recipe, source: String)]) -> [(recipe: Recipe, source: String)] {
        let words = RecipeMatching.normalised(query).split(separator: " ").map(String.init)
        guard !words.isEmpty else { return [] }
        let scored = library.enumerated().compactMap { index, option -> (score: Int, title: Bool, index: Int)? in
            let title = Set(RecipeMatching.normalised(option.recipe.title).split(separator: " ").map(String.init))
            let rest = Set(RecipeMatching.normalised(([option.recipe.pitch ?? ""] + option.recipe.ingredients.map(\.name))
                .joined(separator: " ")).split(separator: " ").map(String.init))
            let inTitle = words.filter { matches($0, title) }.count
            let anywhere = words.filter { matches($0, title.union(rest)) }.count
            guard anywhere > 0 else { return nil }
            return (anywhere * 2 + inTitle, inTitle > 0, index)
        }
        return scored.sorted { ($0.score, $0.title ? 1 : 0, -$0.index) > ($1.score, $1.title ? 1 : 0, -$1.index) }
            .map { library[$0.index] }
    }

    /// A typed word matches a word in the recipe if one starts with the other ("chick", "chickens"),
    /// or they're a letter or two apart for longer words.
    static func matches(_ word: String, _ candidates: Set<String>) -> Bool {
        candidates.contains { candidate in
            if candidate.hasPrefix(word) || (candidate.count >= 4 && word.hasPrefix(candidate)) { return true }
            let allowed = word.count >= 8 ? 2 : word.count >= 5 ? 1 : 0
            return allowed > 0 && abs(candidate.count - word.count) <= allowed && distance(word, candidate) <= allowed
        }
    }

    /// Edit distance (insertions, deletions, swaps of one letter).
    private static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        var row = Array(0...b.count)
        for i in 1...max(a.count, 1) where !a.isEmpty {
            var previous = row[0]
            row[0] = i
            for j in stride(from: 1, through: b.count, by: 1) {
                let current = row[j]
                row[j] = min(row[j] + 1, row[j - 1] + 1, previous + (a[i - 1] == b[j - 1] ? 0 : 1))
                previous = current
            }
        }
        return a.isEmpty ? b.count : row[b.count]
    }

    /// Titles of the meals planned in the week, so Claude doesn't suggest them again.
    static func plannedTitles(_ plan: [PlanEntry], week: [Date], calendar: Calendar = .current) -> [String] {
        plan.filter { entry in week.contains { calendar.isDate($0, inSameDayAs: entry.day) } }
            .compactMap { $0.recipe?.title }
    }

    /// Ideas Claude sent back that can be offered. A typed request is the person's call, so the
    /// week's guide and the usual meal rules don't filter it; without one, they do.
    static func usable(_ ideas: [Recipe], slot: MealSlot, wish: String?, guide: WeekGuide, pantry: [PantryItem]) -> [Recipe] {
        if let wish, !wish.trimmingCharacters(in: .whitespaces).isEmpty { return ideas }
        let fitting = ideas.filter { WeekDrafter.suits($0, slot) && !guide.avoids($0, pantry: pantry) }
        return fitting.isEmpty ? ideas.filter { !guide.avoids($0, pantry: pantry) } : fitting
    }
}

/// Swaps a planned meal straight away (LARD-88). A short idea from Claude goes in the plan at once,
/// and its full recipe is written in the background and filled in when it's ready. Lives at the
/// root, so that carries on when the person changes tab.
@MainActor
@Observable
final class MealSwapModel {
    /// Recipes swapped in whose full recipe Claude is still writing.
    private(set) var writing: Set<Recipe.ID> = []
    /// Shown as an alert when a background recipe couldn't be written.
    var failure: String?

    private let service: any MealIdeasService

    init(service: (any MealIdeasService)? = nil) {
        self.service = service ?? (ClaudeFixtures.enabled("-LarderIdeasFixture")
            ? FixtureMealIdeasService(delay: .milliseconds(400)) : ClaudeMealIdeasService())
    }

    /// Three new ideas from Claude for the meal, fitting what they typed if anything.
    func fresh(for target: PlanTarget, plan: [PlanEntry], pantry: [PantryItem], wish: String?,
               shown: [String], week: [Date]) async -> Result<[Recipe], MealIdeasError> {
        let options = WeekDraftOptions.load(.standard)
        let wish = wish?.trimmingCharacters(in: .whitespacesAndNewlines)
        let request = IdeasRequest(pantry: pantry, servings: options.servings, filters: [.useItUp],
                                   alreadySuggested: shown + MealSwap.plannedTitles(plan, week: week),
                                   avoid: WeekDrafter.dislikedTitles(plan), count: 3,
                                   meal: target.slot.mealType, guide: options.guide,
                                   wish: wish?.isEmpty == false ? wish : nil)
        do throws(MealIdeasError) {
            let result = try await service.ideas(for: request) { _ in }
            return .success(MealSwap.usable(result.ideas, slot: target.slot, wish: request.wish,
                                            guide: options.guide, pantry: pantry))
        } catch {
            return .failure(error)
        }
    }

    /// Puts the meal in the plan now, replacing what was there, and updates the shopping list.
    func apply(_ recipe: Recipe, to target: PlanTarget, store: HouseholdStore, ideas: IdeasModel) throws {
        // Lunch is for one (Tommy, 09/12).
        let recipe = MealServings.sized(recipe, for: target.slot, household: WeekDraftOptions.load(.standard).servings)
        try store.addToPlan(recipe, on: target.day, slot: target.slot)
        _ = try? store.updateShoppingFromPlan()
        guard recipe.isOutline else { return }
        writing.insert(recipe.id)
        Task {
            defer { writing.remove(recipe.id) }
            do throws(MealIdeasError) {
                var full = try await ideas.fullRecipe(recipe, pantry: store.pantry)
                full.id = recipe.id
                try? store.updateRecipe(full)
                _ = try? store.updateShoppingFromPlan()
            } catch {
                failure = "Couldn't write the recipe for \(recipe.title) yet. Open it to try again. \(error.message)"
            }
        }
    }
}

/// Swap or add a meal on a day (LARD-88, LARD-89): your meals first, then Claude's ideas, and a box to
/// type what you fancy. Picking one puts it in the plan straight away.
struct MealSwapSheet: View {
    let target: PlanTarget
    /// What's planned there now, if anything.
    var current: PlanEntry?
    /// Called with the planned meal after a pick, so the caller can open its recipe (Tommy, 09/12).
    var opened: (PlanEntry) -> Void = { _ in }

    @Environment(HouseholdStore.self) private var store
    @Environment(IdeasModel.self) private var ideas
    @Environment(MealSwapModel.self) private var swap
    @Environment(\.dismiss) private var dismiss

    @State private var known: [(recipe: Recipe, reason: DraftReason)] = []
    /// Meals had before, and everything searchable without Claude (Tommy, 09/12).
    @State private var past: [MealSwap.Past] = []
    @State private var library: [(recipe: Recipe, source: String)] = []
    @State private var showingAllPast = false
    @State private var fresh: [Recipe] = []
    @State private var loading = false
    @State private var error: String?
    @State private var wish = ""
    /// The request the fresh ideas answer, once one's been sent.
    @State private var asked: String?
    /// Larder items picked to build the meal around (LARD-100).
    @State private var picked: [String] = []
    @FocusState private var typing: Bool
    @State private var logging = false
    /// Plain foods matching the search, from UK CoFID then Open Food Facts (Tommy, 09/12).
    @State private var foods: [FoodCandidate] = []
    @State private var foodsShown = 10
    @State private var brandsSearched: String?
    @State private var searchingBrands = false
    @State private var foodMessage: String?
    @State private var planningFood: PlanFoodChoice?

    private var week: [Date] { WeekPlan.days() }
    private var title: String {
        "\(current?.recipe != nil ? "Swap" : "Plan") \(target.day.formatted(.dateTime.weekday(.wide))) \(target.slot.singular)"
    }

    var body: some View {
        NavigationStack {
            List {
                mealPrepSection
                if !store.pantry.isEmpty {
                    Section {
                        LarderChips(pantry: store.pantry, isOn: { picked.contains($0) },
                                    toggle: { name in if picked.contains(name) { picked.removeAll { $0 == name } } else { picked.append(name) } },
                                    collapsedCount: 8)
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                        if !picked.isEmpty {
                            Button("Meals with \(picked.count == 1 ? picked[0].lowercased() : "these")", systemImage: "fork.knife") {
                                usePicked()
                            }
                            .font(.dm(.body).weight(.semibold))
                            .foregroundStyle(.accenttext)
                            .frame(minHeight: 44)
                            .disabled(loading)
                        }
                    } header: {
                        Text("Use from the larder")
                    }
                }
                Section {
                    askBox
                } footer: {
                    Text("Type to search your meals and recipe book. Ask Claude sends it to Claude for three new ideas, like “a quick curry”.")
                }
                if !searchText.isEmpty {
                    let matches = MealSwap.search(searchText, in: library)
                    Section {
                        ForEach(matches.prefix(20), id: \.recipe.id) { option in row(option.recipe, reason: option.source) }
                        if matches.isEmpty {
                            Text("Nothing like that in your meals or recipe book yet. Ask Claude for ideas instead.")
                                .font(.dm(.subheadline)).foregroundStyle(.muted)
                        }
                    } header: {
                        Text("Your meals and recipe book")
                    }
                    foodsSection
                }
                if searchText.isEmpty, asked == nil || !picked.isEmpty, !known.isEmpty {
                    Section("Suggested") {
                        ForEach(known, id: \.recipe.id) { option in
                            row(option.recipe, reason: option.reason.title)
                        }
                    }
                }
                if searchText.isEmpty, asked == nil, !past.isEmpty {
                    Section {
                        ForEach(past.prefix(showingAllPast ? 30 : 5)) { meal in
                            row(meal.recipe, reason: "Last had " + meal.lastDay.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)))
                        }
                        if past.count > 5, !showingAllPast {
                            Button("Show \(min(past.count, 30) - 5) more") { withLarderAnimation { showingAllPast = true } }
                                .foregroundStyle(.accenttext)
                                .frame(minHeight: 44)
                        }
                    } header: {
                        Text("Had before")
                    }
                }
                Section {
                    ForEach(fresh) { recipe in row(recipe, reason: "New from Claude") }
                    if loading {
                        Label { Text("Asking Claude…") } icon: { ProgressView() }
                            .foregroundStyle(.muted)
                            .frame(minHeight: 44)
                    } else if fresh.isEmpty, asked == nil {
                        Button { Task { await load(wish: nil) } } label: {
                            Label("New ideas from Claude", systemImage: "sparkles")
                                .frame(minHeight: 44)
                        }
                    }
                    if let error {
                        Text(error).font(.dm(.subheadline)).foregroundStyle(.dangertext)
                    }
                } header: {
                    if let asked { Text("For “\(asked)”") } else if !fresh.isEmpty { Text("New ideas") }
                }
                Section {
                    // Removing was only in Week's touch-and-hold menu (Tommy, 09/12).
                    if let current, current.recipe != nil {
                        Button("Remove from plan", systemImage: "trash", role: .destructive) {
                            do {
                                try withLarderAnimation { try store.removePlanEntry(current.id) }
                                _ = try? store.updateShoppingFromPlan()
                                Feedback.play(.move)
                                dismiss()
                            } catch {
                                self.error = "Your plan wasn't changed. Please try again."
                            }
                        }
                        .foregroundStyle(.dangertext)
                        .frame(minHeight: 44)
                    }
                    Button("Eating out or takeaway", systemImage: "fork.knife") {
                        do {
                            try store.skip(day: target.day, slot: target.slot)
                            _ = try? store.updateShoppingFromPlan()
                            dismiss()
                        } catch {
                            self.error = "Your plan wasn't changed. Please try again."
                        }
                    }
                    .foregroundStyle(.ink)
                    .frame(minHeight: 44)
                }
                if Calendar.current.isDateInToday(target.day), let meal = Meal(rawValue: target.slot.rawValue) {
                    // Having it now (LARD-104), at the bottom so the sheet is about planning first
                    // (Tommy, 09/12): log what's eaten, like Weetabix, milk and sugar.
                    Section {
                        Button { logging = true } label: {
                            Label("Already eaten? Log it instead", systemImage: "magnifyingglass")
                                .font(.dm(.body).weight(.semibold))
                                .foregroundStyle(.accenttext)
                                .frame(minHeight: 44)
                        }
                    } footer: {
                        Text("Search foods and brands, add several things, and log their calories to \(meal.rawValue).")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.bg)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .task(id: searchText) { await searchFoods() }
            .sheet(item: $planningFood) { choice in
                PlanFoodSheet(food: choice.food, slot: target.slot) { recipe in
                    planningFood = nil
                    pick(recipe, opens: false)
                }
            }
            .sheet(isPresented: $logging) {
                LogFoodView(method: .search, meal: Meal(rawValue: target.slot.rawValue)) { dismiss() }
            }
            .task {
                // Had before and search are quick, so they show at once. The suggestions score the
                // whole recipe book against the larder, which took about a second on the phone and
                // blocked the main thread, so iOS closed the sheet (Tommy, 09/12): they're worked
                // out off the main actor.
                let plan = store.plan, pantry = store.pantry, book = store.recipeBook
                let saved = ideas.savedIdeas(pantry: pantry)
                past = MealSwap.hadBefore(plan: plan, before: target.day)
                library = MealSwap.library(plan: plan, savedIdeas: saved, book: book, before: target.day)
                let key = DraftKey(day: Calendar.current.startOfDay(for: target.day), slot: target.slot)
                let guide = WeekDraftOptions.load(.standard).guide, week = week
                known = await Task.detached(priority: .userInitiated) {
                    MealSwap.known(for: key, plan: plan, savedIdeas: saved, book: book, pantry: pantry,
                                   guide: guide, week: week, limit: 5)
                }.value
                if known.count < 3, past.isEmpty { await load(wish: nil) }
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// What's typed, trimmed: it searches as you type (Tommy, 09/12).
    private var searchText: String { wish.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var askBox: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.muted)
                .accessibilityHidden(true)
            TextField("Search or ask Claude", text: $wish)
                .focused($typing)
                // It searches as you type; Claude is only asked with the button (Tommy, 09/12).
                .submitLabel(.search)
                .onSubmit { typing = false }
                .foregroundStyle(.ink)
                .accessibilityLabel("Search your meals or ask Claude")
            if !wish.trimmingCharacters(in: .whitespaces).isEmpty {
                Button("Ask Claude", action: ask)
                    .font(.dm(.subheadline).weight(.semibold))
                    .foregroundStyle(.accenttext)
                    .buttonStyle(.pressable(tinted: true))
                    .frame(minWidth: 44, minHeight: 44)
                    .disabled(loading)
            }
        }
    }

    /// Known meals that use everything picked stay at the top; Claude adds meals built around them.
    private func usePicked() {
        guard !picked.isEmpty, !loading else { return }
        let names = picked
        let all = MealSwap.known(for: DraftKey(day: Calendar.current.startOfDay(for: target.day), slot: target.slot),
                                 plan: store.plan, savedIdeas: ideas.savedIdeas(pantry: store.pantry),
                                 book: store.recipeBook, pantry: store.pantry,
                                 guide: WeekDraftOptions.load(.standard).guide, week: week, limit: 50)
        known = Array(all.filter { LarderPick.uses($0.recipe, all: names, pantry: store.pantry) }.prefix(5))
        Task { await load(wish: LarderPick.wish(names)) }
    }

    private func ask() {
        let text = wish.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !loading else { return }
        typing = false
        Task { await load(wish: text) }
    }

    // MARK: Foods (Tommy, 09/12)

    @ViewBuilder
    private var foodsSection: some View {
        Section {
            ForEach(Array(foods.prefix(foodsShown).enumerated()), id: \.offset) { index, food in
                Button { planningFood = PlanFoodChoice(id: index, food: food) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(food.name).font(.dm(.headline)).foregroundStyle(.ink)
                        Text([food.detail?.components(separatedBy: " · ").first, PlanFood.perText(food)]
                            .compactMap { $0 }.joined(separator: " · "))
                            .font(.dm(.caption)).foregroundStyle(.muted)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.pressable)
                .accessibilityHint("Choose how much, then plan it")
            }
            if foods.count > foodsShown {
                Button("Show \(min(10, foods.count - foodsShown)) more") { withLarderAnimation { foodsShown += 10 } }
                    .foregroundStyle(.accenttext)
                    .frame(minHeight: 44)
            }
            if brandsSearched != searchText {
                Button { Task { await searchBrands() } } label: {
                    if searchingBrands {
                        Label { Text("Searching Open Food Facts…") } icon: { ProgressView() }
                    } else {
                        Label("Search brands on Open Food Facts", systemImage: "magnifyingglass")
                    }
                }
                .foregroundStyle(.accenttext)
                .frame(minHeight: 44)
                .disabled(searchingBrands || searchText.count < 2)
            }
            if let foodMessage {
                Text(foodMessage).font(.dm(.subheadline)).foregroundStyle(.muted)
            }
        } header: {
            Text("Foods")
        } footer: {
            Text("Plain foods and snacks from UK CoFID, and branded ones from Open Food Facts. Planned with nothing to cook.")
        }
    }

    private func searchFoods() async {
        let text = searchText
        foodsShown = 10
        foodMessage = nil
        guard text.count >= 2 else { foods = []; return }
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        let found = await CoFIDDatabase.shared.search(text, limit: 60)
        guard !Task.isCancelled, text == searchText else { return }
        foods = found.map(\.candidate)
        if foods.isEmpty { foodMessage = "No plain foods called that. Try brands." }
    }

    private func searchBrands() async {
        let text = searchText
        searchingBrands = true
        defer { searchingBrands = false }
        do throws(OpenFoodFacts.LookupError) {
            let found = try await OpenFoodFacts().search(text, limit: 30)
            guard text == searchText else { return }
            brandsSearched = text
            let known = Set(foods.map { $0.name.lowercased() })
            foods += found.filter { !known.contains($0.name.lowercased()) }
            foodMessage = found.isEmpty ? "Nothing with calories on Open Food Facts for “\(text)”." : nil
        } catch {
            foodMessage = error.message
        }
    }

    private func load(wish: String?) async {
        loading = true
        error = nil
        if let wish {
            asked = wish
            fresh = []
        }
        let shown = known.map(\.recipe.title) + fresh.map(\.title)
        switch await swap.fresh(for: target, plan: store.plan, pantry: store.pantry, wish: wish, shown: shown, week: week) {
        case .success(let ideas):
            fresh += ideas.prefix(3)
            if ideas.isEmpty { error = wish == nil ? "Claude had nothing new this time." : "Claude couldn't find anything for that. Try different words." }
        case .failure(let failure):
            error = failure.message
        }
        loading = false
    }

    private func row(_ recipe: Recipe, reason: String) -> some View {
        Button { pick(recipe) } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(recipe.title)
                    .font(.dm(.headline))
                    .foregroundStyle(.ink)
                if let pitch = recipe.pitch {
                    Text(pitch).font(.dm(.subheadline)).foregroundStyle(.ink2)
                }
                Text(reason + (recipe.timeAndKcal.map { " · " + $0 } ?? ""))
                    .font(.dm(.caption))
                    .foregroundStyle(.muted)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .accessibilityHint(current?.recipe != nil ? "Swaps it in now" : "Plans it now")
    }

    /// Meal preps (Tommy, 11/12): a portion of a batch, made or still to make.
    @ViewBuilder
    private var mealPrepSection: some View {
        let options = Batches.options(for: target.day, batches: store.batches, pantry: store.pantry, plan: store.plan,
                                      replacing: current?.id)
        if !options.isEmpty {
            Section {
                ForEach(options) { option in
                    Button {
                        if let recipe = Batches.meal(option, slot: target.slot, day: target.day,
                                                     household: WeekDraftOptions.load(.standard).servings) {
                            pick(recipe, opens: false)
                        }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: option.kind.isMade ? "checkmark.circle.fill" : "frying.pan")
                                .foregroundStyle(option.canUse ? Color.accenttext : Color.muted)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(option.title)
                                    .font(.dm(.headline))
                                    .foregroundStyle(option.canUse ? Color.ink : Color.muted)
                                Text(option.detail)
                                    .font(.dm(.caption))
                                    .foregroundStyle(.muted)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.pressable)
                    .disabled(!option.canUse)
                    .accessibilityHint(option.canUse ? "Plans a portion of it here" : "")
                }
            } header: {
                Text("Meal preps")
            } footer: {
                Text("A portion each, or one for lunch. Nothing more to buy.")
            }
        }
    }

    /// A food has nothing to cook, so it doesn't open a recipe page.
    private func pick(_ recipe: Recipe, opens: Bool = true) {
        do {
            try withLarderAnimation { try swap.apply(recipe, to: target, store: store, ideas: ideas) }
            Feedback.play(.success)
            if opens, let entry = PlanMoves.entry(store.plan, day: target.day, slot: target.slot) { opened(entry) }
            dismiss()
        } catch {
            Feedback.play(.error)
            self.error = "Your plan wasn't changed. Please try again."
        }
    }
}


/// A food row tapped, for the amount sheet.
struct PlanFoodChoice: Identifiable {
    let id: Int
    let food: FoodCandidate
}
