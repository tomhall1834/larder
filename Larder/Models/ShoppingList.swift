import Foundation

/// Rough supermarket sections, matching the design's FRESH / CHILLED / CUPBOARD headings.
enum ShoppingAisle: String, Codable, CaseIterable, Identifiable, Sendable {
    /// `staples`: spice-rack staples marked Out (LARD-140). Older app versions read it as Other.
    case fresh, chilled, frozen, cupboard, staples, other

    var id: Self { self }

    var title: String {
        switch self {
        case .fresh: "Fresh"
        case .chilled: "Chilled"
        case .frozen: "Frozen"
        case .cupboard: "Cupboard"
        case .staples: "Staples"
        case .other: "Other"
        }
    }

    /// Where a bought item goes in the pantry.
    var pantryLocation: StorageLocation {
        switch self {
        case .fresh, .chilled: .fridge
        case .frozen: .freezer
        case .cupboard, .staples, .other: .cupboard
        }
    }

    // Checked in this order, so "chicken stock" is cupboard before "chicken" is fresh,
    // and "coconut milk" is cupboard before "milk" is chilled.
    private static let keywords: [(ShoppingAisle, [String])] = [
        (.frozen, ["frozen", "ice cream", "ice"]),
        (.cupboard, ["tin", "tinned", "can", "canned", "chopped tomato", "passata", "tomato puree", "dried", "stock",
                     "stock cube", "rice", "pasta", "penne", "spaghetti", "fusilli", "noodle", "lasagne", "couscous",
                     "flour", "sugar", "oil", "vinegar", "sauce", "soy", "bean", "lentil", "chickpea", "oat", "cereal",
                     "spice", "cumin", "paprika", "turmeric", "cinnamon", "oregano", "black pepper", "peppercorn",
                     "salt", "honey", "jam", "peanut butter", "coconut milk", "mustard", "ketchup", "mayonnaise",
                     "cracker", "crisp", "biscuit", "tea", "coffee", "nut", "seed", "raisin", "chocolate", "baking"]),
        (.chilled, ["milk", "cream", "creme fraiche", "cheese", "cheddar", "parmesan", "mozzarella", "feta",
                    "halloumi", "mascarpone", "ricotta", "butter", "yoghurt", "yogurt", "egg", "pastry", "ham",
                    "bacon", "chorizo", "salami", "hummus", "houmous", "tofu", "pesto", "fresh pasta"]),
        (.fresh, ["chicken", "beef", "pork", "lamb", "mince", "sausage", "steak", "turkey", "duck", "salmon",
                  "cod", "haddock", "fish", "prawn", "tuna steak", "onion", "shallot", "leek", "garlic", "potato",
                  "carrot", "parsnip", "tomato", "broccoli", "tenderstem", "cauliflower", "spinach", "kale",
                  "cabbage", "lettuce", "salad", "rocket", "cucumber", "courgette", "aubergine", "pepper",
                  "mushroom", "celery", "squash", "pumpkin", "sweetcorn", "green bean", "pea", "asparagus",
                  "avocado", "lemon", "lime", "orange", "apple", "pear", "banana", "berry", "grape", "ginger",
                  "chilli", "parsley", "coriander", "basil", "mint", "thyme", "rosemary", "herb", "spring onion"]),
    ]

    static func classify(_ name: String) -> ShoppingAisle {
        let text = " " + RecipeMatching.normalised(name) + " "
        for (aisle, words) in keywords {
            for word in words where text.contains(" " + RecipeMatching.normalised(word) + " ") {
                return aisle
            }
        }
        return .other
    }
}

enum ShoppingOrigin: String, Codable, Sendable {
    /// Worked out from the week plan; "Update from plan" keeps it in step.
    case plan
    /// Typed in, or added from a recipe with "Add missing". Never removed automatically.
    case manual
}

/// One line on the shared shopping list. Stored as a `ShoppingItemEntity` in the household store.
struct ShoppingItem: Identifiable, Hashable, Sendable {
    var id = UUID()
    var name: String
    var quantity: Double?
    var unit: String = "count"
    var aisle: ShoppingAisle
    /// What it's for: "Monday · Chicken, leek & mushroom pie".
    var note: String?
    var origin: ShoppingOrigin = .manual
    /// A plan item the person swiped away; hidden, and not added back while the plan still needs it.
    var isDismissed = false
    var boughtAt: Date?
    /// The pantry item created when this was ticked, so unticking can take it back out.
    var pantryItemID: UUID?
    /// The Reminders item's external identifier (the same on every device).
    var reminderID: String?
    var createdAt: Date = .now

    var isBought: Bool { boughtAt != nil }
    var isActive: Bool { !isBought && !isDismissed }
    var key: String { RecipeMatching.normalised(name) }

    /// "Puff pastry, 1 sheet". Also the Reminders title.
    var displayText: String {
        Ingredient(name: name, quantity: quantity, unit: unit).displayText
    }

    /// The pantry item to add when this is ticked off.
    func pantryItem(now: Date = .now) -> PantryItem {
        var quantity = 1.0
        var unit = PantryUnit.count
        if let amount = self.quantity {
            if let pantryUnit = PantryUnit(loose: self.unit) {
                quantity = amount
                unit = pantryUnit
            } else if let ml = PantryUnits.convert(amount, from: self.unit, to: .ml) {
                quantity = ml
                unit = .ml
            } else {
                // "1 sheet" of pastry, "2 tbsp" of something: count the packet.
                unit = .pack
            }
        }
        return PantryItem(name: name, location: aisle.pantryLocation, quantity: quantity, unit: unit,
                          source: .shopping, addedAt: now)
    }
}

/// Something the week's meals need that the pantry doesn't cover.
struct ShoppingNeed: Equatable, Sendable {
    var name: String
    var quantity: Double?
    var unit: String
    var aisle: ShoppingAisle
    var note: String
    var key: String { RecipeMatching.normalised(name) }
}

struct ShoppingPlanResult: Equatable, Sendable {
    var needs: [ShoppingNeed]
    /// Ingredients left off because the pantry has them ("cheddar, eggs and cream").
    var covered: [String]
}

/// Works out the week's shopping from the plan and the pantry. Pure, so it's tested.
enum ShoppingPlanner {
    static func plan(_ entries: [PlanEntry], pantry: [PantryItem], days: [Date],
                     calendar: Calendar = .current) -> ShoppingPlanResult {
        guard let first = days.first, let last = days.last,
              let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: last))
        else { return ShoppingPlanResult(needs: [], covered: []) }
        let start = calendar.startOfDay(for: first)

        struct Gathered {
            var name: String
            var unit: String
            var amount: Double?
            var comparable: Bool
            var ingredients: [Ingredient]
            var reasons: [(day: Date, title: String)]
        }
        var order: [String] = []
        var gathered: [String: Gathered] = [:]
        // Staples that have run out go on the list under Staples; a recipe that uses one doesn't
        // add it a second time (LARD-140).
        let outStaples = pantry.filter { $0.staple == .out }

        let upcoming = entries
            .filter { $0.cookedAt == nil && $0.day >= start && $0.day < end }
            .sorted { $0.day < $1.day }
        for entry in upcoming {
            guard let recipe = entry.recipe else { continue }
            for ingredient in recipe.ingredients where !ingredient.isStaple {
                let key = RecipeMatching.normalised(ingredient.name)
                guard !key.isEmpty, RecipeMatching.candidates(ingredient, in: outStaples).isEmpty else { continue }
                if var existing = gathered[key] {
                    existing.ingredients.append(ingredient)
                    if !existing.reasons.contains(where: { calendar.isDate($0.day, inSameDayAs: entry.day) }) {
                        existing.reasons.append((entry.day, recipe.title))
                    }
                    if existing.comparable, let amount = existing.amount, let quantity = ingredient.quantity,
                       let converted = PantryUnits.convert(quantity, from: ingredient.unit, toText: existing.unit) {
                        existing.amount = amount + converted
                    } else {
                        existing.comparable = false
                        existing.amount = nil
                    }
                    gathered[key] = existing
                } else {
                    order.append(key)
                    gathered[key] = Gathered(name: ingredient.name, unit: ingredient.unit, amount: ingredient.quantity,
                                             comparable: ingredient.quantity != nil, ingredients: [ingredient],
                                             reasons: [(entry.day, recipe.title)])
                }
            }
        }

        var needs: [ShoppingNeed] = []
        var covered: [String] = []
        for key in order {
            guard let item = gathered[key] else { continue }
            let note = reasonText(item.reasons, calendar: calendar)
            let aisle = ShoppingAisle.classify(item.name)
            let candidates = pantryCandidates(for: item.ingredients, in: pantry)

            guard !candidates.isEmpty else {
                needs.append(ShoppingNeed(name: item.name, quantity: item.amount.map { roundUp($0, unit: item.unit) },
                                          unit: item.unit, aisle: aisle, note: note))
                continue
            }
            // There's some in. If we can't compare amounts, trust that it's enough.
            guard item.comparable, let amount = item.amount else {
                covered.append(item.name.lowercased())
                continue
            }
            var available = 0.0
            var allComparable = true
            for candidate in candidates {
                if let converted = PantryUnits.convert(candidate.quantity, from: candidate.unit.rawValue, toText: item.unit) {
                    available += converted
                } else {
                    allComparable = false
                }
            }
            let shortfall = amount - available
            if !allComparable || shortfall <= amount * 0.05 {
                covered.append(item.name.lowercased())
            } else {
                needs.append(ShoppingNeed(name: item.name, quantity: roundUp(shortfall, unit: item.unit),
                                          unit: item.unit, aisle: aisle, note: note + " · you have some"))
            }
        }
        for staple in outStaples.sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
        where !needs.contains(where: { $0.key == RecipeMatching.normalised(staple.name) }) {
            needs.append(ShoppingNeed(name: staple.name, quantity: nil, unit: "", aisle: .staples, note: "Run out"))
        }
        return ShoppingPlanResult(needs: needs, covered: covered)
    }

    /// Every pantry item the ingredient lines could be using: Claude's references, plus name matches.
    private static func pantryCandidates(for ingredients: [Ingredient], in pantry: [PantryItem]) -> [PantryItem] {
        var seen = Set<UUID>()
        var result: [PantryItem] = []
        for ingredient in ingredients {
            for item in RecipeMatching.candidates(ingredient, in: pantry) where seen.insert(item.id).inserted {
                result.append(item)
            }
        }
        return result
    }

    /// Whole things round up (you can't buy 1.2 leeks); weights and volumes round sensibly.
    static func roundUp(_ value: Double, unit: String) -> Double {
        switch PantryUnits.measure(unit)?.0 {
        case .count, .pack, .portion: max(1, value.rounded(.up))
        case .mass, .volume: PantryUnits.tidy(value, unit: unit)
        case nil: max(0.5, (value * 2).rounded(.up) / 2)
        }
    }

    /// "Monday · Chicken, leek & mushroom pie", or "Mon, Thu" when it's for several days.
    static func reasonText(_ reasons: [(day: Date, title: String)], calendar: Calendar = .current) -> String {
        if reasons.count == 1, let only = reasons.first {
            let style = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).weekday(.wide)
            return "\(only.day.formatted(style)) · \(only.title)"
        }
        let style = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).weekday(.abbreviated)
        return reasons.map { $0.day.formatted(style) }.joined(separator: ", ")
    }
}

/// What "Update from plan" changes on the list.
struct ShoppingChanges: Equatable, Sendable {
    var inserts: [ShoppingItem] = []
    var updates: [ShoppingItem] = []
    var deletes: [ShoppingItem.ID] = []

    var isEmpty: Bool { inserts.isEmpty && updates.isEmpty && deletes.isEmpty }
}

/// Brings the list in step with what the plan needs, without losing anything the person did.
/// Pure, so it's tested.
///
/// - Plan items still needed are updated; plan items no longer needed are removed.
/// - Swiped-away plan items stay hidden while still needed.
/// - Ticked items and typed-in items are never touched, and stop a duplicate being added.
enum ShoppingDiff {
    static func changes(needs: [ShoppingNeed], existing: [ShoppingItem], now: Date = .now) -> ShoppingChanges {
        var changes = ShoppingChanges()
        let needsByKey = Dictionary(needs.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        var handled = Set<String>()

        for item in existing {
            if item.origin == .manual || item.isBought {
                handled.insert(item.key)
                continue
            }
            guard let need = needsByKey[item.key] else {
                changes.deletes.append(item.id)
                continue
            }
            handled.insert(item.key)
            var updated = item
            updated.name = need.name
            updated.quantity = need.quantity
            updated.unit = need.unit
            updated.aisle = need.aisle
            updated.note = need.note
            if updated != item { changes.updates.append(updated) }
        }

        for need in needs where !handled.contains(need.key) {
            handled.insert(need.key)
            changes.inserts.append(ShoppingItem(name: need.name, quantity: need.quantity, unit: need.unit,
                                                aisle: need.aisle, note: need.note, origin: .plan, createdAt: now))
        }
        return changes
    }
}

/// What a larder change put back on the shopping list (Tommy, 21/12), for the larder's undo bar.
enum PantryShoppingNote {
    /// " · Chicken thighs on the shopping list for your plan", or "" when nothing was added.
    static func text(_ changes: ShoppingChanges) -> String {
        let names = changes.inserts.map(\.name)
        guard let first = names.first else { return "" }
        let what = names.count == 1 ? first : names.count == 2 ? "\(first) and \(names[1])" : "\(first) and \(names.count - 1) more"
        return " · \(what) on the shopping list for your plan"
    }
}
