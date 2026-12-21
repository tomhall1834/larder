import SwiftUI

/// Check an imported recipe before it's kept (Tommy, 21/12): the name, servings and ingredients,
/// editable. Saving puts it under Saved in the recipe book for both of you; it can go straight into the
/// plan too, and then its missing ingredients join the shopping list. The method stays on the page.
struct RecipeImportReview: View {
    @State var recipe: Recipe
    /// Called once it's saved, to close the browser too.
    var done: () -> Void

    @Environment(HouseholdStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var addToPlan = false
    @State private var day = Calendar.current.startOfDay(for: .now)
    @State private var slot: MealSlot = .dinner
    @State private var problem: String?

    private var trimmedTitle: String { recipe.title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSave: Bool { !trimmedTitle.isEmpty && !recipe.ingredients.isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $recipe.title, axis: .vertical)
                        .font(.dm(.headline))
                        .frame(minHeight: 44)
                    Stepper(value: $recipe.servings, in: 1...24) {
                        Text("Serves \(recipe.servings)")
                    }
                    .frame(minHeight: 44)
                    if let detail = recipe.timeAndKcal {
                        Text(detail).font(.dm(.subheadline)).foregroundStyle(.muted)
                    }
                } footer: {
                    if let url = RecipeImport.sourceURL(recipe) {
                        Text("The method stays on \(RecipeImport.siteName). The recipe links to it: \(url.host() ?? "")")
                    }
                }
                .listRowBackground(Color.surface)

                Section {
                    ForEach($recipe.ingredients) { $ingredient in
                        IngredientEditRow(ingredient: $ingredient)
                    }
                    .onDelete { recipe.ingredients.remove(atOffsets: $0) }
                } header: {
                    Text("Ingredients for \(recipe.servings)")
                } footer: {
                    Text("Swipe to remove one. Ones marked \"Always in\" never go on the shopping list.")
                }
                .listRowBackground(Color.surface)

                Section {
                    Toggle("Add to the plan", isOn: $addToPlan.animation())
                        .frame(minHeight: 44)
                    if addToPlan {
                        DatePicker("Day", selection: $day, in: Calendar.current.startOfDay(for: .now)..., displayedComponents: .date)
                        Picker("Meal", selection: $slot) {
                            ForEach(MealSlot.allCases) { Text($0.singular.capitalized).tag($0) }
                        }
                    }
                } footer: {
                    Text(problem ?? (addToPlan ? "What you don't have goes on the shopping list." : "It goes under Saved in the recipe book for both of you."))
                }
                .listRowBackground(Color.surface)
            }
            .scrollContentBackground(.hidden)
            .background(Color.bg)
            .navigationTitle("Check the recipe")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(!canSave)
                }
            }
        }
    }

    private func save() {
        var copy = recipe
        copy.title = trimmedTitle
        // The book shows a built-in recipe over an added one with the same name, so keep them apart.
        if RecipeBook.bundled.contains(where: { RecipeMatching.normalised($0.title) == RecipeMatching.normalised(copy.title) }) {
            copy.title += " (Good Food)"
        }
        do {
            if !store.isSaved(copy.title) { try store.toggleSaved(copy) }
            if addToPlan {
                try store.addToPlan(copy, on: day, slot: slot)
                _ = try? store.updateShoppingFromPlan()
            }
            Feedback.play(.success)
            dismiss()
            done()
        } catch {
            problem = "It wasn't saved. Please try again."
        }
    }
}

private struct IngredientEditRow: View {
    @Binding var ingredient: Ingredient

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Ingredient", text: $ingredient.name)
                .frame(minHeight: 36)
            HStack(spacing: 8) {
                TextField("Amount", value: $ingredient.quantity, format: .number.precision(.fractionLength(0...2)))
                    .keyboardType(.decimalPad)
                    .frame(maxWidth: 90, minHeight: 36)
                    .accessibilityLabel("Amount of \(ingredient.name)")
                Text(ingredient.unit == "count" ? "whole" : ingredient.unit)
                    .foregroundStyle(.muted)
                Spacer()
                Toggle("Always in", isOn: $ingredient.isStaple)
                    .font(.dm(.footnote))
                    .fixedSize()
            }
        }
        .font(.dm(.subheadline))
    }
}

#Preview("Light") {
    RecipeImportReview(recipe: RecipeImportPreview.recipe) {}
        .environment(HouseholdStore.preview())
}

#Preview("Dark") {
    RecipeImportReview(recipe: RecipeImportPreview.recipe) {}
        .environment(HouseholdStore.preview())
        .preferredColorScheme(.dark)
}

enum RecipeImportPreview {
    static let recipe = Recipe(title: "Easy chicken curry", minutes: 45, kcalPerServing: 450, servings: 4,
                               ingredients: [
                                   Ingredient(name: "Chicken thighs", quantity: 500, unit: "g"),
                                   Ingredient(name: "Onion", quantity: 1),
                                   Ingredient(name: "Chopped tomatoes", quantity: 1, unit: "tin"),
                                   Ingredient(name: "Vegetable oil", quantity: 2, unit: "tbsp", isStaple: true),
                               ],
                               method: [RecipeImport.methodStep(url: URL(string: "https://www.bbcgoodfood.com/recipes/easy-chicken-curry")!)])
}
