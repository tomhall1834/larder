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
    var openExercise: (PlannedDay) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("TODAY'S PLAN")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.muted)
            VStack(spacing: 0) {
                ForEach(Array(zip(MealSlot.allCases, entries)), id: \.0) { slot, entry in
                    row(slot, entry)
                    Divider().overlay(Color.linesoft)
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
            .background(Color.surface, in: .rect(cornerRadius: 16))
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
                        .font(.subheadline)
                        .foregroundStyle(entry?.recipe != nil ? Color.accenttext : Color.muted)
                        .frame(width: 36, height: 36)
                        .background(entry?.recipe != nil ? Color.accenttint : Color.bg, in: .rect(cornerRadius: 9))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(slot.label.uppercased())
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.muted)
                        Text(entry?.title ?? loggedTitle(slot) ?? "Nothing planned")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(entry?.recipe != nil || loggedTitle(slot) != nil ? Color.ink : Color.muted)
                        if let detail = detail(entry) ?? (entry == nil ? loggedDetail(slot) : nil) {
                            Text(detail).font(.caption).foregroundStyle(.muted)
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
            .buttonStyle(.plain)
            if entry?.cookedAt == nil {
                Button { swap(slot) } label: {
                    Image(systemName: entry == nil ? "plus" : "arrow.triangle.2.circlepath")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.accenttext)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("\(slot.label): \(entry?.title ?? loggedTitle(slot) ?? "nothing planned")\((detail(entry) ?? (entry == nil ? loggedDetail(slot) : nil)).map { ". " + $0 } ?? "")")
        .accessibilityHint(entry?.recipe != nil ? "Opens the recipe" : "Plans a meal")
        .accessibilityAction { if let entry, entry.recipe != nil { open(entry) } else { swap(slot) } }
        .accessibilityAction(named: entry == nil ? "Plan" : "Swap") { swap(slot) }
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
        if entry.cookedAt != nil { return ["Cooked", recipe.kcalText].compactMap { $0 }.joined(separator: " · ") }
        let need = RecipeMatching.needLine(recipe.ingredients, in: pantry)
        return [recipe.timeAndKcal, need].compactMap { $0 }.joined(separator: " · ")
    }
}
