import SwiftUI

/// "Plan my week" (LARD-74, LARD-79): choose the meals and days, guide it if you like, get a draft,
/// change any meal, then Accept. Nothing is written to the plan until Accept.
/// Unfolded, the meals sit in two columns.
struct PlanWeekView: View {
    @Bindable var model: WeekDraftModel
    /// Called after Accept with how many things are on the shopping list for the plan.
    var onAccepted: (Int) -> Void

    @Environment(HouseholdStore.self) private var store
    @Environment(IdeasModel.self) private var ideas
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// How many days of the draft are showing: they fill in one by one (LARD-81).
    @State private var revealedDays = 0

    @State private var swapping: DraftDay?
    @State private var picking: DraftDay?
    /// The question card showing (LARD-84), or nil on the first page.
    @State private var question: WeekQuestion?
    /// Between tapping Draft and the draft showing (LARD-98): a spinner, and no second tap.
    @State private var starting = false

    private let columns = [GridItem(.adaptive(minimum: 300), spacing: 12, alignment: .top)]

    var body: some View {
        NavigationStack {
            Group {
                if starting {
                    startingView
                } else if model.phase != .setup {
                    review
                } else if let question {
                    WeekQuestionView(model: model, question: question, suggestions: useSuggestions,
                                     go: { self.question = $0; model.remember() }, draft: draft)
                } else {
                    setup
                }
            }
            .background(Color.bg)
            .navigationTitle("Plan my week")
            .navigationBarTitleDisplayMode(.inline)
            .modifier(KeepsNavigationBar())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        model.cancel()
                        dismiss()
                    }
                    .accessibilityHint("Closes without changing your plan")
                }
            }
        }
        .interactiveDismissDisabled(model.phase != .setup)
        .sheet(item: $swapping) { day in
            SwapSheet(target: day.id, model: model) { recipe, reason in
                model.choose(recipe, reason: reason, for: day.id)
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(item: $picking) { day in
            PickSheet(target: day.id, choices: model.pickable(for: day.slot)) { recipe, _ in
                model.choose(recipe, reason: .yourPick, for: day.id)
            }
        }
    }

    // MARK: Setup

    private var week: [Date] { WeekPlan.days() }

    private var setup: some View {
        let chosen = model.options.keys(week: week, plan: store.plan)
        let planned = WeekDraftModel.plannedCount(week: week, plan: store.plan, options: model.options)
        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("A draft week of meals")
                        .font(.larderSection)
                        .foregroundStyle(.ink)
                    Text(model.options.fromStock
                         ? "Only meals made from what's in, counting how much you've got. Each needs \(StockPlanner.maxBuy) things at most from the shop. When the food runs out, the rest of the week stays free."
                         : "Uses what's in first, then plans new meals that share ingredients, with a few you've cooked before. Lunches are quick or last night's leftovers.")
                        .font(.dm(.subheadline))
                        .foregroundStyle(.muted)
                }

                VStack(alignment: .leading, spacing: 8) {
                    sectionLabel("PLAN FROM")
                    Picker("Plan from", selection: $model.options.fromStock) {
                        Text("A full week").tag(false)
                        Text("What's in").tag(true)
                    }
                    .pickerStyle(.segmented)
                    if model.options.fromStock, !StockPlanner.enoughLeft(store.pantry) {
                        Text("There's almost nothing in the larder yet. Add your shop first, or plan a full week.")
                            .font(.dm(.footnote))
                            .foregroundStyle(.warntext)
                    }
                }

                if !store.pantry.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        sectionLabel("USE FROM THE LARDER")
                        Text("Pick anything you want used this week. Meals that use it come first, and Claude is told to use it.")
                            .font(.dm(.footnote))
                            .foregroundStyle(.muted)
                        LarderChips(pantry: store.pantry,
                                    isOn: { name in model.options.guide.use.contains { WeekGuide.same($0, name) } },
                                    toggle: { name in
                                        if model.options.guide.use.contains(where: { WeekGuide.same($0, name) }) {
                                            model.options.guide.use.removeAll { WeekGuide.same($0, name) }
                                        } else {
                                            model.options.guide.add(use: name)
                                        }
                                    })
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    sectionLabel("WHICH MEALS")
                    HStack(spacing: 8) {
                        ForEach(MealSlot.allCases) { slot in
                            WeekChip(title: slot.label, selected: model.options.slots.contains(slot)) {
                                if model.options.slots.contains(slot) { model.options.slots.remove(slot) } else { model.options.slots.insert(slot) }
                            }
                        }
                    }
                }

                if !model.options.slots.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        sectionLabel("WHICH DAYS")
                        Text("Tap a meal to leave it out that day, e.g. weekday lunches.")
                            .font(.dm(.footnote))
                            .foregroundStyle(.muted)
                        VStack(spacing: 6) {
                            ForEach(week, id: \.self) { day in dayRow(day) }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    sectionLabel("SERVINGS")
                    Stepper("For \(model.options.servings)", value: $model.options.servings, in: 1...12)
                        .font(.dm(.body))
                        .foregroundStyle(.ink)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 50)
                        .styleCCard(padding: 0)
                }

                if planned > 0 {
                    VStack(alignment: .leading, spacing: 8) {
                        sectionLabel("ALREADY PLANNED")
                        Picker("Meals already planned", selection: $model.options.mode) {
                            Text("Fill empty meals").tag(WeekDraftOptions.Mode.fillGaps)
                            Text("Replace them").tag(WeekDraftOptions.Mode.replace)
                        }
                        .pickerStyle(.segmented)
                        Text(planned == 1 ? "1 meal is already planned." : "\(planned) meals are already planned.")
                            .font(.dm(.footnote))
                            .foregroundStyle(.muted)
                    }
                }

                if !model.options.guide.summary.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        sectionLabel("REMEMBERED")
                        Text(model.options.guide.summary.joined(separator: " · "))
                            .font(.dm(.subheadline))
                            .foregroundStyle(.ink)
                    }
                    .accessibilityElement(children: .combine)
                }

                actions(chosen: chosen.count, planned: planned)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
    }

    /// The buttons under the first page. They're never just greyed out: when there's nothing to
    /// plan it says why, and offers to replace what's planned (LARD-85).
    @ViewBuilder
    private func actions(chosen: Int, planned: Int) -> some View {
        let replacing = chosen == 0 && planned > 0 && model.options.mode == .fillGaps
        VStack(spacing: 10) {
            if chosen == 0 {
                Text(replacing ? "Every meal you've chosen already has something planned. Nothing changes until you accept the new draft."
                     : model.options.slots.isEmpty ? "Pick at least one meal under Which meals."
                     : "Every meal is turned off. Turn one on under Which days.")
                    .font(.dm(.subheadline))
                    .foregroundStyle(.ink)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.warntint, in: .rect(cornerRadius: StyleC.radius))
            }
            if replacing {
                Button {
                    model.options.mode = .replace
                    question = WeekQuestion.allCases.first
                } label: {
                    WeekButtonLabel(title: "Plan them again", filled: true)
                }
            } else if chosen > 0 {
                Button { question = WeekQuestion.allCases.first } label: {
                    WeekButtonLabel(title: "Next: a few questions", filled: true)
                }
                Button(action: draft) {
                    WeekButtonLabel(title: "Draft \(model.options.fromStock ? "up to " : "")\(chosen) meal\(chosen == 1 ? "" : "s") now", filled: false)
                }
            }
        }
        .buttonStyle(.pressable)
    }

    /// One meal of the draft, with what each button does.
    private func card(_ meal: DraftDay, stock: DraftStock?) -> DraftDayCard {
        DraftDayCard(day: meal, stock: stock, note: note(meal), busy: model.phase != .ready,
                     lock: { model.toggleLock(meal.id) },
                     swap: { swapping = meal },
                     pick: { picking = meal },
                     remove: { model.remove(meal.id) },
                     restore: { model.restore(meal.id) },
                     gotIt: { name in
                         Feedback.play(model.gotIt(name, for: meal.id, store: store) != nil ? .success : .error)
                     },
                     similar: { GotIt.similar($0, in: model.pantry) },
                     useInstead: { name, item in
                         model.useInstead(name, item: item, for: meal.id)
                         Feedback.play(.success)
                     })
    }

    /// Shows the spinner first, then drafts, so the tap is answered at once and can't land twice.
    private func draft() {
        guard !starting, model.phase == .setup else { return }
        starting = true
        Feedback.play(.tap)
        Task {
            try? await Task.sleep(for: .milliseconds(80))
            question = nil
            model.start(week: week, plan: store.plan, pantry: store.pantry,
                        savedIdeas: ideas.savedIdeas(pantry: store.pantry), book: store.recipeBook)
            starting = false
        }
    }

    private var startingView: some View {
        VStack(spacing: 12) {
            ProgressView().controlSize(.large)
            Text(model.options.fromStock ? "Working out what's in covers…" : "Planning your week…")
                .font(.dm(.headline))
                .foregroundStyle(.ink)
            Text("Meals you've cooked before and the recipe book come first, then Claude fills the rest.")
                .font(.dm(.subheadline))
                .foregroundStyle(.muted)
                .multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    /// A day and a small toggle per chosen meal, with what will happen to it.
    private func dayRow(_ day: Date) -> some View {
        AdaptiveStack(spacing: 8) {
            Text(Calendar.current.isDateInToday(day) ? "Today" : day.formatted(.dateTime.weekday(.wide)))
                .font(.dm(.subheadline).weight(.semibold))
                .foregroundStyle(.ink)
                .frame(minWidth: 90, alignment: .leading)
            HStack(spacing: 6) {
                ForEach(MealSlot.allCases.filter(model.options.slots.contains)) { slot in
                    slotCell(day, slot)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func slotCell(_ day: Date, _ slot: MealSlot) -> some View {
        let included = model.options.includes(day, slot)
        let entry = WeekDraftOptions.planned(store.plan, day, slot, .current)
        let drafted = included && (entry == nil || model.options.mode == .replace)
        let status = !included ? "Off" : entry == nil ? "Empty" : (drafted ? "Replace" : "Kept")
        return Button { model.options.toggle(day, slot) } label: {
            VStack(spacing: 0) {
                Text(slot.label)
                    .font(.dm(.caption).weight(.semibold))
                Text(status)
                    .font(.dm(.caption2))
                    .foregroundStyle(drafted ? Color.onaccent.opacity(0.8) : Color.muted)
            }
            .foregroundStyle(drafted ? Color.onaccent : Color.ink)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(drafted ? Color.hero : Color.surface, in: .rect(cornerRadius: StyleC.radius))
            // In dark mode hero and surface are close, so drafted meals get an outline too.
            .overlay { if drafted { RoundedRectangle(cornerRadius: StyleC.radius).stroke(Color.accentline, lineWidth: 1.5) } }
            .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("\(day.formatted(.dateTime.weekday(.wide))) \(slot.singular), \(status)")
        .accessibilityHint(included ? "Leaves this meal out" : "Includes this meal")
        .accessibilityAddTraits(drafted ? .isSelected : [])
    }

    // MARK: Guide (LARD-79, LARD-84)

    /// Things in the pantry that go off soonest, offered as "use" chips.
    private var useSuggestions: [String] {
        var seen = Set<String>()
        return PantrySorting.sorted(store.pantry).map(\.name)
            .filter { seen.insert(WeekGuide.key($0)).inserted }
            .prefix(6).map { $0 }
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.dm(.caption).weight(.semibold))
            .foregroundStyle(.muted)
    }

    // MARK: Review

    private var review: some View {
        let stock = model.stock
        let byDay = Dictionary(grouping: model.days, by: \.day)
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Your week")
                        .font(.larderSection)
                        .foregroundStyle(.ink)
                    Text(model.isDrafting ? "Filling the last meals…" : "Lock what you like, swap the rest. Nothing's in the plan until you accept.")
                        .font(.dm(.subheadline))
                        .foregroundStyle(.muted)
                }
                if let message = model.message {
                    Label(message, systemImage: "exclamationmark.circle")
                        .font(.dm(.subheadline))
                        .foregroundStyle(.ink)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.warntint, in: .rect(cornerRadius: StyleC.radius))
                }
                if !model.isDrafting {
                    tweaks
                    shopSummary
                }
                ForEach(Array(byDay.keys.sorted().enumerated()), id: \.element) { index, day in
                  if index < revealedDays {
                    Text(Calendar.current.isDateInToday(day) ? "Today" : day.formatted(.dateTime.weekday(.wide).day()))
                        .font(.dm(.headline))
                        .foregroundStyle(.ink)
                        .padding(.top, 6)
                        .accessibilityAddTraits(.isHeader)
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach((byDay[day] ?? []).sorted { $0.slot < $1.slot }) { meal in
                            card(meal, stock: stock[meal.id])
                            .transition(.opacity.combined(with: .scale(scale: 0.96)))
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                  }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .animation(.larder(reduceMotion), value: model.days.map { $0.recipe?.title })
        }
        .task(id: byDay.count) { await reveal(byDay.count) }
        .safeAreaInset(edge: .bottom) { reviewBar.dynamicTypeSize(...DynamicTypeSize.accessibility1) }
    }

    /// One tap changes an answer and redoes the meals that aren't locked (LARD-84).
    private var tweaks: some View {
        let guide = model.options.guide
        return VStack(alignment: .leading, spacing: 4) {
            Text("Change it: redoes unlocked meals")
                .font(.dm(.footnote))
                .foregroundStyle(.muted)
            FlowLayout(spacing: 6) {
                WeekChip(title: "Lighter", selected: guide.lighter == .allWeek) {
                    model.tweak { $0.lighter = $0.lighter == .allWeek ? nil : .allWeek }
                }
                WeekChip(title: "Quicker", selected: guide.weeknights == .quick) {
                    model.tweak { $0.weeknights = $0.weeknights == .quick ? nil : .quick }
                }
                WeekChip(title: "More veggie", selected: guide.veggie == .mostly) {
                    model.tweak { $0.veggie = $0.veggie == .mostly ? nil : .mostly }
                }
                WeekChip(title: "Smaller shop", selected: guide.shop == .small) {
                    model.tweak { $0.shop = $0.shop == .small ? nil : .small }
                }
                WeekChip(title: "More variety", selected: guide.shop == .variety) {
                    model.tweak { $0.shop = $0.shop == .variety ? nil : .variety }
                }
            }
            .disabled(model.phase != .ready)
        }
    }

    /// The whole week's shop, so it's clear what accepting will mean (LARD-83).
    @ViewBuilder
    private var shopSummary: some View {
        let shop = model.shop
        if !shop.items.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Label("About \(shop.items.count) thing\(shop.items.count == 1 ? "" : "s") to buy", systemImage: "cart")
                    .font(.dm(.headline))
                    .foregroundStyle(.ink)
                Text(shop.items.joined(separator: ", "))
                    .font(.dm(.subheadline))
                    .foregroundStyle(.ink2)
                if !shop.shared.isEmpty {
                    Text("Used more than once: " + shop.shared.joined(separator: ", "))
                        .font(.dm(.subheadline))
                        .foregroundStyle(.accenttext)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .styleCCard(padding: 0)
            .accessibilityElement(children: .combine)
        }
    }

    private func note(_ meal: DraftDay) -> String? {
        if let source = meal.leftoverOf { return "From \(source.day.formatted(.dateTime.weekday(.wide)))'s dinner" }
        if model.isCookedDouble(meal.id) { return "Cook double: lunch the next day" }
        return nil
    }

    /// Shows the draft a day at a time, with a soft tick for each, or all at once with Reduce Motion.
    private func reveal(_ count: Int) async {
        guard revealedDays < count else { return }
        if reduceMotion { revealedDays = count; return }
        while revealedDays < count {
            withAnimation(.snappy(duration: 0.35)) { revealedDays += 1 }
            Feedback.play(.move)
            try? await Task.sleep(for: .milliseconds(120))
            if Task.isCancelled { revealedDays = count; return }
        }
    }

    private var reviewBar: some View {
        HStack(spacing: 10) {
            Button { model.regenerate() } label: {
                Text("Regenerate")
                    .font(.dm(.body).weight(.semibold))
                    .foregroundStyle(.ink)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .overlay(RoundedRectangle(cornerRadius: StyleC.radius).stroke(Color.ink, lineWidth: 1))
                    .contentShape(.rect)
            }
            .buttonStyle(.pressable)
            .disabled(model.phase != .ready)
            .accessibilityHint("Redoes every meal that isn't locked")

            Button {
                Task {
                    if let count = await model.accept(store: store, fullRecipe: { recipe, pantry throws(MealIdeasError) in
                        try await ideas.fullRecipe(recipe, pantry: pantry)
                    }) {
                        Feedback.play(.success)
                        model.cancel()
                        dismiss()
                        onAccepted(count)
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    if model.phase == .accepting { ProgressView().tint(Color.onaccent) }
                    Text(model.phase == .accepting ? "Getting recipes…" : "Accept · \(model.mealCount) meal\(model.mealCount == 1 ? "" : "s")")
                }
                .font(.dm(.body).weight(.semibold))
                .foregroundStyle(Color.onaccent)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(model.phase == .ready && model.mealCount > 0 ? Color.accent : Color.muted, in: .rect(cornerRadius: StyleC.radius))
                .contentShape(.rect)
            }
            .buttonStyle(.pressable)
            .disabled(model.phase != .ready || model.mealCount == 0)
            .accessibilityHint("Puts these meals in the plan and builds the shopping list")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(Color.bg)
    }
}

/// Stops iOS 27 tucking the bar away on scroll, so Cancel is always there, card after card.
private struct KeepsNavigationBar: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 27, *) {
            content.toolbarMinimizationBehavior(.never, for: .navigationBar)
        } else {
            content
        }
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

/// One day of the draft: the meal, why it was picked, what it uses, and what you can do with it.
private struct DraftDayCard: View {
    let day: DraftDay
    let stock: DraftStock?
    var note: String? = nil
    let busy: Bool
    var lock: () -> Void
    var swap: () -> Void
    var pick: () -> Void
    var remove: () -> Void
    var restore: () -> Void
    /// "I've got this" on a thing to buy (LARD-97).
    var gotIt: (String) -> Void = { _ in }
    /// Larder items that could stand in for a thing to buy, and using one (LARD-100).
    var similar: (String) -> [PantryItem] = { _ in [] }
    var useInstead: (String, PantryItem) -> Void = { _, _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center) {
                Text(day.slot.label)
                    .font(.dm(.subheadline).weight(.semibold))
                    .foregroundStyle(.muted)
                    .accessibilityLabel("\(day.day.formatted(.dateTime.weekday(.wide))) \(day.slot.singular)")
                Spacer(minLength: 8)
                if day.recipe != nil, !day.removed {
                    Button(action: lock) {
                        Image(systemName: day.locked ? "lock.fill" : "lock.open")
                            .font(.dm(.body).weight(.semibold))
                            .foregroundStyle(day.locked ? Color.accenttext : Color.muted)
                            .frame(width: 44, height: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel(day.locked ? "Unlock" : "Lock")
                    .accessibilityHint(day.locked ? "Regenerate can change this meal" : "Keeps this meal when you regenerate")
                }
            }
            .frame(minHeight: 44)

            content
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .styleCCard(padding: 0)
        .overlay {
            if day.locked { RoundedRectangle(cornerRadius: StyleC.radius).stroke(Color.accentline, lineWidth: 1.5) }
        }
    }

    /// What to buy, each one a menu with "I've got this", for things bought and never scanned.
    private func buyChips(_ names: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            FlowLayout(spacing: 6) {
                Text("Buy:")
                    .font(.dm(.subheadline).weight(.bold))
                    .foregroundStyle(Color.accenttext)
                    .frame(minHeight: 36)
                ForEach(names, id: \.self) { name in
                    Menu {
                        Button("I've got this", systemImage: "checkmark.circle") { gotIt(name) }
                        let others = similar(name)
                        if !others.isEmpty {
                            Section("Use from the larder instead") {
                                ForEach(others) { item in
                                    Button("Use \(item.name.lowercased())", systemImage: "arrow.triangle.swap") { useInstead(name, item) }
                                }
                            }
                        }
                    } label: {
                        Text(name)
                            .font(.dm(.subheadline))
                            .foregroundStyle(Color.dangertext)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 36)
                            .background(Color.dangertint, in: .capsule)
                            .contentShape(.capsule)
                    }
                    .disabled(busy)
                    .accessibilityLabel("\(name), to buy")
                    .accessibilityHint("Mark it as already in if you've got it")
                }
            }
            Text("Got one already, or something like it? Tap it.")
                .font(.dm(.caption))
                .foregroundStyle(.muted)
        }
    }

    @ViewBuilder
    private var content: some View {
        if day.pending {
            VStack(alignment: .leading, spacing: 8) {
                Label { Text("Finding an idea…") } icon: { ProgressView().controlSize(.small) }
                    .font(.dm(.subheadline))
                    .foregroundStyle(.muted)
                RoundedRectangle(cornerRadius: 6).fill(Color.seg).frame(height: 18).padding(.trailing, 60)
                RoundedRectangle(cornerRadius: 6).fill(Color.seg).frame(height: 14).padding(.trailing, 120)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Finding an idea")
        } else if day.removed {
            AdaptiveStack(spacing: 8) {
                Text("No meal from the draft")
                    .font(.dm(.body))
                    .foregroundStyle(.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Add back", action: restore)
                    .font(.dm(.subheadline).weight(.semibold))
                    .frame(minHeight: 44)
                    .disabled(busy)
            }
        } else if let recipe = day.recipe {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(recipe.title)
                    .font(.serif(.headline))
                    .foregroundStyle(.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let facts = recipe.timeAndKcal {
                Text(facts)
                    .font(.dm(.subheadline))
                    .foregroundStyle(.muted)
            }
            if let reason = day.reason {
                Text(reason.title)
                    .font(.dm(.caption).weight(.semibold))
                    .foregroundStyle(reason == .new ? Color.info : Color.accenttext)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(reason == .new ? Color.infotint : Color.accenttint, in: .capsule)
            }
            if let stock, !stock.uses.isEmpty {
                Text("Uses: " + stock.uses.joined(separator: ", "))
                    .font(.dm(.subheadline))
                    .foregroundStyle(.accenttext)
            }
            if let note {
                Text(note)
                    .font(.dm(.subheadline))
                    .foregroundStyle(.ink2)
            }
            if let stock, day.reason != .leftovers, day.reason != .again {
                if stock.buy.isEmpty {
                    Text("Nothing to buy")
                        .font(.dm(.subheadline))
                        .foregroundStyle(Color.accenttext)
                } else {
                    buyChips(stock.buy)
                }
            }
            HStack(spacing: 8) {
                Button(action: swap) { cardButton("Swap", prominent: true) }
                    .buttonStyle(.pressable)
                    .accessibilityHint("Shows other meals for this one")
                Menu {
                    Button("Pick a meal", systemImage: "list.bullet", action: pick)
                    Button("No \(day.slot.singular) this day", systemImage: "xmark", role: .destructive, action: remove)
                } label: {
                    cardButton("More", prominent: false)
                }
            }
            .disabled(busy)
            .padding(.top, 4)
        } else {
            AdaptiveStack(spacing: 8) {
                Text("Nothing yet")
                    .font(.dm(.body))
                    .foregroundStyle(.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Pick a meal", action: pick)
                    .font(.dm(.subheadline).weight(.semibold))
                    .frame(minHeight: 44)
                    .disabled(busy)
            }
        }
    }

    private func cardButton(_ title: String, prominent: Bool) -> some View {
        Text(title)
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

/// Three other meals for a day: known ones first; Claude only when fewer than three are known.
private struct SwapSheet: View {
    let target: DraftKey
    let model: WeekDraftModel
    var choose: (Recipe, DraftReason) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var options: [(recipe: Recipe, reason: DraftReason)] = []
    @State private var loading = false
    @State private var error: String?
    @State private var wish = ""
    /// Larder items picked to build the meal around (LARD-100).
    @State private var picked: [String] = []
    @FocusState private var typing: Bool

    var body: some View {
        NavigationStack {
            List {
                if !model.pantry.isEmpty {
                    Section {
                        LarderChips(pantry: model.pantry, isOn: { picked.contains($0) },
                                    toggle: { name in if picked.contains(name) { picked.removeAll { $0 == name } } else { picked.append(name) } },
                                    collapsedCount: 8)
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                        if !picked.isEmpty {
                            Button("Meals with \(picked.count == 1 ? picked[0].lowercased() : "these")", systemImage: "fork.knife") { usePicked() }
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
                    HStack(spacing: 8) {
                        Image(systemName: "text.bubble")
                            .foregroundStyle(.muted)
                            .accessibilityHidden(true)
                        TextField("What do you fancy?", text: $wish)
                            .focused($typing)
                            .submitLabel(.go)
                            .onSubmit(ask)
                            .foregroundStyle(.ink)
                        if !wish.trimmingCharacters(in: .whitespaces).isEmpty {
                            Button("Ask", action: ask)
                                .font(.dm(.subheadline).weight(.semibold))
                                .foregroundStyle(.accenttext)
                                .buttonStyle(.pressable(tinted: true))
                                .frame(minWidth: 44, minHeight: 44)
                                .disabled(loading)
                        }
                    }
                } footer: {
                    Text("Say what you fancy for this one, like “fish and chips” or “something veggie”.")
                }
                ForEach(options, id: \.recipe.id) { option in
                    Button {
                        choose(option.recipe, option.reason)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(option.recipe.title)
                                .font(.dm(.headline))
                                .foregroundStyle(.ink)
                            if let pitch = option.recipe.pitch {
                                Text(pitch).font(.dm(.subheadline)).foregroundStyle(.ink2)
                            }
                            Text(option.reason.title + (option.recipe.timeAndKcal.map { " · " + $0 } ?? ""))
                                .font(.dm(.caption))
                                .foregroundStyle(.muted)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.pressable)
                }
                if loading {
                    Label { Text("Asking Claude for more…") } icon: { ProgressView() }
                        .foregroundStyle(.muted)
                }
                if let error {
                    Text(error).font(.dm(.subheadline)).foregroundStyle(.dangertext)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.bg)
            .navigationTitle("Swap \(target.day.formatted(.dateTime.weekday(.wide))) \(target.slot.singular)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .task {
                options = model.alternatives(for: target)
                guard options.count < 3 else { return }
                loading = true
                switch await model.newAlternatives(for: target) {
                case .success(let fresh):
                    options += fresh.prefix(3 - options.count).map { (recipe: $0, reason: DraftReason.new) }
                case .failure(let failure):
                    error = failure.message
                }
                loading = false
            }
        }
    }

    /// Known meals that use everything picked, then Claude's, built around them.
    private func usePicked() {
        guard !picked.isEmpty, !loading else { return }
        let names = picked
        let known = model.alternatives(for: target, limit: 50)
            .filter { LarderPick.uses($0.recipe, all: names, pantry: model.pantry) }
        options = Array(known.prefix(3))
        error = nil
        guard options.count < 3 else { return }
        loading = true
        Task {
            switch await model.newAlternatives(for: target, wish: LarderPick.wish(names)) {
            case .success(let fresh):
                options += fresh.prefix(3 - options.count).map { (recipe: $0, reason: DraftReason.new) }
                if options.isEmpty { error = "Nothing came back for those. Try fewer things." }
            case .failure(let failure):
                error = failure.message
            }
            loading = false
        }
    }

    /// Replaces the options with three from Claude that fit what they typed (LARD-89).
    private func ask() {
        let text = wish.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !loading else { return }
        typing = false
        loading = true
        error = nil
        options = []
        Task {
            switch await model.newAlternatives(for: target, wish: text) {
            case .success(let fresh):
                options = fresh.prefix(3).map { (recipe: $0, reason: DraftReason.new) }
                if fresh.isEmpty { error = "Claude couldn't find anything for that. Try different words." }
            case .failure(let failure):
                error = failure.message
            }
            loading = false
        }
    }
}

/// Every meal Larder knows of, to put on a day by hand.
private struct PickSheet: View {
    let target: DraftKey
    let choices: [(recipe: Recipe, reason: DraftReason)]
    var choose: (Recipe, DraftReason) -> Void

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
                        choose(choice.recipe, choice.reason)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(choice.recipe.title).foregroundStyle(.ink)
                            Text(choice.reason.title + (choice.recipe.timeAndKcal.map { " · " + $0 } ?? "")
                                 + (choice.recipe.fits(target.slot) ? "" : " · not usually a \(target.slot.singular)"))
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
            .navigationTitle("\(target.day.formatted(.dateTime.weekday(.wide))) \(target.slot.singular)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }
}

#Preview("Plan my week · light") {
    PlanWeekView(model: WeekDraftModel(service: FixtureMealIdeasService(delay: .milliseconds(300)))) { _ in }
        .environment(HouseholdStore.preview(withPlan: true))
        .environment(IdeasModel(service: FixtureMealIdeasService(delay: .zero)))
        .preferredColorScheme(.light)
}

#Preview("Plan my week · dark") {
    PlanWeekView(model: WeekDraftModel(service: FixtureMealIdeasService(delay: .milliseconds(300)))) { _ in }
        .environment(HouseholdStore.preview(withPlan: true))
        .environment(IdeasModel(service: FixtureMealIdeasService(delay: .zero)))
        .preferredColorScheme(.dark)
}
