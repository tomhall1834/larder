import SwiftUI

/// What a meal card on Today offers (LARD-138). Pure, so it's tested.
enum MealCardAction: Equatable {
    /// Something's logged for this meal.
    case logged
    /// A planned meal not logged yet: "Log it" opens the recipe's sheet, which logs it and
    /// updates the larder (Tommy, 08/12: always "Log it", never "Cooked it").
    case cookedIt
    /// A planned meal already taken out of the larder: logs in one tap.
    case logIt
    /// Nothing planned or logged: open Log food for this meal.
    case log

    static func choose(slot: MealSlot, entry: PlanEntry?, loggedCount: Int) -> MealCardAction {
        if loggedCount > 0 { return .logged }
        guard let entry, let recipe = entry.recipe, !recipe.isOutline else { return .log }
        if entry.cookedAt == nil { return .cookedIt }
        return recipe.nutritionPerServing == nil ? .log : .logIt
    }
}

/// Breakfast, lunch and dinner as cards on Today (LARD-138, canvas "Today" in style C): what's
/// planned or logged, its calories, and one action.
struct TodayMealCards: View {
    let entries: [MealSlot: PlanEntry]
    let logged: [MealSlot: [FoodLogEntry]]
    let writing: Set<Recipe.ID>
    var open: (PlanEntry) -> Void
    var logIt: (PlanEntry) -> Void
    var cook: (PlanEntry) -> Void
    var log: (MealSlot) -> Void
    var plan: (MealSlot) -> Void
    /// Today's snacks and drinks, as a fourth card (Tommy, 08/12).
    var snacks: [FoodLogEntry] = []
    var logSnack: () -> Void = {}

    var body: some View {
        VStack(spacing: 8) {
            ForEach(MealSlot.allCases) { slot in card(slot) }
            snackCard
        }
    }

    private func card(_ slot: MealSlot) -> some View {
        let entry = entries[slot]
        let eaten = logged[slot] ?? []
        let action = MealCardAction.choose(slot: slot, entry: entry, loggedCount: eaten.count)
        return HStack(spacing: 12) {
            Button {
                // Something logged: tap to add another (Tommy, 08/12).
                if !eaten.isEmpty { log(slot) } else if let entry, entry.recipe != nil { open(entry) } else { plan(slot) }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: slot.symbol)
                        .font(.dm(.body))
                        .foregroundStyle(.accenttext)
                        .frame(width: 40, height: 40)
                        .background(Color.accenttint, in: .rect(cornerRadius: 6))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(slot.label.uppercased())
                            .font(.dm(.caption).weight(.bold))
                            .foregroundStyle(.muted)
                        Text(title(entry, eaten))
                            .font(.dm(.subheadline).weight(.semibold))
                            .foregroundStyle(entry == nil && eaten.isEmpty ? Color.muted : Color.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        if let detail = detail(entry, eaten) {
                            Text(detail)
                                .font(.dm(.caption))
                                .foregroundStyle(.muted)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.pressable)
            VStack(alignment: .trailing, spacing: 4) {
                if let kcal = kcal(entry, eaten) {
                    Text(kcal.formatted())
                        .font(.dm(.subheadline).weight(.bold).monospacedDigit())
                        .foregroundStyle(.ink)
                }
                actionView(action, slot: slot, entry: entry)
            }
        }
        .padding(12)
        .styleCCard(padding: 0)
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: actionName(action)) { perform(action, slot: slot, entry: entry) }
        .accessibilityAction(named: "Plan") { plan(slot) }
    }

    @ViewBuilder
    private func actionView(_ action: MealCardAction, slot: MealSlot, entry: PlanEntry?) -> some View {
        switch action {
        case .logged:
            loggedButton { log(slot) }
        case .log where entry == nil:
            // Nothing planned: Plan and Log side by side, so planning isn't hidden behind the
            // card (Tommy, 09/12).
            HStack(spacing: 6) {
                smallButton("Plan", filled: false) { plan(slot) }
                smallButton("Log", filled: false) { log(slot) }
            }
        case .cookedIt, .logIt, .log:
            smallButton(actionName(action), filled: false) { perform(action, slot: slot, entry: entry) }
        }
    }

    private func smallButton(_ title: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.dm(.caption).weight(.heavy))
                .foregroundStyle(.accenttext)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 10)
                .frame(minHeight: 30)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentline, lineWidth: StyleC.border))
                .frame(minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.pressable)
    }

    private func loggedButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label("Logged", systemImage: "checkmark")
                .font(.dm(.caption).weight(.bold))
                .foregroundStyle(.accenttext)
                .labelStyle(.titleAndIcon)
                .frame(minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.pressable)
    }

    /// Snacks and drinks: what's logged today, and Log for anything else. The one-tap usuals
    /// are in Log food.
    private var snackCard: some View {
        HStack(spacing: 12) {
            Button(action: logSnack) {
                HStack(spacing: 12) {
                    Image(systemName: "cup.and.saucer")
                        .font(.dm(.body))
                        .foregroundStyle(.accenttext)
                        .frame(width: 40, height: 40)
                        .background(Color.accenttint, in: .rect(cornerRadius: 6))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("SNACKS & DRINKS")
                            .font(.dm(.caption).weight(.bold))
                            .foregroundStyle(.muted)
                        Text(snacks.isEmpty ? "Nothing yet" : UsualBook.comboName(snacks.map(\.name)))
                            .font(.dm(.subheadline).weight(.semibold))
                            .foregroundStyle(snacks.isEmpty ? Color.muted : Color.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(snacks.map(\.loggedAt).max().map { "Logged \($0.formatted(date: .omitted, time: .shortened)) · tap to add more" }
                             ?? "Coffees, fruit, a biscuit")
                            .font(.dm(.caption))
                            .foregroundStyle(.muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.pressable)
            VStack(alignment: .trailing, spacing: 4) {
                if !snacks.isEmpty {
                    Text(snacks.reduce(0) { $0 + $1.kcal }.formatted())
                        .font(.dm(.subheadline).weight(.bold).monospacedDigit())
                        .foregroundStyle(.ink)
                    loggedButton(logSnack)
                } else {
                    Button(action: logSnack) {
                        Text("Log")
                            .font(.dm(.caption).weight(.heavy))
                            .foregroundStyle(.accenttext)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 30)
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentline, lineWidth: StyleC.border))
                            .frame(minHeight: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.pressable)
                }
            }
        }
        .padding(12)
        .styleCCard(padding: 0)
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: snacks.isEmpty ? "Log" : "Log more", logSnack)
    }

    private func actionName(_ action: MealCardAction) -> String {
        switch action {
        case .logged: "Log more"
        case .cookedIt, .logIt: "Log it"
        case .log: "Log"
        }
    }

    private func perform(_ action: MealCardAction, slot: MealSlot, entry: PlanEntry?) {
        switch action {
        case .cookedIt: if let entry { cook(entry) }
        case .logIt: if let entry { logIt(entry) }
        case .logged, .log: log(slot)
        }
    }

    private func title(_ entry: PlanEntry?, _ eaten: [FoodLogEntry]) -> String {
        if !eaten.isEmpty { return UsualBook.comboName(eaten.map(\.name)) }
        return entry?.title ?? "Nothing planned"
    }

    private func detail(_ entry: PlanEntry?, _ eaten: [FoodLogEntry]) -> String? {
        if let last = eaten.map(\.loggedAt).max() {
            return "Logged \(last.formatted(date: .omitted, time: .shortened)) · tap to add more"
        }
        guard let entry, let recipe = entry.recipe else { return "Plan a meal, or log what you had" }
        if recipe.isOutline { return writing.contains(recipe.id) ? "Writing the recipe…" : recipe.timeAndKcal }
        if entry.cookedAt != nil { return "Larder updated" }
        // Planned, not eaten yet: say so, so Log it reads as "once you've had it" (Tommy, 09/12).
        return (["Planned"] + [recipe.minutes.map { "\($0) min" }].compactMap { $0 } + ["tap for the recipe"])
            .joined(separator: " · ")
    }

    private func kcal(_ entry: PlanEntry?, _ eaten: [FoodLogEntry]) -> Int? {
        if !eaten.isEmpty { return eaten.reduce(0) { $0 + $1.kcal } }
        return entry?.recipe?.kcalPerServing
    }
}
