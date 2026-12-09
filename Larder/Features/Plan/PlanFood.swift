import SwiftUI

/// A plain food planned as a meal (Tommy, 09/12): a banana, yoghurt, a branded snack. Found in the
/// same databases as logging (UK CoFID, bundled, and Open Food Facts, online) and planned as a
/// one-line recipe with nothing to cook, so it logs and goes on the shopping list like any meal.
enum PlanFood {
    /// The method line a food gets, so it's never sent to Claude to be written up as a recipe.
    static let method = ["Nothing to cook."]

    /// `quantity` is grams (or ml) for a per-100 food, or portions otherwise. One serving.
    static func recipe(_ food: FoodCandidate, quantity: Double, slot: MealSlot) -> Recipe {
        let nutrition = food.nutrition(quantity: quantity)
        let ingredient: Ingredient
        switch food.amount {
        case .per100(let unit):
            ingredient = Ingredient(name: food.name, quantity: quantity.rounded(), unit: unit)
        case .portion:
            ingredient = Ingredient(name: food.name, quantity: quantity, unit: "portion")
        }
        return Recipe(title: food.name, minutes: 0, kcalPerServing: Int(nutrition.kcal.rounded()), servings: 1,
                      ingredients: [ingredient], method: method, pitch: food.detail,
                      mealTypes: [slot.mealType],
                      proteinG: nutrition.protein, carbsG: nutrition.carbs, fatG: nutrition.fat)
    }

    /// "95 kcal per 100 g", or "210 kcal a portion".
    static func perText(_ food: FoodCandidate) -> String {
        let kcal = Int(food.nutrition.kcal.rounded()).formatted()
        switch food.amount {
        case .per100(let unit): return "\(kcal) kcal per 100 \(unit)"
        case .portion: return "\(kcal) kcal a portion"
        }
    }
}

/// How much of a food to plan: grams for a per-100 food, portions otherwise. For one person; the
/// plan scales it to the household as it does recipes.
struct PlanFoodSheet: View {
    let food: FoodCandidate
    let slot: MealSlot
    let onPlan: (Recipe) -> Void

    @State private var quantity: Double
    @Environment(\.dismiss) private var dismiss

    init(food: FoodCandidate, slot: MealSlot, onPlan: @escaping (Recipe) -> Void) {
        self.food = food
        self.slot = slot
        self.onPlan = onPlan
        _quantity = State(initialValue: food.defaultQuantity)
    }

    private var isGrams: Bool { if case .per100 = food.amount { true } else { false } }
    private var unit: String { if case .per100(let unit) = food.amount { unit } else { "" } }
    private var choices: [Double] { PortionChoice.multipliers + [2] }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(food.name).font(.dm(.headline)).foregroundStyle(.ink)
                    if let detail = food.detail {
                        Text(detail).font(.dm(.subheadline)).foregroundStyle(.muted)
                    }
                }
                Section {
                    if isGrams {
                        HStack {
                            TextField("Amount", value: $quantity, format: .number.precision(.fractionLength(0)))
                                .keyboardType(.numberPad)
                                .font(.dm(.body))
                            Text(unit).foregroundStyle(.muted)
                            Stepper("Amount", value: $quantity, in: 0...2_000, step: 25).labelsHidden()
                        }
                        .frame(minHeight: 44)
                    } else {
                        Picker("Portions", selection: $quantity) {
                            ForEach(choices, id: \.self) { Text(PortionChoice.label($0)).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .frame(minHeight: 44)
                    }
                } header: {
                    Text("How much, for one person")
                } footer: {
                    let kcal = Int(food.nutrition(quantity: quantity).kcal.rounded())
                    Text("About \(kcal.formatted()) kcal each. The plan sizes it for everyone eating.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.bg)
            .navigationTitle("Plan \(slot.singular)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .pinnedConfirm) {
                    Button("Plan it") { onPlan(PlanFood.recipe(food, quantity: quantity, slot: slot)) }
                        .disabled(quantity <= 0)
                }
            }
        }
        .presentationDetents([.medium])
        .tint(.accent)
    }
}
