import SwiftUI

/// Where a screen opened from the plan should put a meal: a day and slot.
struct PlanTarget: Hashable, Identifiable {
    var day: Date
    var slot: MealSlot
    var id: Self { self }
}

/// Opens a recipe, from an idea or from the plan.
struct RecipeRoute: Hashable {
    var recipe: Recipe
    var planEntry: PlanEntry.ID?
    /// Opens with the Cooked it sheet up, from Today's dinner card (LARD-137).
    var startCooking = false
}

/// "What can I cook?": meal ideas from the pantry, for 2, oldest items first.
/// Unfolded, the cards sit in two columns; inside the unfolded Plan tab it's the right-hand pane.
struct IdeasView: View {
    /// When set (opened from an empty day, or Swap), "Add to plan" goes straight there.
    var target: PlanTarget?
    /// True inside the Plan tab's second column: no back button, compact header.
    var embedded = false

    @Environment(HouseholdStore.self) private var store
    @Environment(\.tabBarsHeight) private var barsHeight
    @Environment(IdeasModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var route: RecipeRoute?
    @State private var added: [Recipe.ID: Date] = [:]
    @State private var saveError: String?
    /// The idea whose full recipe is being fetched so it can go in the plan (LARD-72).
    @State private var adding: Recipe.ID?

    @FocusState private var askFocused: Bool
    private let columns = [GridItem(.adaptive(minimum: 300), spacing: 12, alignment: .top)]

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    header
                    askBox
                    askSection
                    filterChips
                    content
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                // Pushed over a tab, the last card scrolls clear of the bars (Tommy, 14/12).
                .padding(.bottom, barsHeight)
            }
            // Asking puts the keyboard away and scrolls to the answers (Tommy, 09/12).
            .onChange(of: model.asked) { _, asked in
                guard asked != nil else { return }
                askFocused = false
                withAnimation(.larder(reduceMotion)) { proxy.scrollTo(Self.askResultsID, anchor: .top) }
            }
        }
        .background(Color.bg)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(embedded ? .hidden : .automatic, for: .navigationBar)
        .navigationDestination(item: $route) { route in
            RecipeView(route: route)
        }
        .task {
            // Saved ideas if the pantry hasn't changed; otherwise a refresh (LARD-69).
            model.avoidTitles = WeekDrafter.dislikedTitles(store.plan)
            model.open(pantry: store.pantry)
        }
        .onChange(of: store.plan) { model.avoidTitles = WeekDrafter.dislikedTitles(store.plan) }
        .alert("Couldn't add to the plan", isPresented: .constant(saveError != nil)) {
            Button("OK") { saveError = nil }
        } message: {
            Text(saveError ?? "")
        }
    }

    private var header: some View {
        ScreenHeader {
            VStack(alignment: .leading, spacing: 2) {
                Text("What can I cook?")
                    .font(.larderSection)
                    .foregroundStyle(.ink)
                Text(subtitle)
                    .font(.dm(.subheadline))
                    .foregroundStyle(.muted)
            }
            .accessibilityElement(children: .combine)
        } actions: {
            if !store.pantry.isEmpty {
                Button { model.refresh(pantry: store.pantry) } label: {
                    HeaderIcon(systemName: "arrow.clockwise")
                }
                .buttonStyle(.pressable)
                .disabled(model.isLoading)
                .accessibilityLabel("New ideas")
                .accessibilityHint("Asks Claude for fresh ideas")
            }
        }
    }

    // MARK: Ask for a recipe (LARD-78)

    /// Type or dictate (the keyboard's mic) a dish; Return asks.
    private var askBox: some View {
        let text = Binding(get: { model.askText }, set: { model.askText = $0 })
        let empty = model.askText.trimmingCharacters(in: .whitespaces).isEmpty
        return HStack(spacing: 8) {
            Image(systemName: "text.magnifyingglass")
                .foregroundStyle(.muted)
                .accessibilityHidden(true)
            TextField("Ask for a recipe, e.g. sourdough bread", text: text)
                .submitLabel(.search)
                .focused($askFocused)
                .onSubmit { model.ask(pantry: store.pantry) }
                .foregroundStyle(.ink)
                .accessibilityLabel("Ask for a recipe")
            if !empty {
                Button("Ask") { model.ask(pantry: store.pantry) }
                    .font(.dm(.subheadline).weight(.semibold))
                    .foregroundStyle(Color.accenttext)
                    .frame(minWidth: 44, minHeight: 44)
                    .disabled(model.isAsking)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .frame(minHeight: 48)
        .styleCCard(padding: 0)
    }

    private static let askResultsID = "askResults"

    @ViewBuilder
    private var askSection: some View {
        if let asked = model.asked {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("For \u{201C}\(asked)\u{201D}")
                        .font(.dm(.headline))
                        .foregroundStyle(.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button { model.clearAsk() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.dm(.title3))
                            .foregroundStyle(.muted)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel("Close these options")
                }
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(model.askOptions) { option in
                        IdeaCard(recipe: option, pantry: store.pantry, addedOn: added[option.id],
                                 addButton: { addButton(option) },
                                 open: { route = RecipeRoute(recipe: option, planEntry: nil) })
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                    if model.isAsking {
                        ForEach(0..<(model.askOptions.isEmpty ? 3 : 1), id: \.self) { _ in IdeaPlaceholder() }
                    }
                }
                .animation(.larder(reduceMotion), value: model.askOptions.map(\.id))
                if case .failed(let message) = model.askPhase {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(message)
                            .font(.dm(.subheadline))
                            .foregroundStyle(.dangertext)
                        Button("Try again") {
                            if model.askOptions.isEmpty {
                                model.askText = asked
                                model.ask(pantry: store.pantry)
                            } else {
                                model.moreOptions(pantry: store.pantry)
                            }
                        }
                        .frame(minHeight: 44)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.dangertint, in: .rect(cornerRadius: StyleC.radius))
                }
                if !model.askOptions.isEmpty {
                    Button { model.moreOptions(pantry: store.pantry) } label: {
                        Text("More options")
                            .font(.dm(.body).weight(.semibold))
                            .foregroundStyle(.ink)
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .overlay(RoundedRectangle(cornerRadius: StyleC.radius).stroke(Color.ink, lineWidth: 1))
                            .contentShape(.rect)
                    }
                    .buttonStyle(.pressable)
                    .disabled(model.isAsking)
                }
                Text("From your larder")
                    .font(.dm(.headline))
                    .foregroundStyle(.ink)
                    .padding(.top, 8)
            }
            .id(Self.askResultsID)
        }
    }

    /// Shown while the ideas on screen were made for an older pantry.
    private var pantryChangedBanner: some View {
        AdaptiveStack(spacing: 8) {
            Label(model.isLoading ? "Larder changed · updating ideas…" : "Larder changed since these ideas",
                  systemImage: "arrow.triangle.2.circlepath")
                .font(.dm(.subheadline))
                .foregroundStyle(.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !model.isLoading {
                Button("Refresh") { model.refresh(pantry: store.pantry) }
                    .font(.dm(.subheadline).weight(.semibold))
                    .frame(minHeight: 44)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .frame(minHeight: 44)
        .background(Color.infotint, in: .rect(cornerRadius: StyleC.radius))
    }

    private var subtitle: String {
        if let target {
            return "For \(target.day.formatted(.dateTime.weekday(.wide))) \(target.slot.singular) · for \(model.servings)"
        }
        return "For \(model.servings) · using up the oldest items first"
    }

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(IdeaFilter.allCases) { filter in
                    let selected = model.filters.contains(filter)
                    Button {
                        model.toggle(filter, pantry: store.pantry)
                    } label: {
                        Text(filter.title)
                            .font(.dm(.subheadline).weight(selected ? .semibold : .regular))
                            .foregroundStyle(selected ? Color.onaccent : Color.ink)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 36)
                            .background(selected ? Color.hero : Color.surface, in: .capsule)
                            .frame(minHeight: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.pressable)
                    .disabled(store.pantry.isEmpty)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if store.pantry.isEmpty {
            ContentUnavailableView("Nothing in the larder yet", systemImage: "refrigerator",
                                   description: Text("Scan your fridge or add food by hand, then come back for ideas."))
        } else {
            if model.pantryChanged, !model.ideas.isEmpty { pantryChangedBanner }
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(model.ideas) { idea in
                    IdeaCard(recipe: idea, pantry: store.pantry, addedOn: added[idea.id],
                             addButton: { addButton(idea) },
                             open: { route = RecipeRoute(recipe: idea, planEntry: nil) })
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
                if model.isLoading {
                    ForEach(0..<(model.ideas.isEmpty ? 3 : (model.pantryChanged ? 0 : 1)), id: \.self) { _ in IdeaPlaceholder() }
                }
            }
                .animation(.larder(reduceMotion), value: model.ideas.map(\.id))
            if case .failed(let message) = model.phase {
                VStack(alignment: .leading, spacing: 8) {
                    Text(message)
                        .font(.dm(.subheadline))
                        .foregroundStyle(.dangertext)
                    Button("Try again") { model.refresh(pantry: store.pantry) }
                        .frame(minHeight: 44)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.dangertint, in: .rect(cornerRadius: StyleC.radius))
            }
            if !model.ideas.isEmpty {
                Button {
                    model.more(pantry: store.pantry)
                } label: {
                    Text("More ideas")
                        .font(.dm(.body).weight(.semibold))
                        .foregroundStyle(.ink)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .overlay(RoundedRectangle(cornerRadius: StyleC.radius).stroke(Color.ink, lineWidth: 1))
                        .contentShape(.rect)
                }
                .buttonStyle(.pressable)
                .disabled(model.isLoading)
                .padding(.top, 4)
            }
        }
    }

    @ViewBuilder
    private func addButton(_ idea: Recipe) -> some View {
        if adding == idea.id {
            IdeaButtonLabel(title: "Getting the recipe…", prominent: true, busy: true)
        } else if let target {
            Button { add(idea, on: target.day, slot: target.slot) } label: {
                IdeaButtonLabel(title: "Plan for \(target.day.formatted(.dateTime.weekday(.abbreviated)))", prominent: true)
            }
            .buttonStyle(.pressable)
            .disabled(adding != nil)
        } else {
            let days = WeekPlan.days()
            let rows = WeekPlan.rows(store.plan, slot: .dinner, days: days)
            Menu {
                Section("Dinner on…") {
                    ForEach(Array(zip(days, rows)), id: \.0) { day, entry in
                        Button { add(idea, on: day, slot: .dinner) } label: {
                            Text(dayLabel(day))
                            if let entry { Text("Replaces \(entry.title)") }
                        }
                    }
                }
            } label: {
                IdeaButtonLabel(title: "Add to plan", prominent: true)
            }
            .disabled(adding != nil)
        }
    }

    private func dayLabel(_ day: Date) -> String {
        Calendar.current.isDateInToday(day) ? "Today" : day.formatted(.dateTime.weekday(.wide).day())
    }

    /// Plans an idea. A short idea gets its full recipe first, so the plan and shopping list have ingredients.
    private func add(_ idea: Recipe, on day: Date, slot: MealSlot) {
        guard idea.isOutline else { return save(idea, on: day, slot: slot) }
        adding = idea.id
        Task {
            defer { adding = nil }
            do throws(MealIdeasError) {
                let full = try await model.fullRecipe(idea, pantry: store.pantry)
                save(full, on: day, slot: slot)
            } catch {
                saveError = "Couldn't get the recipe, so your plan wasn't changed. \(error.message)"
            }
        }
    }

    private func save(_ idea: Recipe, on day: Date, slot: MealSlot) {
        do {
            try store.addToPlan(MealServings.sized(idea, for: slot, household: WeekDraftOptions.load(.standard).servings),
                                on: day, slot: slot)
            Feedback.play(.success)
            withLarderAnimation { added[idea.id] = day }
            if target != nil { dismiss() }
        } catch {
            Feedback.play(.error)
            saveError = "Your plan wasn't changed. Please try again."
        }
    }
}

private struct IdeaCard<AddButton: View>: View {
    let recipe: Recipe
    let pantry: [PantryItem]
    let addedOn: Date?
    @ViewBuilder var addButton: () -> AddButton
    var open: () -> Void

    var body: some View {
        let need = RecipeMatching.needLine(for: recipe, in: pantry)
        VStack(alignment: .leading, spacing: 6) {
            Button(action: open) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(recipe.title)
                        .font(.serif(.headline))
                        .foregroundStyle(.ink)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.pressable)

            if let facts = [recipe.timeAndKcal, recipe.difficulty].compactMap({ $0 }).nonEmptyJoined {
                Text(facts)
                    .font(.dm(.subheadline))
                    .foregroundStyle(.muted)
            }

            if let pitch = recipe.pitch {
                Text(pitch)
                    .font(.dm(.subheadline))
                    .foregroundStyle(.ink)
            }
            if let uses = RecipeMatching.usesLine(for: recipe, in: pantry) {
                Text(uses)
                    .font(.dm(.subheadline))
                    .foregroundStyle(.accenttext)
            }
            Text(need)
                .font(.dm(.subheadline))
                .foregroundStyle(need == "Nothing to buy" ? Color.accenttext : Color.dangertext)
            if let addedOn {
                Label("In the plan for \(addedOn.formatted(.dateTime.weekday(.wide)))", systemImage: "checkmark.circle.fill")
                    .font(.dm(.footnote).weight(.semibold))
                    .foregroundStyle(.accenttext)
            }
            HStack(spacing: 8) {
                addButton()
                Button(action: open) {
                    IdeaButtonLabel(title: "Recipe", prominent: false)
                }
                .buttonStyle(.pressable)
            }
            .padding(.top, 4)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .styleCCard(padding: 0)
    }
}

private struct IdeaButtonLabel: View {
    let title: String
    let prominent: Bool
    var busy = false

    var body: some View {
        HStack(spacing: 6) {
            if busy { ProgressView().controlSize(.small).tint(Color.accenttext) }
            Text(title)
        }
            .font(.dm(.subheadline).weight(.semibold))
            .foregroundStyle(prominent ? Color.accenttext : Color.ink)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(prominent ? Color.accenttint : Color.clear, in: .rect(cornerRadius: StyleC.radius))
            .overlay {
                if !prominent { RoundedRectangle(cornerRadius: StyleC.radius).stroke(Color.line, lineWidth: 1) }
            }
            .contentShape(.rect)
    }
}

/// Grey card shown while Claude is thinking.
private struct IdeaPlaceholder: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            RoundedRectangle(cornerRadius: 6).fill(Color.seg).frame(height: 20).padding(.trailing, 60)
            RoundedRectangle(cornerRadius: 6).fill(Color.seg).frame(height: 14).padding(.trailing, 20)
            RoundedRectangle(cornerRadius: 6).fill(Color.seg).frame(height: 14).padding(.trailing, 120)
            RoundedRectangle(cornerRadius: StyleC.radius).fill(Color.seg).frame(height: 44).padding(.top, 4)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .styleCCard(padding: 0)
        .accessibilityLabel("Thinking of ideas")
    }
}

#Preview("Ideas · light") {
    NavigationStack { IdeasView() }
        .environment(HouseholdStore.preview())
        .environment(IdeasModel(service: FixtureMealIdeasService(delay: .zero)))
        .environment(HealthModel.preview())
        .preferredColorScheme(.light)
}

#Preview("Ideas · dark") {
    NavigationStack { IdeasView() }
        .environment(HouseholdStore.preview())
        .environment(IdeasModel(service: FixtureMealIdeasService(delay: .zero)))
        .environment(HealthModel.preview())
        .preferredColorScheme(.dark)
}

private extension [String] {
    var nonEmptyJoined: String? { isEmpty ? nil : joined(separator: " · ") }
}
