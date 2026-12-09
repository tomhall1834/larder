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

    private var week: [Date] { WeekPlan.days() }
    private var title: String {
        "\(current?.recipe != nil ? "Swap" : "Plan") \(target.day.formatted(.dateTime.weekday(.wide))) \(target.slot.singular)"
    }

    var body: some View {
        NavigationStack {
            List {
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
                    Text("Say what you fancy, like “something with salmon” or “a quick curry”, and Claude suggests three.")
                }
                if asked == nil || !picked.isEmpty, !known.isEmpty {
                    Section("Your meals and recipe book") {
                        ForEach(known, id: \.recipe.id) { option in
                            row(option.recipe, reason: option.reason.title)
                        }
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
            .sheet(isPresented: $logging) {
                LogFoodView(method: .search, meal: Meal(rawValue: target.slot.rawValue)) { dismiss() }
            }
            .task {
                known = MealSwap.known(for: DraftKey(day: Calendar.current.startOfDay(for: target.day), slot: target.slot),
                                       plan: store.plan, savedIdeas: ideas.savedIdeas(pantry: store.pantry),
                                       book: store.recipeBook, pantry: store.pantry,
                                       guide: WeekDraftOptions.load(.standard).guide, week: week, limit: 5)
                if known.count < 3 { await load(wish: nil) }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var askBox: some View {
        HStack(spacing: 8) {
            Image(systemName: "text.bubble")
                .foregroundStyle(.muted)
                .accessibilityHidden(true)
            TextField("What do you fancy?", text: $wish)
                .focused($typing)
                .submitLabel(.go)
                .onSubmit(ask)
                .foregroundStyle(.ink)
                .accessibilityLabel("What do you fancy?")
            if !wish.trimmingCharacters(in: .whitespaces).isEmpty {
                Button("Ask", action: ask)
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

    private func pick(_ recipe: Recipe) {
        do {
            try withLarderAnimation { try swap.apply(recipe, to: target, store: store, ideas: ideas) }
            Feedback.play(.success)
            if let entry = PlanMoves.entry(store.plan, day: target.day, slot: target.slot) { opened(entry) }
            dismiss()
        } catch {
            Feedback.play(.error)
            self.error = "Your plan wasn't changed. Please try again."
        }
    }
}
