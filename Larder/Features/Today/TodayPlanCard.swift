import SwiftUI

/// Today's meals and session on the Today tab (LARD-90): open a recipe, swap a meal in one tap, or
/// open the workout. Everything for the week is on the Week tab.
struct TodayPlanCard: View {
    let entries: [PlanEntry?]
    let pantry: [PantryItem]
    let writing: Set<Recipe.ID>
    var exercise: (day: PlannedDay, state: DayState)?
    /// What's been logged for each meal today, shown where nothing's planned (LARD-104).
    var logged: [MealSlot: [FoodLogEntry]] = [:]
    var open: (PlanEntry) -> Void
    var swap: (MealSlot) -> Void
    /// "Cooked it" on the dinner row (LARD-137): opens the recipe with its Cooked it sheet.
    var cook: ((PlanEntry) -> Void)? = nil
    var openExercise: (PlannedDay) -> Void
    /// Off on Today since LARD-138, where the meals have their own cards: just the day's training.
    var showsMeals = true
    /// False on a past day from Today's ‹.
    var isToday = true

    var body: some View {
        if showsMeals || exercise != nil { card }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(showsMeals ? (isToday ? "TODAY'S PLAN" : "PLAN") : (isToday ? "TODAY'S TRAINING" : "TRAINING"))
                .font(.dm(.caption).weight(.semibold))
                .foregroundStyle(.muted)
            VStack(spacing: 0) {
                if showsMeals {
                    ForEach(Array(zip(MealSlot.allCases, entries)), id: \.0) { slot, entry in
                        row(slot, entry)
                        Divider().overlay(Color.linesoft)
                    }
                }
                if let exercise {
                    ExerciseRow(day: exercise.day, state: exercise.state) { openExercise(exercise.day) }
                        .padding(.horizontal, -6)
                    DayExtras(date: exercise.day.date, main: exercise.day)
                        .padding(.horizontal, -6)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 4)
            .styleCCard(padding: 0)
        }
    }

    @ViewBuilder
    private func row(_ slot: MealSlot, _ entry: PlanEntry?) -> some View {
        HStack(spacing: 4) {
            Button {
                if let entry, entry.recipe != nil { open(entry) } else { swap(slot) }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: slot.symbol)
                        .font(.dm(.subheadline))
                        .foregroundStyle(entry?.recipe != nil ? Color.accenttext : Color.muted)
                        .frame(width: 36, height: 36)
                        .background(entry?.recipe != nil ? Color.accenttint : Color.bg, in: .rect(cornerRadius: 9))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(slot.label.uppercased())
                            .font(.dm(.caption2).weight(.semibold))
                            .foregroundStyle(.muted)
                        Text(entry?.title ?? loggedTitle(slot) ?? "Nothing planned")
                            .font(.dm(.subheadline).weight(.medium))
                            .foregroundStyle(entry?.recipe != nil || loggedTitle(slot) != nil ? Color.ink : Color.muted)
                        if let detail = detail(entry) ?? (entry == nil ? loggedDetail(slot) : nil) {
                            Text(detail).font(.dm(.caption)).foregroundStyle(.muted)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if entry?.cookedAt != nil {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.accenttext)
                            .accessibilityHidden(true)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .padding(.vertical, 6)
                .contentShape(.rect)
            }
            .buttonStyle(.pressable)
            if let entry, let cook, canCook(slot, entry) {
                Button { cook(entry) } label: {
                    Text("Log it")
                        .font(.dm(.caption).weight(.heavy))
                        .foregroundStyle(.accenttext)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 10)
                        .frame(minHeight: 44)
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentline, lineWidth: StyleC.border)
                            .padding(.vertical, 8))
                        .contentShape(.rect)
                }
                .buttonStyle(.pressable)
                .accessibilityHidden(true)
            }
            if entry?.cookedAt == nil {
                Button { swap(slot) } label: {
                    Image(systemName: entry == nil ? "plus" : "arrow.triangle.2.circlepath")
                        .font(.dm(.subheadline).weight(.semibold))
                        .foregroundStyle(.accenttext)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.pressable)
                .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("\(slot.label): \(entry?.title ?? loggedTitle(slot) ?? "nothing planned")\((detail(entry) ?? (entry == nil ? loggedDetail(slot) : nil)).map { ". " + $0 } ?? "")")
        .accessibilityHint(entry?.recipe != nil ? "Opens the recipe" : "Plans a meal")
        .accessibilityAction { if let entry, entry.recipe != nil { open(entry) } else { swap(slot) } }
        .accessibilityAction(named: entry == nil ? "Plan" : "Swap") { swap(slot) }
        .accessibilityAction(named: "Log it") { if let entry, let cook, canCook(slot, entry) { cook(entry) } }
    }

    private func canCook(_ slot: MealSlot, _ entry: PlanEntry) -> Bool {
        slot == .dinner && entry.cookedAt == nil && entry.recipe.map { !$0.isOutline } == true
    }

    private func loggedTitle(_ slot: MealSlot) -> String? {
        guard let entries = logged[slot], !entries.isEmpty else { return nil }
        return UsualBook.comboName(entries.map(\.name))
    }

    private func loggedDetail(_ slot: MealSlot) -> String? {
        guard let entries = logged[slot], !entries.isEmpty else { return nil }
        return "Logged · \(entries.reduce(0) { $0 + $1.kcal }) kcal"
    }

    private func detail(_ entry: PlanEntry?) -> String? {
        guard let entry, let recipe = entry.recipe else { return nil }
        if recipe.isOutline {
            return writing.contains(recipe.id) ? "Writing the recipe…" : recipe.timeAndKcal
        }
        if entry.cookedAt != nil { return ["Larder updated", recipe.kcalText].compactMap { $0 }.joined(separator: " · ") }
        let need = RecipeMatching.needLine(recipe.ingredients, in: pantry)
        return [recipe.timeAndKcal, need].compactMap { $0 }.joined(separator: " · ")
    }
}
