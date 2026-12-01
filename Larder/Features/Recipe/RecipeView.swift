import SwiftData
import SwiftUI

/// One recipe: what you have and what to buy, the method, and "Cooked it".
/// Unfolded, ingredients and method sit side by side.
struct RecipeView: View {
    let route: RecipeRoute

    @Environment(HouseholdStore.self) private var store
    @Environment(\.modelContext) private var privateContext
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var servings: Int
    @State private var cooking: CookingSheetItem?
    @State private var swapping: PlanTarget?
    @State private var message: String?

    init(route: RecipeRoute) {
        self.route = route
        _servings = State(initialValue: route.recipe.servings)
    }

    private var entry: PlanEntry? { route.planEntry.flatMap { id in store.plan.first { $0.id == id } } }
    private var recipe: Recipe { entry?.recipe ?? route.recipe }
    private var ingredients: [Ingredient] { recipe.ingredients(forServings: servings) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                header
                if sizeClass == .regular {
                    HStack(alignment: .top, spacing: 16) {
                        ingredientList.frame(maxWidth: .infinity)
                        methodList.frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    ingredientList
                    methodList
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .safeAreaInset(edge: .bottom) { cookedBar.dynamicTypeSize(...DynamicTypeSize.accessibility1) }
        .background(Color.bg)
        .navigationTitle(entry.map { "\($0.day.formatted(.dateTime.weekday(.wide))) \($0.slot.singular)" } ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let entry {
                ToolbarItem(placement: .primaryAction) {
                    Button("Swap") { swapping = PlanTarget(day: entry.day, slot: entry.slot) }
                        .accessibilityHint("Pick a different meal for this day")
                }
            }
        }
        .navigationDestination(item: $swapping) { target in
            IdeasView(target: target)
        }
        .sheet(item: $cooking) { item in
            CookedItSheet(changes: item.changes) { confirmed in
                do {
                    try store.cooked(changes: confirmed, planEntry: entry?.id)
                    saveAsUsual(recipe)
                    let taken = confirmed.filter { $0.action != .keep }.count
                    message = taken == 0 ? "Marked as cooked." : "Updated \(taken) item\(taken == 1 ? "" : "s") in the pantry."
                } catch {
                    message = "Your pantry wasn't changed. Please try again."
                }
            }
        }
        .alert(message ?? "", isPresented: .constant(message != nil)) {
            Button("OK") { message = nil }
        }
    }

    /// Cooked recipes become usuals (one portion), so they can be logged in one tap.
    /// Usuals are private, so this goes to this person's own store, not the household's.
    private func saveAsUsual(_ recipe: Recipe) {
        let usuals = (try? privateContext.fetch(FetchDescriptor<Usual>())) ?? []
        if let usual = UsualBook.save(recipe: recipe, into: usuals) { privateContext.insert(usual) }
        try? privateContext.save()
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(recipe.title)
                .font(.system(.title, design: .rounded, weight: .heavy))
                .foregroundStyle(.ink)
            HStack(spacing: 8) {
                if let minutes = recipe.minutes { tag("\(minutes) min") }
                if let kcal = recipe.kcalPerServing {
                    tag("~\(kcal) kcal each")
                        .accessibilityLabel("About \(kcal) calories a serving, estimated")
                }
                Spacer(minLength: 0)
                servingsStepper
            }
        }
    }

    private func tag(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.surface, in: .rect(cornerRadius: 8))
    }

    private var servingsStepper: some View {
        HStack(spacing: 2) {
            Button { servings = max(1, servings - 1) } label: {
                Image(systemName: "minus").frame(width: 44, height: 44).contentShape(.rect)
            }
            .disabled(servings <= 1)
            .accessibilityLabel("Fewer servings")
            Text("\(servings)")
                .font(.body.weight(.semibold))
                .monospacedDigit()
                .frame(minWidth: 18)
                .accessibilityLabel("\(servings) servings")
            Button { servings = min(12, servings + 1) } label: {
                Image(systemName: "plus").frame(width: 44, height: 44).contentShape(.rect)
            }
            .disabled(servings >= 12)
            .accessibilityLabel("More servings")
        }
        .foregroundStyle(.ink)
        .buttonStyle(.plain)
        .background(Color.surface, in: .rect(cornerRadius: 10))
    }

    private var ingredientList: some View {
        VStack(spacing: 0) {
            ForEach(ingredients) { ingredient in
                IngredientRow(ingredient: ingredient, status: RecipeMatching.status(of: ingredient, in: store.pantry))
                if ingredient.id != ingredients.last?.id {
                    Divider().overlay(Color.linesoft)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .background(Color.surface, in: .rect(cornerRadius: 16))
    }

    private var methodList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("METHOD")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.muted)
                .padding(.top, sizeClass == .regular ? 0 : 4)
            ForEach(Array(recipe.method.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(index + 1).")
                        .monospacedDigit()
                        .foregroundStyle(.muted)
                    Text(step)
                        .foregroundStyle(.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.subheadline)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var cookedBar: some View {
        VStack(spacing: 6) {
            if let cookedAt = entry?.cookedAt {
                Label("Cooked \(cookedAt.formatted(.dateTime.weekday(.wide)))", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.accenttext)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Color.accenttint, in: .rect(cornerRadius: 14))
            } else {
                HStack(spacing: 10) {
                    if !RecipeMatching.missing(ingredients, in: store.pantry).isEmpty {
                        Button(action: addMissing) {
                            Text("Add missing")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.ink)
                                .frame(maxWidth: .infinity, minHeight: 50)
                                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.ink, lineWidth: 1))
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Adds what you don't have to the shopping list")
                    }
                    Button {
                        cooking = CookingSheetItem(changes: PantryDeduction.changes(for: ingredients, pantry: store.pantry))
                    } label: {
                        Text("Cooked it")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Color.onaccent)
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .background(Color.accent, in: .rect(cornerRadius: 14))
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
                Text("\"Cooked it\" takes the ingredients off your pantry")
                    .font(.caption)
                    .foregroundStyle(.muted)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .background(Color.bg)
    }
}

extension RecipeView {
    /// "Add missing": what this recipe needs that the pantry doesn't have, onto the shopping list.
    fileprivate func addMissing() {
        let reason = entry.map { "\($0.day.formatted(.dateTime.weekday(.wide))) · \(recipe.title)" } ?? recipe.title
        let items = RecipeMatching.missing(ingredients, in: store.pantry).map { ingredient in
            ShoppingItem(name: ingredient.name,
                         quantity: ingredient.quantity.map { ShoppingPlanner.roundUp($0, unit: ingredient.unit) },
                         unit: ingredient.unit, aisle: ShoppingAisle.classify(ingredient.name), note: reason, origin: .manual)
        }
        do {
            let added = try store.addToShopping(items)
            message = added == 0 ? "They're already on the shopping list." : "Added \(added) to the shopping list."
        } catch {
            message = "Your shopping list wasn't changed. Please try again."
        }
    }
}

private struct CookingSheetItem: Identifiable {
    let id = UUID()
    let changes: [PantryChange]
}

private struct IngredientRow: View {
    let ingredient: Ingredient
    let status: IngredientStatus

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().fill(dot)
                Image(systemName: symbol)
                    .font(.system(size: 9, weight: .heavy))
                    .foregroundStyle(Color.onaccent)
            }
            .frame(width: 18, height: 18)
            .accessibilityHidden(true)
            Text(ingredient.displayText)
                .font(.subheadline)
                .foregroundStyle(.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(labelColour)
        }
        .frame(minHeight: 40)
        .accessibilityElement(children: .combine)
    }

    private var dot: Color {
        switch status {
        case .have: .accent
        case .staple: .linestrong
        case .buy: .danger
        }
    }

    private var symbol: String {
        switch status {
        case .have: "checkmark"
        case .staple: "minus"
        case .buy: "plus"
        }
    }

    private var label: String {
        switch status {
        case .have: "Have"
        case .staple: "Staple"
        case .buy: "Buy"
        }
    }

    private var labelColour: Color {
        switch status {
        case .have: .accenttext
        case .staple: .muted
        case .buy: .dangertext
        }
    }
}

#Preview("Recipe · light") {
    NavigationStack { RecipeView(route: RecipeRoute(recipe: Recipe.samples[0])) }
        .environment(HouseholdStore.preview())
        .environment(IdeasModel(service: FixtureMealIdeasService(delay: .zero)))
        .modelContainer(PrivateStore.preview())
        .preferredColorScheme(.light)
}

#Preview("Recipe · dark") {
    NavigationStack { RecipeView(route: RecipeRoute(recipe: Recipe.samples[0])) }
        .environment(HouseholdStore.preview())
        .environment(IdeasModel(service: FixtureMealIdeasService(delay: .zero)))
        .modelContainer(PrivateStore.preview())
        .preferredColorScheme(.dark)
}
