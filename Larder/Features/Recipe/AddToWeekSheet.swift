import SwiftUI

/// "Add to this week" from a recipe that isn't planned yet (Tommy, 21/12): pick a day and a meal, and
/// it goes into the plan. Whatever the larder doesn't have goes on the shopping list with the rest of
/// the week's shopping.
struct AddToWeekSheet: View {
    let recipe: Recipe
    /// Called with what happened, for the recipe page's message.
    var added: (String) -> Void

    @Environment(HouseholdStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var day = Calendar.current.startOfDay(for: .now)
    @State private var slot: MealSlot
    @State private var problem: String?

    init(recipe: Recipe, added: @escaping (String) -> Void) {
        self.recipe = recipe
        self.added = added
        // Dinner unless it's only good for another meal.
        _slot = State(initialValue: MealSlot.allCases.last { recipe.fits($0) } ?? .dinner)
    }

    private var days: [Date] { WeekPlan.days() }

    /// The meal already in that slot, which this replaces.
    private var replacing: PlanEntry? {
        store.plan.first { Calendar.current.isDate($0.day, inSameDayAs: day) && $0.slot == slot && $0.recipe != nil }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Day") {
                    Picker("Day", selection: $day) {
                        ForEach(days, id: \.self) { date in
                            Text(AddToWeekText.day(date)).tag(date)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                .listRowBackground(Color.surface)

                Section {
                    Picker("Meal", selection: $slot) {
                        ForEach(MealSlot.allCases) { Text($0.singular.capitalized).tag($0) }
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    if let problem {
                        Text(problem)
                    } else if let old = replacing?.recipe, old.id != recipe.id {
                        Text("Replaces \(old.title). What you don't have goes on the shopping list.")
                    } else {
                        Text("What you don't have goes on the shopping list.")
                    }
                }
                .listRowBackground(Color.surface)
            }
            .scrollContentBackground(.hidden)
            .background(Color.bg)
            .navigationTitle("Add to this week")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Add", action: add) }
            }
        }
        .presentationDetents([.large])
    }

    private func add() {
        do {
            try store.addToPlan(recipe, on: day, slot: slot)
            let changes = try store.updateShoppingFromPlan()
            Feedback.play(.success)
            added(AddToWeekText.message(day: day, slot: slot, shopping: changes))
            dismiss()
        } catch {
            problem = "It wasn't added. Please try again."
        }
    }
}

/// Words for adding a recipe to the week. Pure, so it's tested.
enum AddToWeekText {
    /// "Today", "Tomorrow", "Wednesday 23".
    static func day(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return "Tomorrow"
        }
        return date.formatted(.dateTime.weekday(.wide).day())
    }

    /// "Added to Wednesday's dinner. 3 things on the shopping list."
    static func message(day date: Date, slot: MealSlot, shopping: ShoppingChanges, now: Date = .now,
                        calendar: Calendar = .current) -> String {
        let name = day(date, now: now, calendar: calendar)
        let when = name == "Today" ? "today's \(slot.singular)" : name == "Tomorrow" ? "tomorrow's \(slot.singular)"
            : "\(date.formatted(.dateTime.weekday(.wide)))'s \(slot.singular)"
        let count = shopping.inserts.count
        let list = count == 0 ? "You have everything, or it's already on the list."
            : "\(count) thing\(count == 1 ? "" : "s") on the shopping list."
        return "Added to \(when). \(list)"
    }
}

#Preview("Light") {
    AddToWeekSheet(recipe: RecipeImportPreview.recipe) { _ in }
        .environment(HouseholdStore.preview(withPlan: true))
}

#Preview("Dark") {
    AddToWeekSheet(recipe: RecipeImportPreview.recipe) { _ in }
        .environment(HouseholdStore.preview(withPlan: true))
        .preferredColorScheme(.dark)
}
