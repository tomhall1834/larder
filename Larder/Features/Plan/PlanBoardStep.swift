import SwiftUI

/// Step 5: the kept ideas and the days. Drag an idea onto a meal, or tap one then tap a meal.
/// "Plan for me" asks Claude to fill the empty ones. Unfolded, the ideas sit beside the days.
struct PlanBoardStep: View {
    @Bindable var model: PlanFlowModel
    var onSaved: (Int) -> Void

    @Environment(HouseholdStore.self) private var store
    @Environment(IdeasModel.self) private var ideasModel
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Tap to place: the idea picked in the list.
    @State private var selected: UUID?

    var body: some View {
        Group {
            if sizeClass == .regular {
                HStack(alignment: .top, spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            PlanStepHeader(step: .board, detail: hint)
                            ideaList(axis: .vertical)
                        }
                        .padding(20)
                    }
                    .frame(width: 340)
                    Divider()
                    ScrollView { days.padding(20) }
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        PlanStepHeader(step: .board, detail: hint)
                        ScrollView(.horizontal) {
                            ideaList(axis: .horizontal)
                                .padding(.vertical, 2)
                        }
                        .scrollIndicators(.hidden)
                        days
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                }
            }
        }
        .animation(.larder(reduceMotion), value: model.board)
        .safeAreaInset(edge: .bottom) { bar.dynamicTypeSize(...DynamicTypeSize.accessibility1) }
    }

    private var hint: String {
        "Drag an idea onto a meal, or tap one then tap a meal. Or let Claude do it with Plan for me, then move things round."
    }

    // MARK: Ideas

    @ViewBuilder
    private func ideaList(axis: Axis) -> some View {
        let layout = axis == .horizontal ? AnyLayout(HStackLayout(alignment: .top, spacing: 8)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
        layout {
            ForEach(model.kept) { idea in
                Button {
                    selected = selected == idea.id ? nil : idea.id
                    Feedback.play(.tick)
                } label: {
                    PlanBoardIdea(idea: idea, uses: model.board.uses(idea.id), left: left(idea), selected: selected == idea.id)
                }
                .buttonStyle(.pressable)
                    .frame(width: axis == .horizontal ? 200 : nil)
                    .draggable(idea.id.uuidString) {
                        Text(idea.recipe.title)
                            .font(.dm(.subheadline).weight(.semibold))
                            .padding(10)
                            .background(Color.surface, in: .rect(cornerRadius: StyleC.radius))
                    }
                    .accessibilityAddTraits(selected == idea.id ? .isSelected : [])
                    .accessibilityHint("Picks this idea, then tap a meal to put it there")
            }
        }
    }

    // MARK: Days

    private var days: some View {
        let meals = Dictionary(model.board.meals(household: model.setup.servings).map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 16, alignment: .top)], alignment: .leading, spacing: 16) {
            ForEach(model.setup.days(), id: \.self) { day in
                VStack(alignment: .leading, spacing: 6) {
                    Text(Calendar.current.isDateInToday(day) ? "Today" : day.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)))
                        .font(.dm(.headline))
                        .foregroundStyle(.ink)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(model.setup.chosenSlots) { slot in
                        let key = DraftKey(day: day, slot: slot)
                        cell(key, meal: meals[key])
                    }
                }
            }
        }
    }

    private func cell(_ key: DraftKey, meal: BoardMeal?) -> some View {
        let placement = model.board.placements[key]
        let idea = placement.flatMap { model.idea($0.idea) }
        let planned = WeekDraftOptions.planned(store.plan, key.day, key.slot, .current)
        return PlanBoardCell(key: key, title: idea?.recipe.title, detail: detail(meal, idea: idea),
                             planned: placement == nil ? planned?.title : nil,
                             skipped: model.board.skipped.contains(key),
                             placing: selected.flatMap { model.idea($0)?.recipe.title }) {
            menu(key, placement: placement)
        } tap: {
            guard let picked = selected else { return }
            model.place(picked, on: key)
            Feedback.play(.success)
            // A batch stays picked until its portions are all on meals.
            if let idea = model.idea(picked), idea.prep, (left(idea) ?? 0) < 1 { selected = nil }
        }
        .dropDestination(for: String.self) { items, _ in
            guard let id = items.first.flatMap(UUID.init(uuidString:)), model.idea(id) != nil else { return false }
            model.place(id, on: key)
            Feedback.play(.success)
            return true
        }
    }

    private func left(_ idea: PlanIdea) -> Int? { model.board.portionsLeft(idea, household: model.setup.servings) }

    /// What a placed meal means: cooked here for how many, or eaten from an earlier cook.
    private func detail(_ meal: BoardMeal?, idea: PlanIdea?) -> String? {
        guard let meal, let idea else { return nil }
        if let cook = meal.cookedAt {
            let day = cook.day.formatted(.dateTime.weekday(.wide))
            let from = idea.prep ? "From the batch made \(day)" : "Leftovers from \(day) \(cook.slot.singular)"
            return meal.daysLater > PlanBoard.fridgeDays ? from + " · freeze it" : from
        }
        let extra = meal.servings - MealServings.servings(for: meal.key.slot, household: model.setup.servings)
        if idea.prep {
            let made = max(idea.portions, meal.servings)
            let spare = made - meal.servings
            return "Make the batch here · \(made) portions" + (spare > 0 ? ", \(spare) not on a meal yet" : ", all on meals")
        }
        return extra > 0 ? "Cook for \(meal.servings), with leftovers" : nil
    }

    @ViewBuilder
    private func menu(_ key: DraftKey, placement: Placement?) -> some View {
        if let placement {
            moveMenu(key)
            if let idea = model.idea(placement.idea), idea.prep, !placement.fromEarlier, let spare = left(idea), spare > 0 {
                ForEach(model.setup.chosenSlots) { slot in
                    if spare >= MealServings.servings(for: slot, household: model.setup.servings),
                       model.setup.keys().contains(where: { $0.slot == slot && $0 > key && model.board.placements[$0] == nil && !model.board.skipped.contains($0) }) {
                        Button("Put the spare portions on \(slot.title.lowercased())") {
                            model.board.fillRest(idea, into: model.setup.keys().filter { $0.slot == slot && $0 > key }, household: model.setup.servings)
                        }
                    }
                }
            }
            if model.board.canEatFromEarlier(key) {
                Button(placement.fromEarlier ? "Cook it fresh here" : "Eat from the earlier cook") {
                    model.board.setFromEarlier(key, !placement.fromEarlier)
                }
            }
            if key.slot == .dinner, !placement.fromEarlier, let lunch = PlanBoard.nextLunch(after: key),
               model.setup.keys().contains(lunch), model.board.placements[lunch] == nil {
                Button("Leftovers for tomorrow's lunch") { model.board.leftovers(from: key, into: lunch) }
            }
            Button("Take it off", role: .destructive) { model.board.remove(key) }
        } else {
            let fitting = model.kept.filter { $0.slot == key.slot }
            ForEach(fitting.isEmpty ? model.kept : fitting) { idea in
                Button(idea.recipe.title) { model.place(idea.id, on: key) }
            }
            // A batch's spare portions fit any later meal, lunches especially.
            ForEach(model.kept.filter { spareFits($0, key) && !fitting.contains($0) }) { idea in
                Button("\(idea.recipe.title) · \(left(idea) ?? 0) spare") { model.place(idea.id, on: key) }
            }
            if let dinner = previousDinner(key) {
                Button("Leftovers of last night's dinner") { model.board.leftovers(from: dinner, into: key) }
            }
        }
        if model.board.skipped.contains(key) {
            Button("Plan this meal") { model.board.unskip(key) }
        } else {
            Button("Leave it empty") { model.board.skip(key) }
        }
    }

    /// "Move to": the same meal on another day, swapping with what's there.
    @ViewBuilder
    private func moveMenu(_ key: DraftKey) -> some View {
        Menu("Move to") {
            ForEach(model.setup.days().filter { $0 != key.day }, id: \.self) { day in
                let target = DraftKey(day: day, slot: key.slot)
                let there = model.board.placements[target].flatMap { model.idea($0.idea)?.recipe.title }
                Button {
                    model.board.move(from: key, to: target)
                    Feedback.play(.move)
                } label: {
                    Text(day.formatted(.dateTime.weekday(.wide)))
                    Text(there.map { "Swaps with \($0)" } ?? "Empty")
                }
            }
        }
    }

    private func spareFits(_ idea: PlanIdea, _ key: DraftKey) -> Bool {
        guard let spare = left(idea), spare >= MealServings.servings(for: key.slot, household: model.setup.servings),
              let cook = model.board.placements.filter({ $0.value.idea == idea.id && !$0.value.fromEarlier }).map(\.key).max()
        else { return false }
        return cook < key
    }

    private func previousDinner(_ lunch: DraftKey) -> DraftKey? {
        guard lunch.slot == .lunch, let day = Calendar.current.date(byAdding: .day, value: -1, to: lunch.day) else { return nil }
        let dinner = DraftKey(day: Calendar.current.startOfDay(for: day), slot: .dinner)
        guard let placement = model.board.placements[dinner], !placement.fromEarlier else { return nil }
        return dinner
    }

    // MARK: Bar

    private var bar: some View {
        VStack(spacing: 6) {
            if let message = model.message { PlanMessage(text: message) }
            HStack(spacing: 10) {
                Button {
                    Task { await model.planForMe(plan: store.plan) }
                } label: {
                    HStack(spacing: 6) {
                        if model.arranging { ProgressView() } else { Image(systemName: "sparkles") }
                        Text(model.arranging ? "Planning…" : "Plan for me")
                    }
                    .font(.dm(.body).weight(.semibold))
                    .foregroundStyle(.ink)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .overlay { RoundedRectangle(cornerRadius: StyleC.radius).stroke(Color.ink, lineWidth: 1) }
                    .contentShape(.rect)
                }
                .disabled(model.arranging || model.saving)
                .accessibilityHint("Claude puts the ideas on the empty meals")
                Button {
                    Task {
                        if let count = await model.save(store: store, pantry: store.pantry, fullRecipe: { recipe, pantry throws(MealIdeasError) in
                            try await ideasModel.fullRecipe(recipe, pantry: pantry)
                        }) {
                            Feedback.play(.success)
                            model.reset()
                            onSaved(count)
                        } else {
                            Feedback.play(.error)
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        if model.saving { ProgressView().tint(Color.onaccent) }
                        Text(model.saving ? "Getting recipes…" : "Save · \(model.mealCount) meal\(model.mealCount == 1 ? "" : "s")")
                    }
                    .font(.dm(.body).weight(.semibold))
                    .foregroundStyle(Color.onaccent)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(model.mealCount > 0 && !model.saving ? Color.accent : Color.muted, in: .rect(cornerRadius: StyleC.radius))
                    .contentShape(.rect)
                }
                .disabled(model.mealCount == 0 || model.saving || model.arranging)
                .accessibilityHint("Puts these meals in the plan and builds the shopping list")
            }
            .buttonStyle(.pressable)
            Button("Back to ideas") { model.go(to: .ideas) }
                .font(.dm(.subheadline).weight(.semibold))
                .frame(minHeight: 44)
                .disabled(model.saving)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(Color.bg)
    }
}

/// A kept idea in the list on the board, with how many meals it's on.
struct PlanBoardIdea: View {
    let idea: PlanIdea
    let uses: Int
    /// Meal prep: portions not on a meal yet.
    var left: Int? = nil
    let selected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(idea.recipe.title)
                .font(.dm(.subheadline).weight(.semibold))
                .foregroundStyle(selected ? Color.onaccent : Color.ink)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Text(status)
                .font(.dm(.caption))
                .foregroundStyle(selected ? Color.onaccent.opacity(0.85) : Color.muted)
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 60, alignment: .topLeading)
        .background(selected ? Color.hero : Color.surface, in: .rect(cornerRadius: StyleC.radius))
        .overlay {
            RoundedRectangle(cornerRadius: StyleC.radius)
                .stroke(selected ? Color.accentline : (uses == 0 ? Color.accentline.opacity(0.6) : Color.clear), lineWidth: selected ? 2 : 1)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private var status: String {
        if idea.prep {
            let kind = "\(idea.slot.label) · meal prep, \(idea.portions) portions"
            guard uses > 0, let left else { return kind + " · not on a day" }
            return left > 0 ? kind + " · \(left) spare" : kind + " · all on meals"
        }
        return uses == 0 ? idea.slot.label + " · not on a day" : idea.slot.label + " · on \(uses) meal\(uses == 1 ? "" : "s")"
    }
}

/// One meal on one day: empty, planned already, left empty, or an idea.
struct PlanBoardCell<Menu: View>: View {
    let key: DraftKey
    let title: String?
    let detail: String?
    /// Already in the plan; stays unless something is put on it.
    let planned: String?
    let skipped: Bool
    /// Tap to place: the idea that will go here.
    let placing: String?
    @ViewBuilder var menu: () -> Menu
    var tap: () -> Void

    var body: some View {
        Group {
            if placing != nil, title == nil {
                Button(action: tap) { content }
                    .buttonStyle(.pressable)
                    .accessibilityHint("Puts \(placing ?? "it") here")
            } else {
                SwiftUI.Menu { menu() } label: { content }
                    .buttonStyle(.pressable)
            }
        }
        .accessibilityLabel(accessibilityText)
    }

    private var content: some View {
        HStack(alignment: .top, spacing: 10) {
            Text(key.slot.label)
                .font(.dm(.caption).weight(.semibold))
                .foregroundStyle(.muted)
                .frame(width: 70, alignment: .leading)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(mainText)
                    .font(.dm(.subheadline).weight(title != nil ? .semibold : .regular))
                    .foregroundStyle(title != nil || planned != nil ? Color.ink : Color.muted)
                    .multilineTextAlignment(.leading)
                if let sub {
                    Text(sub)
                        .font(.dm(.caption))
                        .foregroundStyle(title != nil ? Color.accenttext : Color.muted)
                        .multilineTextAlignment(.leading)
                }
            }
            Spacer(minLength: 4)
            if title != nil || planned != nil {
                Image(systemName: "ellipsis")
                    .foregroundStyle(.muted)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .background(title != nil ? Color.surface : Color.clear, in: .rect(cornerRadius: StyleC.radius))
        .overlay {
            RoundedRectangle(cornerRadius: StyleC.radius)
                .stroke(placing != nil && title == nil ? Color.accentline : Color.muted.opacity(0.4),
                        style: StrokeStyle(lineWidth: placing != nil && title == nil ? 1.5 : 1, dash: title == nil ? [4] : []))
        }
        .contentShape(.rect)
    }

    private var mainText: String {
        if let title { return title }
        if let planned { return planned }
        if skipped { return "Left empty" }
        if let placing { return "Put \(placing) here" }
        return "Drop a meal here"
    }

    private var sub: String? {
        if title != nil { return detail }
        if planned != nil { return "Already planned" }
        return nil
    }

    private var accessibilityText: String {
        "\(key.day.formatted(.dateTime.weekday(.wide))) \(key.slot.singular): \(mainText)" + (sub.map { ", \($0)" } ?? "")
    }
}

#Preview("Board · light") {
    let model = PlanFlowModel(service: FixturePlanIdeasService(delay: .zero))
    model.step = .board
    model.setup.slots = [.lunch, .dinner]
    model.setup.length = 4
    return NavigationStack { PlanBoardStep(model: model) { _ in } }
        .task {
            await model.loadIdeas(pantry: [], plan: [])
            await model.planForMe(plan: [])
        }
        .environment(HouseholdStore.preview(withPlan: false))
        .environment(IdeasModel(service: FixtureMealIdeasService(delay: .zero)))
        .preferredColorScheme(.light)
}

#Preview("Board · dark") {
    let model = PlanFlowModel(service: FixturePlanIdeasService(delay: .zero))
    model.step = .board
    model.setup.slots = [.dinner]
    model.setup.length = 5
    return NavigationStack { PlanBoardStep(model: model) { _ in } }
        .task { await model.loadIdeas(pantry: [], plan: []) }
        .environment(HouseholdStore.preview(withPlan: false))
        .environment(IdeasModel(service: FixtureMealIdeasService(delay: .zero)))
        .preferredColorScheme(.dark)
}
