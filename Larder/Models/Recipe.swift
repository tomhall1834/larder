import Foundation
import Synchronization

/// One ingredient line. `unit` is free text because recipes use spoons and sheets
/// as well as the pantry's units; `PantryUnits` converts where it can.
struct Ingredient: Identifiable, Hashable, Codable, Sendable {
    var id = UUID()
    var name: String
    /// Nil for "to taste" amounts.
    var quantity: Double?
    var unit: String = "count"
    /// The pantry item Claude said this uses, if it still exists.
    var pantryID: UUID?
    /// Salt, pepper, oil and the like: assumed to be in, never on the shopping list.
    var isStaple = false
    /// Estimated calories and macros for this whole amount, once worked out for leaving it out
    /// or adding it (Tommy, 10/12). Optional so older saved recipes still read.
    var kcal: Double? = nil
    var proteinG: Double? = nil
    var carbsG: Double? = nil
    var fatG: Double? = nil
    /// Added to this meal by hand, not part of the recipe as written.
    var added: Bool? = nil
    /// Left out of this meal; stored with the ingredients so it can be put back.
    var leftOut: Bool? = nil

    /// The stored estimate, if there is one.
    var nutrition: Nutrition? {
        get { kcal.map { Nutrition(kcal: $0, protein: proteinG ?? 0, carbs: carbsG ?? 0, fat: fatG ?? 0) } }
        set {
            kcal = newValue?.kcal
            proteinG = newValue?.protein
            carbsG = newValue?.carbs
            fatG = newValue?.fat
        }
    }

    /// "Chicken thighs, 4", "Mushrooms, 200 g", "Olive oil, 1 tbsp", "Salt".
    var displayText: String {
        guard let quantity else { return name }
        let number = quantity.formatted(.number.precision(.fractionLength(0...2)))
        switch PantryUnit(loose: unit) {
        case .count: return "\(name), \(number)"
        case .pack: return "\(name), \(quantity == 1 ? "1 pack" : "\(number) packs")"
        case .portion: return "\(name), \(quantity == 1 ? "1 portion" : "\(number) portions")"
        case .g, .kg, .ml, .l: return "\(name), \(number) \(PantryUnit(loose: unit)!.rawValue)"
        case nil: return "\(name), \(number) \(PantryUnits.plural(unit, quantity))"
        }
    }

    func scaled(by factor: Double) -> Ingredient {
        var copy = self
        copy.quantity = quantity.map { PantryUnits.tidy($0 * factor, unit: unit) }
        return copy
    }
}

/// A recipe from Claude. Kept as a value; stored as a `RecipeEntity` once it's in the plan.
struct Recipe: Identifiable, Hashable, Codable, Sendable {
    var id = UUID()
    var title: String
    var minutes: Int?
    /// Claude's estimate, shown as "~650 kcal each".
    var kcalPerServing: Int?
    /// The servings the ingredient amounts are written for.
    var servings: Int = 2
    var ingredients: [Ingredient]
    var method: [String]
    /// A short idea (LARD-72): one line on what it is. Ideas arrive without ingredients or method,
    /// which are fetched when the idea is opened or planned.
    var pitch: String? = nil
    /// The pantry items a short idea uses, from Claude's ids.
    var usesPantryIDs: [UUID]? = nil
    /// What a short idea needs buying, as short names.
    var toBuy: [String]? = nil
    /// Thumbs up or down after "Cooked it" (LARD-75). Nil until rated.
    var rating: MealRating? = nil
    /// "Easy", "Medium" or "Harder", for asked-for recipes (LARD-78). Not stored in the plan.
    var difficulty: String? = nil
    /// Which meals it's good for (LARD-79), from Claude, or from `MealTypeRules` for older recipes.
    var mealTypes: [MealType]? = nil
    /// Claude's estimate for one serving, in grams (LARD-87). Nil for recipes from before, and for short ideas.
    var proteinG: Double? = nil
    var carbsG: Double? = nil
    var fatG: Double? = nil
    /// Ingredients left out of this meal (Tommy, 10/12), to put back.
    var leftOut: [Ingredient]? = nil
    /// Saved to the recipe book with the bookmark (Tommy, 14/12). Only set on the book's own copies.
    var saved: Bool? = nil

    /// One serving's calories and macros, for the food log. Nil without a calorie estimate.
    var nutritionPerServing: Nutrition? {
        guard let kcal = kcalPerServing, kcal > 0 else { return nil }
        return Nutrition(kcal: Double(kcal), protein: proteinG ?? 0, carbs: carbsG ?? 0, fat: fatG ?? 0)
    }

    /// "~38 g protein · 45 g carbs · 30 g fat", if Claude gave them.
    var macrosText: String? {
        guard let protein = proteinG, let carbs = carbsG, let fat = fatG else { return nil }
        return "~\(Int(protein.rounded())) g protein · \(Int(carbs.rounded())) g carbs · \(Int(fat.rounded())) g fat"
    }

    /// The meals it's good for: Claude's answer, or a guess from the title for older recipes.
    var meals: Set<MealType> { Set(mealTypes ?? MealTypeRules.guess(self)) }

    /// The same recipe with its guessed meal types written in (the LARD-79 back-fill).
    var withMealTypes: Recipe {
        guard mealTypes == nil else { return self }
        var copy = self
        copy.mealTypes = MealTypeRules.guess(self)
        return copy
    }

    /// True if it can go in this slot of the plan.
    func fits(_ slot: MealSlot) -> Bool { meals.contains(slot.mealType) }

    /// "~650 kcal": Claude's estimate for one serving, if it gave one.
    var kcalText: String? { kcalPerServing.map { "~\($0.formatted()) kcal" } }

    /// "45 min · ~650 kcal", for lists of recipes (LARD-86).
    var timeAndKcal: String? {
        let parts = [minutes.map { "\($0) min" }, kcalText].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// True for a short idea that still needs its ingredients and method.
    var isOutline: Bool { ingredients.isEmpty || method.isEmpty }

    /// Ingredients for a different number of servings.
    func ingredients(forServings target: Int) -> [Ingredient] {
        guard target != servings, servings > 0 else { return ingredients }
        let factor = Double(target) / Double(servings)
        return ingredients.map { $0.scaled(by: factor) }
    }
}

/// A one-tap rating after cooking (LARD-75). No stars.
enum MealRating: String, Codable, Hashable, Sendable {
    case up, down
}

/// Whether an ingredient is in the pantry right now.
enum IngredientStatus: Equatable, Sendable {
    case have(PantryItem)
    case staple
    case buy
}

/// Matches recipe ingredients to what's in the pantry now. Pure, so it's tested.
enum RecipeMatching {
    /// Claude's pantry reference wins if that item still exists; otherwise match by name,
    /// picking the item to use first (soonest use-by).
    static func status(of ingredient: Ingredient, in pantry: [PantryItem]) -> IngredientStatus {
        if let item = match(ingredient, in: pantry) { return .have(item) }
        return ingredient.isStaple ? .staple : .buy
    }

    static func match(_ ingredient: Ingredient, in pantry: [PantryItem]) -> PantryItem? {
        if let id = ingredient.pantryID, let item = pantry.first(where: { $0.id == id }), item.staple != .out,
           canUse(item, for: ingredient) { return item }
        return candidates(ingredient, in: pantry).first
    }

    /// A cooked meal (leftovers, a batch portion) can only be a "portion" ingredient, as in a meal
    /// eaten from the freezer; its own ingredients were used when it was cooked.
    static func canUse(_ item: PantryItem, for ingredient: Ingredient) -> Bool {
        !item.isCookedMeal || ingredient.unit == PantryUnit.portion.rawValue
    }

    /// Every pantry item this ingredient could be, to use first at the front.
    static func candidates(_ ingredient: Ingredient, in pantry: [PantryItem]) -> [PantryItem] {
        let key = normalised(ingredient.name)
        // A staple marked Out isn't in the kitchen (LARD-140).
        // Leftovers and batch portions only stand in for a meal eaten from them (Tommy, 14/12).
        let pantry = pantry.filter { $0.staple != .out && canUse($0, for: ingredient) }
        let byName = key.isEmpty ? [] : pantry.filter { item in
            let name = normalised(item.name)
            return !name.isEmpty && (name == key || containsWord(name, key) || containsWord(key, name))
        }
        var result = PantrySorting.sorted(byName)
        if let id = ingredient.pantryID, let item = pantry.first(where: { $0.id == id }) {
            result.removeAll { $0.id == id }
            result.insert(item, at: 0)
        }
        return result
    }

    /// Ingredients to buy for this recipe at these servings.
    static func missing(_ ingredients: [Ingredient], in pantry: [PantryItem]) -> [Ingredient] {
        ingredients.filter { status(of: $0, in: pantry) == .buy }
    }

    /// "Uses: chicken, leeks, mushrooms": the pantry items this recipe uses up.
    static func usesLine(_ ingredients: [Ingredient], in pantry: [PantryItem]) -> String? {
        var seen = Set<UUID>()
        let names = ingredients.compactMap { ingredient -> String? in
            guard case .have(let item) = status(of: ingredient, in: pantry), seen.insert(item.id).inserted else { return nil }
            return item.name.lowercased()
        }
        return names.isEmpty ? nil : "Uses: " + names.joined(separator: ", ")
    }

    /// The "Uses" line for a card, from the ingredients or, for a short idea, the items Claude named.
    static func usesLine(for recipe: Recipe, in pantry: [PantryItem]) -> String? {
        guard recipe.isOutline else { return usesLine(recipe.ingredients, in: pantry) }
        var seen = Set<UUID>()
        let names = (recipe.usesPantryIDs ?? []).compactMap { id -> String? in
            guard seen.insert(id).inserted, let item = pantry.first(where: { $0.id == id }) else { return nil }
            return item.name.lowercased()
        }
        return names.isEmpty ? nil : "Uses: " + names.joined(separator: ", ")
    }

    /// The "Buy" line for a card, from the ingredients or, for a short idea, what Claude said to buy.
    static func needLine(for recipe: Recipe, in pantry: [PantryItem]) -> String {
        guard recipe.isOutline else { return needLine(recipe.ingredients, in: pantry) }
        let buy = (recipe.toBuy ?? []).map { $0.lowercased() }
        return buy.isEmpty ? "Nothing to buy" : "Buy: " + buy.joined(separator: ", ")
    }

    /// "Nothing to buy" or "Buy: puff pastry, parmesan".
    static func needLine(_ ingredients: [Ingredient], in pantry: [PantryItem]) -> String {
        let buy = missing(ingredients, in: pantry).map { $0.name.lowercased() }
        return buy.isEmpty ? "Nothing to buy" : "Buy: " + buy.joined(separator: ", ")
    }

    /// Freezer items this recipe uses that need defrosting first. Items named "Frozen …"
    /// (peas, mixed veg) are cooked from frozen, so they're left out.
    static func toDefrost(_ ingredients: [Ingredient], in pantry: [PantryItem]) -> [PantryItem] {
        var seen = Set<UUID>()
        return ingredients.compactMap { ingredient -> PantryItem? in
            guard case .have(let item) = status(of: ingredient, in: pantry),
                  item.location == .freezer,
                  !normalised(item.name).hasPrefix("frozen"),
                  seen.insert(item.id).inserted else { return nil }
            return item
        }
    }

    /// "Salmon fillets from the freezer: defrost Tuesday night", for a meal planned on `day`.
    /// Defrost the night before; for tonight's meal it's "defrost now". Nil when nothing needs it.
    static func defrostLine(_ ingredients: [Ingredient], in pantry: [PantryItem], cookingOn day: Date,
                            now: Date = .now, calendar: Calendar = .current) -> String? {
        let items = toDefrost(ingredients, in: pantry)
        guard !items.isEmpty else { return nil }
        let names = items.enumerated().map { index, item in
            let name = item.name.replacing(/\s*\(.*?\)/, with: "").trimmingCharacters(in: .whitespaces)
            return index == 0 ? name : name.lowercased()
        }
        let today = calendar.startOfDay(for: now)
        let cookDay = calendar.startOfDay(for: day)
        let daysAhead = calendar.dateComponents([.day], from: today, to: cookDay).day ?? 0
        let when: String
        switch daysAhead {
        case ...0: when = "defrost now"
        case 1: when = "defrost tonight"
        default:
            let nightBefore = calendar.date(byAdding: .day, value: -1, to: cookDay) ?? cookDay
            var style = Date.FormatStyle().weekday(.wide)
            style.calendar = calendar
            style.timeZone = calendar.timeZone
            when = "defrost \(nightBefore.formatted(style)) night"
        }
        return "\(names.formatted(.list(type: .and))) from the freezer: \(when)"
    }

    /// Lower-cased, diacritics folded, simple plural "s" dropped from each word,
    /// and brackets removed: "Leeks (trimmed)" → "leek".
    static func normalised(_ name: String) -> String {
        // Matching calls this for every pantry item against every ingredient, so it's remembered
        // (LARD-98: drafting from a big larder took seconds).
        if let known = normalisedCache.withLock({ $0[name] }) { return known }
        let result = computeNormalised(name)
        normalisedCache.withLock { cache in
            if cache.count > 5_000 { cache.removeAll() }
            cache[name] = result
        }
        return result
    }

    private static let normalisedCache = Mutex<[String: String]>([:])

    private static func computeNormalised(_ name: String) -> String {
        let folded = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .init(identifier: "en_GB"))
        let noBrackets = folded.replacing(/\(.*?\)/, with: "")
        let words = noBrackets
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map { word -> String in
                var w = String(word)
                if w.count > 3, w.hasSuffix("es"), ["oes", "hes", "ses", "xes"].contains(where: w.hasSuffix) { w.removeLast(2) }
                else if w.count > 3, w.hasSuffix("s"), !w.hasSuffix("ss") { w.removeLast() }
                return w
            }
        return words.joined(separator: " ")
    }

    /// True when `phrase` appears in `text` on word boundaries ("chicken" in "chicken thigh").
    private static func containsWord(_ text: String, _ phrase: String) -> Bool {
        (" " + text + " ").contains(" " + phrase + " ")
    }
}

extension Recipe {
    static let samples: [Recipe] = [
        Recipe(title: "Chicken, leek & mushroom pie", minutes: 45, kcalPerServing: 650, servings: 2,
               ingredients: [
                   Ingredient(name: "Chicken thighs", quantity: 4, unit: "count"),
                   Ingredient(name: "Leeks", quantity: 2, unit: "count"),
                   Ingredient(name: "Mushrooms", quantity: 200, unit: "g"),
                   Ingredient(name: "Double cream", quantity: 150, unit: "ml"),
                   Ingredient(name: "Butter", quantity: 20, unit: "g"),
                   Ingredient(name: "Puff pastry", quantity: 1, unit: "sheet"),
                   Ingredient(name: "Salt and pepper", quantity: nil, unit: "", isStaple: true),
               ],
               method: [
                   "Brown the chicken in the butter, then set it aside.",
                   "Soften the leeks and mushrooms for 8 minutes. Return the chicken, add the cream and season.",
                   "Tip into a dish, top with the pastry and bake at 200°C for 25 minutes.",
               ]),
        Recipe(title: "Spinach & cheddar frittata", minutes: 20, kcalPerServing: 420, servings: 2,
               ingredients: [
                   Ingredient(name: "Eggs", quantity: 6, unit: "count"),
                   Ingredient(name: "Spinach", quantity: 1, unit: "pack"),
                   Ingredient(name: "Cheddar", quantity: 80, unit: "g"),
                   Ingredient(name: "Olive oil", quantity: 1, unit: "tbsp", isStaple: true),
               ],
               method: [
                   "Wilt the spinach in a little oil in an ovenproof pan.",
                   "Beat the eggs with most of the cheddar, season and pour over the spinach.",
                   "Cook gently for 5 minutes, scatter the rest of the cheese on top and grill until set.",
               ]),
        Recipe(title: "Beef chilli & rice", minutes: 25, kcalPerServing: 610, servings: 2,
               ingredients: [
                   Ingredient(name: "Beef chilli (homemade)", quantity: 2, unit: "portion"),
                   Ingredient(name: "Basmati rice", quantity: 150, unit: "g"),
               ],
               method: [
                   "Defrost the chilli in the fridge overnight, or in the microwave.",
                   "Cook the rice, then reheat the chilli until piping hot.",
               ]),
    ]
}
