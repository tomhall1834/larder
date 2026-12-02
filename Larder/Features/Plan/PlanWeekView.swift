import SwiftUI

/// "Plan my week" (LARD-74): choose the days, get a draft, change any day, then Accept.
/// Nothing is written to the plan until Accept. Unfolded, the days sit in two columns.
struct PlanWeekView: View {
    let slot: MealSlot
    @Bindable var model: WeekDraftModel
    /// Called after Accept with how many things are on the shopping list for the plan.
    var onAccepted: (Int) -> Void

    @Environment(HouseholdStore.self) private var store
    @Environment(IdeasModel.self) private var ideas
    @Environment(\.dismiss) private var dismiss

    @State private var swapping: DraftDay?
    @State private var picking: DraftDay?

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
            SwapSheet(day: day.day, model: model) { recipe, reason in
                model.choose(recipe, reason: reason, for: day.day)
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(item: $picking) { day in
            PickSheet(day: day.day, choices: model.pickable) { recipe, _ in
                model.choose(recipe, reason: .yourPick, for: day.day)
            }
        }
    }

    // MARK: Setup

    private var week: [Date] { WeekPlan.days() }
    private var rows: [PlanEntry?] { WeekPlan.rows(store.plan, slot: slot, days: week) }

    private var setup: some View {
        let chosen = model.options.days(week: week, planned: rows)
        let planned = WeekDraftModel.plannedCount(week: week, plan: store.plan, slot: slot, options: model.options)
        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("A draft week of \(slot.title.lowercased())")
                        .font(.larderSection)
                        .foregroundStyle(.ink)
                    Text("Meals you've cooked before and saved ideas first, then Claude for any gaps. You can change any day before it goes in the plan.")
                        .font(.subheadline)
                        .foregroundStyle(.muted)
                }

                VStack(alignment: .leading, spacing: 8) {
                    sectionLabel("WHICH DAYS")
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 8)], spacing: 8) {
                        ForEach(Array(zip(week, rows)), id: \.0) { day, entry in
                            dayChip(day, entry: entry)
                        }
                    }
                }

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
                        Picker("Days already planned", selection: $model.options.mode) {
                            Text("Fill empty days").tag(WeekDraftOptions.Mode.fillGaps)
                            Text("Replace them").tag(WeekDraftOptions.Mode.replace)
                        }
                        .pickerStyle(.segmented)
                        Text(planned == 1 ? "1 day already has a meal." : "\(planned) days already have a meal.")
                            .font(.footnote)
                            .foregroundStyle(.muted)
                    }
                }

                Button {
                    model.start(week: week, plan: store.plan, pantry: store.pantry,
                                savedIdeas: ideas.savedIdeas(pantry: store.pantry), slot: slot)
                } label: {
                    Text(chosen.isEmpty ? "Nothing to plan" : "Draft \(chosen.count) \(chosen.count == 1 ? slot.singular : slot.title.lowercased())")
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

    private func dayChip(_ day: Date, entry: PlanEntry?) -> some View {
        let weekday = Calendar.current.component(.weekday, from: day)
        let included = !model.options.skippedWeekdays.contains(weekday)
        // A planned day is only drafted when replacing.
        let drafted = included && (entry == nil || model.options.mode == .replace)
        let status = !included ? "Skip" : entry == nil ? "Empty" : (drafted ? "Replace" : "Kept")
        return Button {
            if included { model.options.skippedWeekdays.insert(weekday) } else { model.options.skippedWeekdays.remove(weekday) }
        } label: {
            VStack(spacing: 2) {
                Text(Calendar.current.isDateInToday(day) ? "Today" : day.formatted(.dateTime.weekday(.abbreviated)))
                    .font(.subheadline.weight(.semibold))
                Text(status)
                    .font(.caption)
                    .foregroundStyle(drafted ? Color.onaccent.opacity(0.8) : Color.muted)
            }
            .foregroundStyle(drafted ? Color.onaccent : Color.ink)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(drafted ? Color.hero : Color.surface, in: .rect(cornerRadius: 12))
            // In dark mode hero and surface are close, so drafted days get an outline too.
            .overlay { if drafted { RoundedRectangle(cornerRadius: 12).stroke(Color.accentline, lineWidth: 1.5) } }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(day.formatted(.dateTime.weekday(.wide))), \(status)")
        .accessibilityHint(included ? "Leaves this day out" : "Includes this day")
        .accessibilityAddTraits(drafted ? .isSelected : [])
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.muted)
    }

    // MARK: Review

    private var review: some View {
        let stock = model.stock
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Your week")
                        .font(.larderSection)
                        .foregroundStyle(.ink)
                    Text(model.isDrafting ? "Filling the last days…" : "Lock what you like, swap the rest. Nothing's in the plan until you accept.")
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
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(model.days) { day in
                        DraftDayCard(day: day, stock: stock[day.day], busy: model.phase != .ready,
                                     lock: { model.toggleLock(day.day) },
                                     swap: { swapping = day },
                                     pick: { picking = day },
                                     remove: { model.remove(day.day) },
                                     restore: { model.restore(day.day) })
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .safeAreaInset(edge: .bottom) { reviewBar.dynamicTypeSize(...DynamicTypeSize.accessibility1) }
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
            .accessibilityHint("Redoes every day that isn't locked")

            Button {
                Task {
                    if let count = await model.accept(store: store, slot: slot, fullRecipe: { recipe, pantry throws(MealIdeasError) in
                        try await ideas.fullRecipe(recipe, pantry: pantry)
                    }) {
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

/// One day of the draft: the meal, why it was picked, what it uses, and what you can do with it.
private struct DraftDayCard: View {
    let day: DraftDay
    let stock: DraftStock?
    let busy: Bool
    var lock: () -> Void
    var swap: () -> Void
    var pick: () -> Void
    var remove: () -> Void
    var restore: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center) {
                Text(Calendar.current.isDateInToday(day.day) ? "Today" : day.day.formatted(.dateTime.weekday(.wide).day()))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.muted)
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
                    .accessibilityHint(day.locked ? "Regenerate can change this day" : "Keeps this meal when you regenerate")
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
            if let stock {
                Text(stock.buy.isEmpty ? "Nothing to buy" : "Buy: " + stock.buy.joined(separator: ", "))
                    .font(.subheadline)
                    .foregroundStyle(stock.buy.isEmpty ? Color.accenttext : Color.dangertext)
            }
            HStack(spacing: 8) {
                Button(action: swap) { cardButton("Swap", prominent: true) }
                    .buttonStyle(.plain)
                    .accessibilityHint("Shows other meals for this day")
                Menu {
                    Button("Pick a meal", systemImage: "list.bullet", action: pick)
                    Button("No meal this day", systemImage: "xmark", role: .destructive, action: remove)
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
    let day: Date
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
            .navigationTitle("Swap \(day.formatted(.dateTime.weekday(.wide)))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .task {
                options = model.alternatives(for: day)
                guard options.count < 3 else { return }
                loading = true
                switch await model.newAlternatives() {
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
    let day: Date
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
                            Text(choice.reason.title).font(.caption).foregroundStyle(.muted)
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
            .navigationTitle(day.formatted(.dateTime.weekday(.wide)))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }
}

#Preview("Plan my week · light") {
    PlanWeekView(slot: .dinner, model: WeekDraftModel(service: FixtureMealIdeasService(delay: .milliseconds(300)))) { _ in }
        .environment(HouseholdStore.preview(withPlan: true))
        .environment(IdeasModel(service: FixtureMealIdeasService(delay: .zero)))
        .preferredColorScheme(.light)
}

#Preview("Plan my week · dark") {
    PlanWeekView(slot: .dinner, model: WeekDraftModel(service: FixtureMealIdeasService(delay: .milliseconds(300)))) { _ in }
        .environment(HouseholdStore.preview(withPlan: true))
        .environment(IdeasModel(service: FixtureMealIdeasService(delay: .zero)))
        .preferredColorScheme(.dark)
}
