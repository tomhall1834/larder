import SwiftUI

/// Step 4: a list of ideas, not on a day yet. Tap one to drop it, ask for more, or add your own.
struct PlanIdeasStep: View {
    @Bindable var model: PlanFlowModel

    @Environment(HouseholdStore.self) private var store
    @Environment(IdeasModel.self) private var ideasModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// "More ideas", with an optional "anything in particular?".
    @State private var asking: MealSlot?
    @State private var wish = ""
    @State private var adding: MealSlot?

    private let columns = [GridItem(.adaptive(minimum: 300), spacing: 12, alignment: .top)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PlanStepHeader(step: .ideas, detail: "Nothing's on a day yet. Tap any you don't fancy to drop them. Hold one to make it meal prep or cook it fresh.")
                if let message = model.message {
                    PlanMessage(text: message, retry: model.ideas.isEmpty ? { Task { await load() } } : nil)
                }
                if model.loadingIdeas {
                    loadingCard
                } else {
                    ForEach(model.setup.chosenSlots) { slot in section(slot) }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .animation(.larder(reduceMotion), value: model.ideas.map(\.kept))
        }
        .task { await load() }
        .safeAreaInset(edge: .bottom) {
            PlanStepBar(back: { model.go(to: .request) },
                        next: "Next · \(model.kept.count) kept",
                        enabled: !model.kept.isEmpty && !model.loadingIdeas,
                        why: !model.loadingIdeas && model.kept.isEmpty ? "Keep at least one idea." : nil) {
                Feedback.play(.tap)
                withAnimation(.larder(reduceMotion)) { model.go(to: .board) }
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
        .alert(asking.map { "More \($0.singular) ideas" } ?? "More ideas", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } })) {
            TextField("e.g. something with salmon", text: $wish)
            Button("Get ideas") {
                guard let slot = asking else { return }
                let text = wish
                wish = ""
                Task { await model.moreIdeas(for: slot, wish: text, pantry: store.pantry) }
            }
            Button("Cancel", role: .cancel) { wish = "" }
        } message: {
            Text("Anything in particular? Leave it blank for a mix.")
        }
        .sheet(item: $adding) { slot in
            PickRecipeSheet(slot: slot, choices: ownChoices(for: slot)) { recipe in
                model.addOwn(recipe, slot: slot)
                Feedback.play(.success)
            }
        }
    }

    private func load() async {
        await model.loadIdeas(pantry: store.pantry, plan: store.plan)
    }

    private var loadingCard: some View {
        let total = model.setup.chosenSlots.reduce(0) { $0 + PlanIdeaCount.toAsk(meals: model.needed($1, plan: store.plan)) }
        return VStack(spacing: 10) {
            ProgressView().controlSize(.large)
            Text("Getting \(total) ideas…")
                .font(.dm(.headline))
                .foregroundStyle(.ink)
            Text("Using what's in first, and what you said you're after.")
                .font(.dm(.subheadline))
                .foregroundStyle(.muted)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .styleCCard(padding: 0)
        .accessibilityElement(children: .combine)
    }

    private func section(_ slot: MealSlot) -> some View {
        let ideas = model.ideas(for: slot)
        let kept = ideas.filter(\.kept).count
        let needed = model.needed(slot, plan: store.plan)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(slot.title)
                    .font(.dm(.headline))
                    .foregroundStyle(.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Text(needed > 0 ? "Need about \(needed) · \(kept) kept" : "\(kept) kept")
                    .font(.dm(.subheadline))
                    .foregroundStyle(kept < needed ? Color.warntext : Color.muted)
            }
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(ideas) { idea in
                    PlanIdeaCard(idea: idea) {
                        model.toggleKeep(idea.id)
                        Feedback.play(.tick)
                    } setPrep: { model.setPrep(idea.id, portions: $0) }
                }
            }
            HStack(spacing: 10) {
                Button { asking = slot } label: {
                    HStack(spacing: 6) {
                        if model.loadingMore == slot { ProgressView() } else { Image(systemName: "sparkles") }
                        Text("More ideas")
                    }
                    .font(.dm(.subheadline).weight(.semibold))
                    .foregroundStyle(.accenttext)
                    .frame(minHeight: 44)
                }
                .disabled(model.loadingMore != nil)
                Button { adding = slot } label: {
                    Label("Add your own", systemImage: "plus")
                        .font(.dm(.subheadline).weight(.semibold))
                        .foregroundStyle(.accenttext)
                        .frame(minHeight: 44)
                }
            }
            .buttonStyle(.pressable)
        }
    }

    /// Meals cooked before, the recipe book and saved ideas. Things to avoid are never offered.
    private func ownChoices(for slot: MealSlot) -> [(recipe: Recipe, reason: DraftReason)] {
        var seen = Set(model.ideas(for: slot).map { WeekDrafter.key($0.recipe.title) })
        let cooked = WeekDrafter.favourites(from: store.plan).map { ($0, $0.rating == .up ? DraftReason.liked : DraftReason.favourite) }
        let book = store.recipeBook.map { ($0, DraftReason.book) }
        let saved = ideasModel.savedIdeas(pantry: store.pantry).map { ($0, DraftReason.usesStock) }
        let all = (cooked + book + saved)
            .filter { !model.setup.guide.avoids($0.0, pantry: store.pantry) && seen.insert(WeekDrafter.key($0.0.title)).inserted }
            .map { (recipe: $0.0, reason: $0.1) }
        return all.filter { $0.recipe.fits(slot) } + all.filter { !$0.recipe.fits(slot) }
    }
}

/// One idea: tap to keep or drop.
struct PlanIdeaCard: View {
    let idea: PlanIdea
    var toggle: () -> Void
    /// Portions for meal prep, or nil to cook it fresh.
    var setPrep: (Int?) -> Void

    var body: some View {
        Button(action: toggle) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 10) {
                    Text(idea.recipe.title)
                        .font(.dm(.body).weight(.semibold))
                        .strikethrough(!idea.kept)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    Image(systemName: idea.kept ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(idea.kept ? Color.accenttext : Color.muted)
                        .accessibilityHidden(true)
                }
                if let pitch = idea.recipe.pitch {
                    Text(pitch)
                        .font(.dm(.subheadline))
                        .foregroundStyle(.ink2)
                        .multilineTextAlignment(.leading)
                }
                PlanIdeaTags(idea: idea)
                if let buy = idea.recipe.toBuy, !buy.isEmpty {
                    Text("Buy: " + buy.joined(separator: ", "))
                        .font(.dm(.footnote))
                        .foregroundStyle(.muted)
                        .multilineTextAlignment(.leading)
                }
            }
            .foregroundStyle(.ink)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(idea.kept ? Color.surface : Color.bg, in: .rect(cornerRadius: StyleC.radius))
            .overlay {
                RoundedRectangle(cornerRadius: StyleC.radius)
                    .stroke(idea.kept ? Color.accentline : Color.muted.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: idea.kept ? [] : [4]))
            }
            .opacity(idea.kept ? 1 : 0.6)
            .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .accessibilityValue(idea.kept ? "Kept" : "Dropped")
        .accessibilityHint(idea.kept ? "Drops this idea" : "Keeps this idea")
        .contextMenu { prepMenu }
        .accessibilityActions { prepMenu }
    }

    @ViewBuilder
    private var prepMenu: some View {
        if idea.prep {
            Button("Cook it fresh instead") { setPrep(nil) }
        }
        ForEach(Array(stride(from: 2, through: PlanIdea.maxPortions, by: 2)), id: \.self) { portions in
            if !(idea.prep && idea.portions == portions) {
                Button("Meal prep: \(portions) portions") { setPrep(portions) }
            }
        }
    }
}

/// Time, calories, and meal prep or your own pick.
struct PlanIdeaTags: View {
    let idea: PlanIdea

    var body: some View {
        FlowLayout(spacing: 6) {
            if let line = idea.recipe.timeAndKcal {
                Text(line)
                    .font(.dm(.footnote))
                    .foregroundStyle(.muted)
            }
            if idea.prep {
                tag("Meal prep · \(idea.portions) portions", systemImage: "square.stack")
            }
            if idea.source == .yours {
                tag("Your pick", systemImage: "heart")
            }
        }
    }

    private func tag(_ text: String, systemImage: String) -> some View {
        Label(text, systemImage: systemImage)
            .font(.dm(.caption).weight(.semibold))
            .foregroundStyle(.accenttext)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color.accenttint, in: .capsule)
    }
}

/// A warning under a step, with Try again when there's nothing to show.
struct PlanMessage: View {
    let text: String
    var retry: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(text, systemImage: "exclamationmark.circle")
                .font(.dm(.subheadline))
                .foregroundStyle(.ink)
            if let retry {
                Button("Try again", action: retry)
                    .font(.dm(.subheadline).weight(.semibold))
                    .foregroundStyle(.accenttext)
                    .frame(minHeight: 44)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.warntint, in: .rect(cornerRadius: StyleC.radius))
    }
}

/// Every meal Larder knows of, to add to the ideas.
struct PickRecipeSheet: View {
    let slot: MealSlot
    let choices: [(recipe: Recipe, reason: DraftReason)]
    var choose: (Recipe) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    private var filtered: [(recipe: Recipe, reason: DraftReason)] {
        let text = search.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? choices : choices.filter { $0.recipe.title.localizedCaseInsensitiveContains(text) }
    }

    var body: some View {
        NavigationStack {
            List {
                if choices.isEmpty {
                    Text("No meals yet. Cook something, or get ideas from your larder first.")
                        .foregroundStyle(.muted)
                }
                ForEach(filtered, id: \.recipe.id) { choice in
                    Button {
                        choose(choice.recipe)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(choice.recipe.title).foregroundStyle(.ink)
                            Text(choice.reason.title + (choice.recipe.timeAndKcal.map { " · " + $0 } ?? "")
                                 + (choice.recipe.fits(slot) ? "" : " · not usually a \(slot.singular)"))
                                .font(.dm(.caption)).foregroundStyle(.muted)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.pressable)
                }
            }
            .searchable(text: $search, prompt: "Search meals")
            .scrollContentBackground(.hidden)
            .background(Color.bg)
            .navigationTitle("Add a \(slot.singular)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }
}

#Preview("Ideas · light") {
    let model = PlanFlowModel(service: FixturePlanIdeasService(delay: .zero))
    model.step = .ideas
    model.setup.slots = [.lunch, .dinner]
    model.setup.styles = [.lunch: .prep]
    return NavigationStack { PlanIdeasStep(model: model) }
        .environment(HouseholdStore.preview(withPlan: true))
        .environment(IdeasModel(service: FixtureMealIdeasService(delay: .zero)))
        .preferredColorScheme(.light)
}

#Preview("Ideas · dark") {
    let model = PlanFlowModel(service: FixturePlanIdeasService(delay: .zero))
    model.step = .ideas
    return NavigationStack { PlanIdeasStep(model: model) }
        .environment(HouseholdStore.preview(withPlan: true))
        .environment(IdeasModel(service: FixtureMealIdeasService(delay: .zero)))
        .preferredColorScheme(.dark)
}
