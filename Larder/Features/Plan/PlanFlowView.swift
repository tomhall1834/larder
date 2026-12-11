import SwiftUI

/// "Plan my week", redesigned (Tommy, 11/12). Five steps: when, how you cook, what you're after,
/// pick ideas, put them on days. Nothing goes in the plan until Save. The model lives on the Plan
/// tab, so folding or unfolding the Duo keeps every answer.
struct PlanFlowView: View {
    @Bindable var model: PlanFlowModel
    /// Called after Save with how many things are on the shopping list for the plan.
    var onSaved: (Int) -> Void

    @Environment(HouseholdStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// One of the extra preference cards, when open.
    @State private var question: WeekQuestion?

    var body: some View {
        NavigationStack {
            Group {
                if let question {
                    WeekQuestionView(guide: $model.setup.guide, question: question, suggestions: useSuggestions) { next in
                        self.question = next
                        model.remember()
                    }
                } else {
                    switch model.step {
                    case .when: PlanStepPage(step: .when, detail: "Pick a start day and how long to plan for.") { when } bar: { whenBar }
                    case .cooking: PlanStepPage(step: .cooking, detail: "For each meal: something fresh each time, a batch to eat over a few days, or some of each.") { cooking } bar: { cookingBar }
                    case .request: PlanStepPage(step: .request, detail: "In your own words, as much as you like. The ideas follow it closely.") { request } bar: { requestBar }
                    case .ideas: PlanIdeasStep(model: model)
                    case .board: PlanBoardStep(model: model) { count in
                        dismiss()
                        onSaved(count)
                    }
                    }
                }
            }
            .background(Color.bg)
            .navigationTitle("Plan my week")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        model.reset()
                        dismiss()
                    }
                    .accessibilityHint("Closes without changing your plan")
                }
            }
        }
        .interactiveDismissDisabled(model.step >= .ideas)
    }

    // MARK: 1. When

    private var today: Date { Calendar.current.startOfDay(for: .now) }

    private var when: some View {
        VStack(alignment: .leading, spacing: 20) {
            group("START") {
                DatePicker("Start on", selection: $model.setup.start,
                           in: today...(Calendar.current.date(byAdding: .day, value: 60, to: today) ?? today),
                           displayedComponents: .date)
                    .font(.dm(.body))
                    .foregroundStyle(.ink)
                    .tint(.accent)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 50)
                    .styleCCard(padding: 0)
                FlowLayout(spacing: 6) {
                    ForEach(startChoices, id: \.date) { choice in
                        WeekChip(title: choice.title, selected: Calendar.current.isDate(model.setup.start, inSameDayAs: choice.date)) {
                            model.setup.start = choice.date
                        }
                    }
                }
            }
            group("HOW LONG") {
                Stepper("\(model.setup.length) day\(model.setup.length == 1 ? "" : "s")", value: $model.setup.length, in: 1...PlanSetup.maxDays)
                    .font(.dm(.body))
                    .foregroundStyle(.ink)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 50)
                    .styleCCard(padding: 0)
                FlowLayout(spacing: 6) {
                    ForEach([3, 5, 7, 14], id: \.self) { days in
                        WeekChip(title: days == 7 ? "A week" : days == 14 ? "Two weeks" : "\(days) days",
                                 selected: model.setup.length == days) { model.setup.length = days }
                    }
                }
                Text(model.setup.rangeText())
                    .font(.dm(.subheadline))
                    .foregroundStyle(.muted)
            }
            group("WHICH MEALS") {
                HStack(spacing: 8) {
                    ForEach(MealSlot.allCases) { slot in
                        WeekChip(title: slot.label, selected: model.setup.slots.contains(slot)) {
                            if model.setup.slots.contains(slot) { model.setup.slots.remove(slot) } else { model.setup.slots.insert(slot) }
                        }
                    }
                }
            }
            group("SERVINGS") {
                Stepper("For \(model.setup.servings)", value: $model.setup.servings, in: 1...12)
                    .font(.dm(.body))
                    .foregroundStyle(.ink)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 50)
                    .styleCCard(padding: 0)
                Text("Lunches are for one.")
                    .font(.dm(.footnote))
                    .foregroundStyle(.muted)
            }
            let planned = model.setup.keys().count - model.setup.open(plan: store.plan).count
            if planned > 0 {
                Text(planned == 1 ? "1 meal in these days is already planned. It stays unless you put something else on it."
                     : "\(planned) meals in these days are already planned. They stay unless you put something else on them.")
                    .font(.dm(.subheadline))
                    .foregroundStyle(.ink)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.accenttint, in: .rect(cornerRadius: StyleC.radius))
            }
        }
    }

    private var startChoices: [(title: String, date: Date)] {
        let calendar = Calendar.current
        var choices = [("Today", today)]
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) { choices.append(("Tomorrow", tomorrow)) }
        if let monday = calendar.nextDate(after: today, matching: DateComponents(weekday: 2), matchingPolicy: .nextTime),
           !choices.contains(where: { calendar.isDate($0.1, inSameDayAs: monday) }) {
            choices.append(("Monday", calendar.startOfDay(for: monday)))
        }
        return choices
    }

    private var whenBar: some View {
        PlanStepBar(next: "Next", enabled: !model.setup.slots.isEmpty,
                    why: model.setup.slots.isEmpty ? "Pick at least one meal." : nil) { advance(to: .cooking) }
    }

    // MARK: 2. Cooking

    private var cooking: some View {
        VStack(alignment: .leading, spacing: 24) {
            ForEach(model.setup.chosenSlots) { slot in
                cookingChoice(slot)
            }
        }
    }

    private func cookingChoice(_ slot: MealSlot) -> some View {
        let open = model.openCount(slot, plan: store.plan)
        let style = model.setup.style(slot)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(slot.title)
                    .font(.dm(.headline))
                    .foregroundStyle(.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Text(open == 0 ? "All planned" : "\(open) to plan")
                    .font(.dm(.subheadline))
                    .foregroundStyle(.muted)
            }
            ForEach(CookStyle.allCases) { option in
                let on = style == option
                Button {
                    model.setup.styles[slot] = option
                    Feedback.play(.tick)
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(option.title)
                                .font(.dm(.body).weight(on ? .semibold : .regular))
                            Text(option.detail)
                                .font(.dm(.footnote))
                                .foregroundStyle(.muted)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: on ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(on ? Color.accenttext : Color.muted)
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(.ink)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                    .background(on ? Color.accenttint : Color.surface, in: .rect(cornerRadius: StyleC.radius))
                    .overlay { if on { RoundedRectangle(cornerRadius: StyleC.radius).stroke(Color.accentline, lineWidth: 1.5) } }
                    .contentShape(.rect)
                }
                .buttonStyle(.pressable)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
            if style == .mix { mixChoice(slot, open: open) }
            let needed = model.needed(slot, plan: store.plan)
            if needed > 0 {
                Text("About \(needed) different \(needed == 1 ? "meal" : "meals"), so you'll get \(PlanIdeaCount.toAsk(meals: needed)) ideas to choose from.")
                    .font(.dm(.footnote))
                    .foregroundStyle(.muted)
            }
        }
    }

    /// A mix: Claude chooses the balance, or you say how many batches.
    private func mixChoice(_ slot: MealSlot, open: Int) -> some View {
        let chosen = model.setup.prepBatches[slot]
        let most = max(1, open / 2)
        return VStack(alignment: .leading, spacing: 8) {
            Picker("Meal-prep batches", selection: Binding(
                get: { chosen != nil },
                set: { model.setup.prepBatches[slot] = $0 ? min(chosen ?? 1, most) : nil })) {
                Text("Claude decides").tag(false)
                Text("I'll choose").tag(true)
            }
            .pickerStyle(.segmented)
            if let chosen {
                Stepper("\(chosen) meal-prep batch\(chosen == 1 ? "" : "es")",
                        value: Binding(get: { chosen }, set: { model.setup.prepBatches[slot] = $0 }), in: 1...most)
                    .font(.dm(.body))
                    .foregroundStyle(.ink)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 50)
                    .styleCCard(padding: 0)
            }
        }
        .padding(.top, 4)
    }

    private var cookingBar: some View {
        PlanStepBar(back: { advance(to: .when) }, next: "Next") { advance(to: .request) }
    }

    // MARK: 3. What you're after

    private var request: some View {
        VStack(alignment: .leading, spacing: 20) {
            TextField("e.g. Something warming midweek, a fakeaway on Friday, and lunches I can take to work. We've got people round Saturday.",
                      text: $model.setup.guide.note, axis: .vertical)
                .lineLimit(5...12)
                .font(.dm(.body))
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(minHeight: 140, alignment: .topLeading)
                .styleCCard(padding: 0)
                .foregroundStyle(.ink)
                .accessibilityLabel("What you're after")
                .onChange(of: model.setup.guide.note) { _, note in
                    if note.count > WeekGuide.maxNote { model.setup.guide.note = String(note.prefix(WeekGuide.maxNote)) }
                }
            if !model.setup.guide.note.isEmpty {
                Button("Clear") { model.setup.guide.note = "" }
                    .font(.dm(.subheadline).weight(.semibold))
                    .foregroundStyle(.accenttext)
                    .frame(minHeight: 44)
                    .buttonStyle(.pressable)
            }
            group("MORE PREFERENCES") {
                let summary = model.setup.guide.summary
                Text(summary.isEmpty ? "None set. Lighter meals, cuisines, meat and fish, cooking time, shop size, and things to use or avoid."
                     : summary.joined(separator: " · "))
                    .font(.dm(.subheadline))
                    .foregroundStyle(summary.isEmpty ? Color.muted : Color.ink)
                Button {
                    withAnimation(.larder(reduceMotion)) { question = WeekQuestion.allCases.first }
                } label: {
                    WeekButtonLabel(title: summary.isEmpty ? "Set preferences" : "Change preferences", filled: false)
                }
                .buttonStyle(.pressable)
            }
        }
    }

    private var requestBar: some View {
        PlanStepBar(back: { advance(to: .cooking) }, next: "Get ideas") { advance(to: .ideas) }
    }

    // MARK: Parts

    private func advance(to step: PlanFlowModel.Step) {
        Feedback.play(.tap)
        withAnimation(.larder(reduceMotion)) { model.go(to: step) }
    }

    private func group(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.dm(.caption).weight(.semibold))
                .foregroundStyle(.muted)
            content()
        }
    }

    /// Things in the pantry that go off soonest, offered as "use" chips.
    private var useSuggestions: [String] {
        var seen = Set<String>()
        return PantrySorting.sorted(store.pantry).map(\.name)
            .filter { seen.insert(WeekGuide.key($0)).inserted }
            .prefix(6).map { $0 }
    }
}

/// One of the first three steps: where you are, the question, the answers, and Back and Next.
struct PlanStepPage<Content: View, Bar: View>: View {
    let step: PlanFlowModel.Step
    let detail: String
    @ViewBuilder var content: Content
    @ViewBuilder var bar: Bar

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PlanStepHeader(step: step, detail: detail)
                content
            }
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .safeAreaInset(edge: .bottom) { bar.dynamicTypeSize(...DynamicTypeSize.accessibility1) }
    }
}

struct PlanStepHeader: View {
    let step: PlanFlowModel.Step
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Step \(step.rawValue + 1) of \(PlanFlowModel.Step.allCases.count)")
                .font(.dm(.caption).weight(.semibold))
                .foregroundStyle(.muted)
            ProgressView(value: Double(step.rawValue + 1), total: Double(PlanFlowModel.Step.allCases.count))
                .tint(.accent)
                .accessibilityHidden(true)
            Text(step.title)
                .font(.larderSection)
                .foregroundStyle(.ink)
                .accessibilityAddTraits(.isHeader)
            Text(detail)
                .font(.dm(.subheadline))
                .foregroundStyle(.muted)
        }
    }
}

/// Back and Next under a step. Next is never just greyed out: `why` says what's missing.
struct PlanStepBar: View {
    var back: (() -> Void)? = nil
    let next: String
    var enabled = true
    var why: String? = nil
    let action: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            if let why {
                Text(why)
                    .font(.dm(.footnote))
                    .foregroundStyle(.warntext)
            }
            HStack(spacing: 10) {
                if let back {
                    Button(action: back) { WeekButtonLabel(title: "Back", filled: false) }
                }
                Button(action: action) { WeekButtonLabel(title: next, filled: true, enabled: enabled) }
                    .disabled(!enabled)
            }
            .buttonStyle(.pressable)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(Color.bg)
    }
}

/// Chips that wrap onto as many lines as they need.
struct FlowChips<Item: Hashable, Chip: View>: View {
    let items: [Item]
    @ViewBuilder var chip: (Item) -> Chip

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(items, id: \.self) { chip($0) }
        }
    }
}

#Preview("Plan my week · light") {
    PlanFlowView(model: PlanFlowModel(service: FixturePlanIdeasService(delay: .milliseconds(300)))) { _ in }
        .environment(HouseholdStore.preview(withPlan: true))
        .environment(IdeasModel(service: FixtureMealIdeasService(delay: .zero)))
        .preferredColorScheme(.light)
}

#Preview("Plan my week · dark") {
    let model = PlanFlowModel(service: FixturePlanIdeasService(delay: .milliseconds(300)))
    model.step = .cooking
    model.setup.slots = [.lunch, .dinner]
    model.setup.styles = [.lunch: .prep, .dinner: .mix]
    return PlanFlowView(model: model) { _ in }
        .environment(HouseholdStore.preview(withPlan: true))
        .environment(IdeasModel(service: FixtureMealIdeasService(delay: .zero)))
        .preferredColorScheme(.dark)
}
