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
    @State private var newUse = ""
    @State private var newAvoid = ""

    private let columns = [GridItem(.adaptive(minimum: 300), spacing: 12, alignment: .top)]

    var body: some View {
        NavigationStack {
            Group {
                if model.phase == .setup { setup } else { review }
            }
            .background(Color.bg)
            .navigationTitle("Plan my week")
            .navigationBarTitleDisplayMode(.inline)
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
                    Text("Uses what's in first, then plans new meals that share ingredients, with a few you've cooked before. Lunches are quick or last night's leftovers.")
                        .font(.subheadline)
                        .foregroundStyle(.muted)
                }

                VStack(alignment: .leading, spacing: 8) {
                    sectionLabel("WHICH MEALS")
                    HStack(spacing: 8) {
                        ForEach(MealSlot.allCases) { slot in
                            chip(slot.label, selected: model.options.slots.contains(slot)) {
                                if model.options.slots.contains(slot) { model.options.slots.remove(slot) } else { model.options.slots.insert(slot) }
                            }
                        }
                    }
                }

                if !model.options.slots.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        sectionLabel("WHICH DAYS")
                        Text("Tap a meal to leave it out that day, e.g. weekday lunches.")
                            .font(.footnote)
                            .foregroundStyle(.muted)
                        VStack(spacing: 6) {
                            ForEach(week, id: \.self) { day in dayRow(day) }
                        }
                    }
                }

                guideSection

                VStack(alignment: .leading, spacing: 8) {
                    sectionLabel("SERVINGS")
                    Stepper("For \(model.options.servings)", value: $model.options.servings, in: 1...12)
                        .font(.body)
                        .foregroundStyle(.ink)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 50)
                        .background(Color.surface, in: .rect(cornerRadius: 14))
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
                            .font(.footnote)
                            .foregroundStyle(.muted)
                    }
                }

                Button {
                    model.start(week: week, plan: store.plan, pantry: store.pantry,
                                savedIdeas: ideas.savedIdeas(pantry: store.pantry))
                } label: {
                    Text(chosen.isEmpty ? "Nothing to plan" : "Draft \(chosen.count) meal\(chosen.count == 1 ? "" : "s")")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.onaccent)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(chosen.isEmpty ? Color.muted : Color.accent, in: .rect(cornerRadius: 14))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(chosen.isEmpty)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
    }

    /// A day and a small toggle per chosen meal, with what will happen to it.
    private func dayRow(_ day: Date) -> some View {
        AdaptiveStack(spacing: 8) {
            Text(Calendar.current.isDateInToday(day) ? "Today" : day.formatted(.dateTime.weekday(.wide)))
                .font(.subheadline.weight(.semibold))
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
                    .font(.caption.weight(.semibold))
                Text(status)
                    .font(.caption2)
                    .foregroundStyle(drafted ? Color.onaccent.opacity(0.8) : Color.muted)
            }
            .foregroundStyle(drafted ? Color.onaccent : Color.ink)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(drafted ? Color.hero : Color.surface, in: .rect(cornerRadius: 10))
            // In dark mode hero and surface are close, so drafted meals get an outline too.
            .overlay { if drafted { RoundedRectangle(cornerRadius: 10).stroke(Color.accentline, lineWidth: 1.5) } }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(day.formatted(.dateTime.weekday(.wide))) \(slot.singular), \(status)")
        .accessibilityHint(included ? "Leaves this meal out" : "Includes this meal")
        .accessibilityAddTraits(drafted ? .isSelected : [])
    }

    // MARK: Guide (LARD-79)

    /// Things in the pantry that go off soonest, offered as "use" chips.
    private var useSuggestions: [String] {
        var seen = Set<String>()
        return PantrySorting.sorted(store.pantry).map(\.name)
            .filter { seen.insert(WeekGuide.key($0)).inserted }
            .prefix(6).map { $0 }
    }

    private var guideSection: some View {
        let guide = model.options.guide
        // Something being avoided isn't offered to use as well.
        let useChips = (useSuggestions + guide.use.filter { term in !useSuggestions.contains { WeekGuide.same($0, term) } })
            .filter { term in !guide.avoid.contains { WeekGuide.same($0, term) } }
        return VStack(alignment: .leading, spacing: 10) {
            sectionLabel("GUIDE IT (OPTIONAL)")
            Text("Use this week")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.ink)
            FlowChips(items: useChips) { term in
                let on = guide.use.contains { WeekGuide.same($0, term) }
                return chip(term, selected: on) {
                    if on { model.options.guide.use.removeAll { WeekGuide.same($0, term) } } else { model.options.guide.add(use: term) }
                }
            }
            addField("Add something to use, e.g. salmon", text: $newUse) { model.options.guide.add(use: $0) }

            Text("Avoid")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.ink)
                .padding(.top, 4)
            if !guide.avoid.isEmpty {
                FlowChips(items: guide.avoid) { term in
                    chip("No \(term.lowercased())", selected: true, danger: true) {
                        model.options.guide.avoid.removeAll { WeekGuide.same($0, term) }
                    }
                    .accessibilityHint("Removes this, so it can be used again")
                }
            }
            addField("Add something to avoid, e.g. mushrooms", text: $newAvoid) { model.options.guide.add(avoid: $0) }
            Text("Avoided things are never planned.")
                .font(.footnote)
                .foregroundStyle(.muted)

            Text("Styles")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.ink)
                .padding(.top, 4)
            FlowChips(items: GuideStyle.allCases) { style in
                let on = guide.styles.contains(style)
                return chip(style.title, selected: on) {
                    if on { model.options.guide.styles.remove(style) } else { model.options.guide.styles.insert(style) }
                }
            }

            TextField("Anything else? e.g. one fish night", text: $model.options.guide.note, axis: .vertical)
                .lineLimit(1...3)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(minHeight: 48)
                .background(Color.surface, in: .rect(cornerRadius: 14))
                .foregroundStyle(.ink)

            AdaptiveStack(spacing: 8) {
                if !guide.isEmpty {
                    let standing = { var copy = guide; copy.note = ""; return copy }()
                    let isUsual = standing == model.options.standing
                    Button(isUsual ? "These are your usuals" : "Always start with these") {
                        model.options.standing = standing
                        model.options.save()
                    }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
                    .disabled(isUsual)
                    .accessibilityHint("Saves these choices as standing likes for every new week")
                    Button("Clear") { model.options.guide = WeekGuide() }
                        .font(.subheadline)
                        .frame(minHeight: 44)
                }
            }
        }
    }

    private func addField(_ prompt: String, text: Binding<String>, add: @escaping (String) -> Void) -> some View {
        HStack(spacing: 8) {
            TextField(prompt, text: text)
                .submitLabel(.done)
                .onSubmit { add(text.wrappedValue); text.wrappedValue = "" }
                .foregroundStyle(.ink)
            if !text.wrappedValue.trimmingCharacters(in: .whitespaces).isEmpty {
                Button("Add") { add(text.wrappedValue); text.wrappedValue = "" }
                    .font(.subheadline.weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .frame(minHeight: 48)
        .background(Color.surface, in: .rect(cornerRadius: 14))
    }

    private func chip(_ title: String, selected: Bool, danger: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if danger { Image(systemName: "xmark").font(.caption.weight(.bold)) }
                Text(title)
            }
            .font(.subheadline.weight(selected ? .semibold : .regular))
            .foregroundStyle(danger ? Color.dangertext : (selected ? Color.onaccent : Color.ink))
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .background(danger ? Color.dangertint : (selected ? Color.hero : Color.surface), in: .capsule)
            .overlay { if selected && !danger { Capsule().stroke(Color.accentline, lineWidth: 1) } }
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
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
                        .font(.subheadline)
                        .foregroundStyle(.muted)
                }
                if let message = model.message {
                    Label(message, systemImage: "exclamationmark.circle")
                        .font(.subheadline)
                        .foregroundStyle(.ink)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.warntint, in: .rect(cornerRadius: 14))
                }
                if !model.isDrafting { shopSummary }
                ForEach(Array(byDay.keys.sorted().enumerated()), id: \.element) { index, day in
                  if index < revealedDays {
                    Text(Calendar.current.isDateInToday(day) ? "Today" : day.formatted(.dateTime.weekday(.wide).day()))
                        .font(.headline)
                        .foregroundStyle(.ink)
                        .padding(.top, 6)
                        .accessibilityAddTraits(.isHeader)
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach((byDay[day] ?? []).sorted { $0.slot < $1.slot }) { meal in
                            DraftDayCard(day: meal, stock: stock[meal.id], note: note(meal), busy: model.phase != .ready,
                                         lock: { model.toggleLock(meal.id) },
                                         swap: { swapping = meal },
                                         pick: { picking = meal },
                                         remove: { model.remove(meal.id) },
                                         restore: { model.restore(meal.id) })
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

    /// The whole week's shop, so it's clear what accepting will mean (LARD-83).
    @ViewBuilder
    private var shopSummary: some View {
        let shop = model.shop
        if !shop.items.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Label("About \(shop.items.count) thing\(shop.items.count == 1 ? "" : "s") to buy", systemImage: "cart")
                    .font(.headline)
                    .foregroundStyle(.ink)
                Text(shop.items.joined(separator: ", "))
                    .font(.subheadline)
                    .foregroundStyle(.ink2)
                if !shop.shared.isEmpty {
                    Text("Used more than once: " + shop.shared.joined(separator: ", "))
                        .font(.subheadline)
                        .foregroundStyle(.accenttext)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.surface, in: .rect(cornerRadius: 16))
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
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.ink)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.ink, lineWidth: 1))
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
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
                .font(.body.weight(.semibold))
                .foregroundStyle(Color.onaccent)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(model.phase == .ready && model.mealCount > 0 ? Color.accent : Color.muted, in: .rect(cornerRadius: 14))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(model.phase != .ready || model.mealCount == 0)
            .accessibilityHint("Puts these meals in the plan and builds the shopping list")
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

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center) {
                Text(day.slot.label)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.muted)
                    .accessibilityLabel("\(day.day.formatted(.dateTime.weekday(.wide))) \(day.slot.singular)")
                Spacer(minLength: 8)
                if day.recipe != nil, !day.removed {
                    Button(action: lock) {
                        Image(systemName: day.locked ? "lock.fill" : "lock.open")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(day.locked ? Color.accenttext : Color.muted)
                            .frame(width: 44, height: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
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
        .background(Color.surface, in: .rect(cornerRadius: 16))
        .overlay {
            if day.locked { RoundedRectangle(cornerRadius: 16).stroke(Color.accentline, lineWidth: 1.5) }
        }
    }

    @ViewBuilder
    private var content: some View {
        if day.pending {
            VStack(alignment: .leading, spacing: 8) {
                Label { Text("Finding an idea…") } icon: { ProgressView().controlSize(.small) }
                    .font(.subheadline)
                    .foregroundStyle(.muted)
                RoundedRectangle(cornerRadius: 6).fill(Color.seg).frame(height: 18).padding(.trailing, 60)
                RoundedRectangle(cornerRadius: 6).fill(Color.seg).frame(height: 14).padding(.trailing, 120)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Finding an idea")
        } else if day.removed {
            AdaptiveStack(spacing: 8) {
                Text("No meal from the draft")
                    .font(.body)
                    .foregroundStyle(.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Add back", action: restore)
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
                    .disabled(busy)
            }
        } else if let recipe = day.recipe {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(recipe.title)
                    .font(.system(.headline, design: .rounded, weight: .heavy))
                    .foregroundStyle(.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let minutes = recipe.minutes {
                    Text("\(minutes) min")
                        .font(.subheadline)
                        .foregroundStyle(.muted)
                }
            }
            if let reason = day.reason {
                Text(reason.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(reason == .new ? Color.info : Color.accenttext)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(reason == .new ? Color.infotint : Color.accenttint, in: .capsule)
            }
            if let stock, !stock.uses.isEmpty {
                Text("Uses: " + stock.uses.joined(separator: ", "))
                    .font(.subheadline)
                    .foregroundStyle(.accenttext)
            }
            if let note {
                Text(note)
                    .font(.subheadline)
                    .foregroundStyle(.ink2)
            }
            if let stock, day.reason != .leftovers, day.reason != .again {
                Text(stock.buy.isEmpty ? "Nothing to buy" : "Buy: " + stock.buy.joined(separator: ", "))
                    .font(.subheadline)
                    .foregroundStyle(stock.buy.isEmpty ? Color.accenttext : Color.dangertext)
            }
            HStack(spacing: 8) {
                Button(action: swap) { cardButton("Swap", prominent: true) }
                    .buttonStyle(.plain)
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
                    .font(.body)
                    .foregroundStyle(.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Pick a meal", action: pick)
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
                    .disabled(busy)
            }
        }
    }

    private func cardButton(_ title: String, prominent: Bool) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(prominent ? Color.accenttext : Color.ink)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(prominent ? Color.accenttint : Color.clear, in: .rect(cornerRadius: 10))
            .overlay {
                if !prominent { RoundedRectangle(cornerRadius: 10).stroke(Color.line, lineWidth: 1) }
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

    var body: some View {
        NavigationStack {
            List {
                ForEach(options, id: \.recipe.id) { option in
                    Button {
                        choose(option.recipe, option.reason)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(option.recipe.title)
                                .font(.headline)
                                .foregroundStyle(.ink)
                            if let pitch = option.recipe.pitch {
                                Text(pitch).font(.subheadline).foregroundStyle(.ink2)
                            }
                            Text(option.reason.title + (option.recipe.minutes.map { " · \($0) min" } ?? ""))
                                .font(.caption)
                                .foregroundStyle(.muted)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
                if loading {
                    Label { Text("Asking Claude for more…") } icon: { ProgressView() }
                        .foregroundStyle(.muted)
                }
                if let error {
                    Text(error).font(.subheadline).foregroundStyle(.dangertext)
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
                    Text("No meals yet. Cook something, or get ideas from your pantry first.")
                        .foregroundStyle(.muted)
                }
                ForEach(filtered, id: \.recipe.id) { choice in
                    Button {
                        choose(choice.recipe, choice.reason)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(choice.recipe.title).foregroundStyle(.ink)
                            Text(choice.reason.title + (choice.recipe.fits(target.slot) ? "" : " · not usually a \(target.slot.singular)"))
                                .font(.caption).foregroundStyle(.muted)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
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
