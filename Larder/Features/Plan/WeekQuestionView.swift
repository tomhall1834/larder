import SwiftUI

/// The question cards before a draft (LARD-84), one per screen, in this order.
enum WeekQuestion: Int, CaseIterable {
    case request, lighter, styles, protein, time, shop, ingredients

    var title: String {
        switch self {
        case .request: "What are you after this week?"
        case .lighter: "How light this week?"
        case .styles: "What do you fancy?"
        case .protein: "Meat, fish and veggie?"
        case .time: "How much time?"
        case .shop: "How big a shop?"
        case .ingredients: "Anything to use or avoid?"
        }
    }

    var detail: String {
        switch self {
        case .request: "In your own words, as much as you like. Claude follows this closely. Leave it blank to just answer the questions."
        case .lighter: "About the meals only. Your own targets don't change."
        case .styles: "Pick any, or none."
        case .protein: "Tap once for yes please, twice to leave it out."
        case .time: "Weeknights and weekends."
        case .shop: "What's in gets used first either way."
        case .ingredients: "Avoided things are never planned."
        }
    }

    var next: WeekQuestion? { WeekQuestion(rawValue: rawValue + 1) }
    var previous: WeekQuestion? { WeekQuestion(rawValue: rawValue - 1) }
}

/// One question, pre-filled with last time's answer. "Draft now" is always there.
struct WeekQuestionView: View {
    @Bindable var model: WeekDraftModel
    let question: WeekQuestion
    /// Pantry things that go off soonest, offered as "use" chips.
    let suggestions: [String]
    var go: (WeekQuestion?) -> Void
    var draft: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var position = ScrollPosition(edge: .top)
    @State private var newUse = ""
    @State private var newAvoid = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Question \(question.rawValue + 1) of \(WeekQuestion.allCases.count)")
                    .font(.dm(.caption).weight(.semibold))
                    .foregroundStyle(.muted)
                ProgressView(value: Double(question.rawValue + 1), total: Double(WeekQuestion.allCases.count))
                    .tint(.accent)
                    .accessibilityHidden(true)
                Text(question.title)
                    .font(.larderSection)
                    .foregroundStyle(.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(question.detail)
                    .font(.dm(.subheadline))
                    .foregroundStyle(.muted)
                answers
            }
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        // One scroll view for every card, sent back to the top: swapping in a new one per card
        // hid the sheet's title and Cancel until the person scrolled.
        .scrollPosition($position)
        .onChange(of: question) { position.scrollTo(edge: .top) }
        .safeAreaInset(edge: .bottom) { bar.dynamicTypeSize(...DynamicTypeSize.accessibility1) }
    }

    @ViewBuilder
    private var answers: some View {
        switch question {
        case .request:
            // Tommy, 11/12: a proper box for what he's after, not a line at the end.
            TextField("e.g. Something warming midweek, a fakeaway on Friday, and lunches I can take to work. We've got people round Saturday.",
                      text: $model.options.guide.note, axis: .vertical)
                .lineLimit(5...12)
                .font(.dm(.body))
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(minHeight: 140, alignment: .topLeading)
                .styleCCard(padding: 0)
                .foregroundStyle(.ink)
                .accessibilityLabel("What you're after this week")
            if !model.options.guide.note.isEmpty {
                Button("Clear") { model.options.guide.note = "" }
                    .font(.dm(.subheadline).weight(.semibold))
                    .foregroundStyle(.accenttext)
                    .frame(minHeight: 44)
                    .buttonStyle(.pressable)
            }
        case .lighter:
            choices($model.options.guide.lighter, none: "No preference", advance: true)
        case .styles:
            heading("Cuisines")
            styleChips(GuideStyle.cuisines)
            heading("Kinds of meal")
            styleChips(GuideStyle.kinds)
        case .protein:
            heading("Meat")
            proteinChips(Protein.meats)
            heading("Fish and seafood")
            proteinChips(Protein.fish)
            heading("Without meat")
            proteinChips(Protein.others)
            pair {
                group("How many fish nights?") { choices($model.options.guide.fishNights, none: "Don't mind") }
                group("How much veggie?") { choices($model.options.guide.veggie, none: "Don't mind") }
            }
        case .time:
            pair {
                group("Weeknights") { choices($model.options.guide.weeknights, none: "A normal weekday cook") }
                group("Weekends") { choices($model.options.guide.weekends, none: "Don't mind") }
            }
        case .shop:
            choices($model.options.guide.shop, none: "In between", advance: true)
        case .ingredients:
            ingredients
        }
    }

    private func styleChips(_ styles: [GuideStyle]) -> some View {
        FlowLayout(spacing: 6) {
            ForEach(styles) { style in
                let on = model.options.guide.styles.contains(style)
                WeekChip(title: style.title, selected: on) {
                    if on { model.options.guide.styles.remove(style) } else { model.options.guide.styles.insert(style) }
                }
            }
        }
    }

    private func proteinChips(_ proteins: [Protein]) -> some View {
        FlowLayout(spacing: 6) {
            ForEach(proteins) { protein in
                let choice = model.options.guide.choice(protein)
                WeekChip(title: choice == .leftOut ? "No \(protein.title.lowercased())" : protein.title,
                         selected: choice != .either, danger: choice == .leftOut) {
                    model.options.guide.cycle(protein)
                }
                .accessibilityValue(choice == .wanted ? "Wanted" : choice == .leftOut ? "Left out" : "Either")
            }
        }
    }

    private var ingredients: some View {
        let guide = model.options.guide
        // Something being avoided isn't offered to use as well.
        let useChips = (suggestions + guide.use.filter { term in !suggestions.contains { WeekGuide.same($0, term) } })
            .filter { term in !guide.avoid.contains { WeekGuide.same($0, term) } }
        return VStack(alignment: .leading, spacing: 10) {
            heading("Use this week")
            FlowChips(items: useChips) { term in
                let on = guide.use.contains { WeekGuide.same($0, term) }
                return WeekChip(title: term, selected: on) {
                    if on { model.options.guide.use.removeAll { WeekGuide.same($0, term) } } else { model.options.guide.add(use: term) }
                }
            }
            addField("Add something to use, e.g. salmon", text: $newUse) { model.options.guide.add(use: $0) }

            heading("Avoid")
            if !guide.avoid.isEmpty {
                FlowChips(items: guide.avoid) { term in
                    WeekChip(title: "No \(term.lowercased())", selected: true, danger: true) {
                        model.options.guide.avoid.removeAll { WeekGuide.same($0, term) }
                    }
                    .accessibilityHint("Removes this, so it can be used again")
                }
            }
            addField("Add something to avoid, e.g. mushrooms", text: $newAvoid) { model.options.guide.add(avoid: $0) }

        }
    }

    /// Two questions side by side when there's room (the Duo unfolded), otherwise stacked.
    private func pair(@ViewBuilder _ content: () -> some View) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 16, alignment: .top)], alignment: .leading,
                  spacing: 12, content: content)
    }

    private func group(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            heading(title)
            content()
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(.dm(.subheadline).weight(.semibold))
            .foregroundStyle(.ink)
            .padding(.top, 4)
    }

    /// One row per answer, plus "no preference". With `advance`, a tap moves on to the next card.
    private func choices<Answer: WeekAnswer>(_ selection: Binding<Answer?>, none: String, advance: Bool = false) -> some View {
        let all: [Answer?] = Array(Answer.allCases) + [nil]
        return VStack(spacing: 8) {
            ForEach(all, id: \.self) { answer in
                let on = selection.wrappedValue == answer
                Button {
                    selection.wrappedValue = answer
                    Feedback.play(.tick)
                    if advance { move(to: question.next) }
                } label: {
                    HStack(spacing: 12) {
                        Text(answer?.title ?? none)
                            .font(.dm(.body).weight(on ? .semibold : .regular))
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 8)
                        Image(systemName: on ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(on ? Color.accenttext : Color.muted)
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(.ink)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(on ? Color.accenttint : Color.surface, in: .rect(cornerRadius: StyleC.radius))
                    .overlay { if on { RoundedRectangle(cornerRadius: StyleC.radius).stroke(Color.accentline, lineWidth: 1.5) } }
                    .contentShape(.rect)
                }
                .buttonStyle(.pressable)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    private func move(to next: WeekQuestion?) {
        guard let next else { draft(); return }
        withAnimation(.larder(reduceMotion)) { go(next) }
    }

    private var bar: some View {
        VStack(spacing: 4) {
            HStack(spacing: 10) {
                Button { withAnimation(.larder(reduceMotion)) { go(question.previous) } } label: {
                    WeekButtonLabel(title: "Back", filled: false)
                }
                Button { move(to: question.next) } label: {
                    WeekButtonLabel(title: question.next == nil ? "Draft my week" : "Next", filled: true)
                }
            }
            .buttonStyle(.pressable)
            if question.next != nil {
                Button("Draft now", action: draft)
                    .font(.dm(.subheadline).weight(.semibold))
                    .frame(minHeight: 44)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(Color.bg)
    }

    private func addField(_ prompt: String, text: Binding<String>, add: @escaping (String) -> Void) -> some View {
        HStack(spacing: 8) {
            TextField(prompt, text: text)
                .submitLabel(.done)
                .onSubmit { add(text.wrappedValue); text.wrappedValue = "" }
                .foregroundStyle(.ink)
            if !text.wrappedValue.trimmingCharacters(in: .whitespaces).isEmpty {
                Button("Add") { add(text.wrappedValue); text.wrappedValue = "" }
                    .font(.dm(.subheadline).weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .frame(minHeight: 48)
        .styleCCard(padding: 0)
    }
}

/// A full-width button in Plan my week.
struct WeekButtonLabel: View {
    let title: String
    let filled: Bool
    var enabled = true

    var body: some View {
        Text(title)
            .font(.dm(.body).weight(.semibold))
            .foregroundStyle(filled ? Color.onaccent : Color.ink)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(filled ? (enabled ? Color.accent : Color.muted) : Color.clear, in: .rect(cornerRadius: StyleC.radius))
            .overlay { if !filled { RoundedRectangle(cornerRadius: StyleC.radius).stroke(Color.ink, lineWidth: 1) } }
            .contentShape(.rect)
    }
}

/// A toggle chip in Plan my week.
struct WeekChip: View {
    let title: String
    let selected: Bool
    var danger = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if danger { Image(systemName: "xmark").font(.dm(.caption).weight(.bold)) }
                Text(title)
            }
            .font(.dm(.subheadline).weight(selected ? .semibold : .regular))
            .foregroundStyle(danger ? Color.dangertext : (selected ? Color.onaccent : Color.ink))
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .background(danger ? Color.dangertint : (selected ? Color.hero : Color.surface), in: .capsule)
            .overlay { if selected && !danger { Capsule().stroke(Color.accentline, lineWidth: 1) } }
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

#Preview("Question · light") {
    WeekQuestionView(model: WeekDraftModel(service: FixtureMealIdeasService(delay: .zero)), question: .protein,
                     suggestions: ["Spinach", "Chicken thighs"], go: { _ in }, draft: {})
        .background(Color.bg)
        .preferredColorScheme(.light)
}

#Preview("Question · dark") {
    WeekQuestionView(model: WeekDraftModel(service: FixtureMealIdeasService(delay: .zero)), question: .request,
                     suggestions: [], go: { _ in }, draft: {})
        .background(Color.bg)
        .preferredColorScheme(.dark)
}
