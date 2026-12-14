import Foundation
import SwiftData

enum UsualKind: String, CaseIterable, Identifiable, Sendable {
    case combo, meal, snack

    var id: Self { self }
    var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    var plural: String { title + "s" }

    /// Snacks are saved as snacks; breakfast, lunch and dinner as meals.
    static func saving(for meal: Meal) -> UsualKind { meal == .snack ? .snack : .meal }
}

/// Where a usual sits on Log food's list (Tommy, 14/12: the list got long). Worked out from the name
/// and amount unless the person picked one. Meals and combos sit under Meals.
enum UsualGroup: String, CaseIterable, Identifiable, Sendable {
    case drinks, fruit, snacks, misc, meals

    var id: Self { self }
    var title: String {
        switch self {
        case .drinks: "Drinks"
        case .fruit: "Fruit"
        case .snacks: "Snacks"
        case .misc: "Misc"
        case .meals: "Meals"
        }
    }

    /// What a snack-sized usual is, from its name and amount ("330 ml" is a drink).
    static func guess(name: String, amount: String?, kind: UsualKind) -> UsualGroup {
        let words = Set(CoFIDSearch.words(name))
        let text = UsualBook.key(name)
        func has(_ list: [String]) -> Bool {
            list.contains { term in
                if term.contains(" ") { return text.contains(term) }
                let plurals = [term, term + "s", term + "es"] + (term.hasSuffix("y") ? [term.dropLast() + "ies"] : [])
                return plurals.contains { words.contains($0) }
            }
        }
        if (has(drinkWords) && !has(notDrinkWords)) || Self.isLiquidAmount(amount) { return .drinks }
        if kind == .combo || (kind == .meal && !has(fruitWords) && !has(snackWords)) { return .meals }
        if has(fruitWords) { return .fruit }
        if has(miscWords) { return .misc }
        return .snacks
    }

    static func isLiquidAmount(_ amount: String?) -> Bool {
        guard let amount = amount?.lowercased() else { return false }
        return amount.range(of: #"\d\s*(ml|l|litres?|liters?|cl)\b"#, options: .regularExpression) != nil
    }

    static let drinkWords = ["coffee", "latte", "cappuccino", "flat white", "americano", "espresso", "mocha", "tea",
                             "juice", "smoothie", "milkshake", "shake", "water", "cola", "coke", "pepsi", "lemonade",
                             "squash", "beer", "lager", "ale", "cider", "wine", "prosecco", "gin", "vodka", "whisky",
                             "rum", "drink", "kombucha", "hot chocolate", "oat milk", "pint", "can of", "red bull",
                             "monster", "lucozade", "energy drink", "fanta", "sprite", "tonic", "soda"]
    /// Foods named after a drink: "Tea cake", "Rum and raisin ice cream", "Coffee walnut cake".
    static let notDrinkWords = ["cake", "teacake", "biscuit", "ice cream", "bread", "bun", "cookie", "loaf", "sponge",
                                "fudge", "truffle", "pudding", "trifle", "gateau", "tiramisu", "chocolate bar"]
    static let fruitWords = ["apple", "banana", "orange", "satsuma", "clementine", "tangerine", "pear", "grape",
                             "berry", "blueberry", "strawberry", "raspberry", "blackberry", "melon", "watermelon",
                             "pineapple", "mango", "kiwi", "peach", "nectarine", "plum", "cherry", "apricot", "fruit",
                             "fig", "date", "raisin", "sultana", "lychee", "papaya", "pomegranate", "grapefruit"]
    static let snackWords = ["bar", "crisp", "chocolate", "biscuit", "cookie", "nut", "almond", "cashew", "peanut",
                             "popcorn", "cracker", "rice cake", "yoghurt", "yogurt", "cake", "muffin", "flapjack",
                             "pretzel", "sweet", "jelly", "gum", "brownie", "doughnut", "donut", "snack", "kitkat",
                             "twix", "mars", "snickers", "hula hoops", "pringles", "oatcake", "seed", "trail mix"]
    static let miscWords = ["sauce", "butter", "oil", "sugar", "honey", "ketchup", "mayo", "mayonnaise", "dressing",
                            "jam", "spread", "syrup", "whey", "protein powder", "creatine", "vitamin", "supplement",
                            "milk", "cream", "gravy", "stock", "salt", "pepper", "relish", "chutney", "hummus", "dip"]
}

/// One thing inside a combo, e.g. "Flat white" in "Weekday breakfast".
struct UsualPart: Codable, Equatable, Sendable {
    var name: String
    var kcal: Int
    var proteinG: Double = 0
    var carbsG: Double = 0
    var fatG: Double = 0
    var amount: String?
    /// Set when it came from a photo estimate, so entries logged from it still show how sure it was.
    var confidence: String?

    var nutrition: Nutrition { Nutrition(kcal: Double(kcal), protein: proteinG, carbs: carbsG, fat: fatG) }
}

/// A saved meal, snack or combo, logged in one tap. Private (SwiftData, CloudKit private database).
/// Every property is defaulted and there are no unique constraints; duplicates are avoided by
/// matching on the name (`UsualBook.matching`).
@Model
final class Usual {
    var createdAt: Date = Date.now
    var name: String = ""
    var kindRaw: String = UsualKind.meal.rawValue
    var kcal: Int = 0
    var proteinG: Double = 0
    var carbsG: Double = 0
    var fatG: Double = 0
    /// The line under the name, e.g. "Barcode · 1 bar" or "1 portion · from your plan".
    var detail: String = ""
    /// What's logged, e.g. "1 portion" or "40 g".
    var amount: String?
    var timesLogged: Int = 0
    var lastLoggedAt: Date?
    /// Set when it was saved from a cooked recipe, so cooking it again updates it.
    var recipeID: String?
    /// For combos: the parts, as JSON `[UsualPart]`. Each part is logged as its own entry.
    var partsJSON: String?
    /// For usuals saved from a photo estimate: "low", "medium" or "high" (guardrails, rule 5).
    var confidence: String?
    /// The group the person picked on Log food's list; nil means worked out from the name (Tommy, 14/12).
    var groupRaw: String?

    init(name: String, kind: UsualKind, nutrition: Nutrition, detail: String = "", amount: String? = nil, now: Date = .now) {
        createdAt = now
        self.name = name
        kindRaw = kind.rawValue
        self.detail = detail
        self.amount = amount
        set(nutrition)
    }

    var kind: UsualKind {
        get { UsualKind(rawValue: kindRaw) ?? .meal }
        set { kindRaw = newValue.rawValue }
    }

    var nutrition: Nutrition { Nutrition(kcal: Double(kcal), protein: proteinG, carbs: carbsG, fat: fatG) }

    /// The picked group, else the one its name suggests.
    var group: UsualGroup {
        groupRaw.flatMap(UsualGroup.init(rawValue:)) ?? UsualGroup.guess(name: name, amount: amount, kind: kind)
    }

    var parts: [UsualPart] {
        get {
            guard let partsJSON, let data = partsJSON.data(using: .utf8) else { return [] }
            return (try? JSONDecoder().decode([UsualPart].self, from: data)) ?? []
        }
        set {
            partsJSON = (try? JSONEncoder().encode(newValue)).flatMap { String(data: $0, encoding: .utf8) }
        }
    }

    func set(_ nutrition: Nutrition) {
        let clean = FoodLimits.clean(nutrition)
        kcal = clean.roundedKcal
        proteinG = (clean.protein * 10).rounded() / 10
        carbsG = (clean.carbs * 10).rounded() / 10
        fatG = (clean.fat * 10).rounded() / 10
    }

    /// The line under the name, with the photo confidence when there is one.
    var fullDetail: String {
        [detail, confidence.map { "\($0) confidence" } ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var asPart: UsualPart {
        UsualPart(name: name, kcal: kcal, proteinG: proteinG, carbsG: carbsG, fatG: fatG, amount: amount, confidence: confidence)
    }
}

/// The rules for usuals: ordering, grouping, saving and logging. Pure, so it's tested.
enum UsualBook {
    static let logSource = "From your usuals"
    static let chipLimit = 4

    /// Names match ignoring case, accents and extra spaces.
    static func key(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_GB"))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func matching(_ name: String, in usuals: [Usual]) -> Usual? {
        let target = key(name)
        return usuals.first { key($0.name) == target }
    }

    /// Most used first, then most recently used, then newest.
    static func byUse(_ usuals: [Usual]) -> [Usual] {
        usuals.sorted { a, b in
            if a.timesLogged != b.timesLogged { return a.timesLogged > b.timesLogged }
            let aLast = a.lastLoggedAt ?? .distantPast, bLast = b.lastLoggedAt ?? .distantPast
            if aLast != bLast { return aLast > bLast }
            return a.createdAt > b.createdAt
        }
    }

    /// Usuals whose name has every typed word, most used first, for food search (LARD-104), so a
    /// food logged once comes back first next time. Combos are left out: they log several things.
    static func search(_ query: String, in usuals: [Usual], limit: Int = 5) -> [Usual] {
        let terms = CoFIDSearch.words(query)
        guard !terms.isEmpty else { return [] }
        return Array(byUse(usuals.filter { usual in
            guard usual.kind != .combo else { return false }
            let words = CoFIDSearch.words(usual.name)
            return terms.allSatisfy { term in words.contains { $0.hasPrefix(term) } }
        }).prefix(limit))
    }

    /// A usual picked in search, as a draft whose portions scale what was saved.
    static func candidate(_ usual: Usual) -> FoodCandidate {
        FoodCandidate(name: usual.name, nutrition: usual.nutrition, source: .search, amount: .portion,
                      detail: ["Yours", usual.amount].compactMap { $0 }.joined(separator: " · "))
    }

    /// The one-tap chips on Log food.
    static func chips(_ usuals: [Usual], limit: Int = chipLimit) -> [Usual] {
        Array(byUse(usuals).prefix(limit))
    }

    /// Log food's list in groups, each by use (Tommy, 14/12). For a snack, drinks, fruit, snacks and
    /// misc come first and meals last; for a meal, meals first. Empty groups are left out.
    static func shelves(_ usuals: [Usual], for meal: Meal) -> [(group: UsualGroup, usuals: [Usual])] {
        let order: [UsualGroup] = meal == .snack ? [.drinks, .fruit, .snacks, .misc, .meals]
                                                 : [.meals, .drinks, .fruit, .snacks, .misc]
        let sorted = byUse(usuals)
        return order.map { group in (group, sorted.filter { $0.group == group }) }.filter { !$0.usuals.isEmpty }
    }

    /// Combos, then meals, then snacks, each by use. Empty groups are left out.
    static func groups(_ usuals: [Usual], showing filter: UsualKind? = nil) -> [(kind: UsualKind, usuals: [Usual])] {
        UsualKind.allCases
            .filter { filter == nil || $0 == filter }
            .map { kind in (kind, byUse(usuals.filter { $0.kind == kind })) }
            .filter { !$0.usuals.isEmpty }
    }

    /// The entries one tap logs: one per part for a combo, otherwise one.
    static func entries(for usual: Usual, meal: Meal, at date: Date = .now) -> [FoodLogEntry] {
        let parts = usual.kind == .combo && !usual.parts.isEmpty ? usual.parts : [usual.asPart]
        return parts.map { part in
            let entry = FoodLogEntry(name: part.name, kcal: part.kcal, proteinG: part.proteinG, carbsG: part.carbsG,
                                     fatG: part.fatG, meal: meal.rawValue, source: logSource, loggedAt: date)
            entry.amount = part.amount
            entry.confidence = part.confidence
            return entry
        }
    }

    static func markLogged(_ usual: Usual, at date: Date = .now) {
        usual.timesLogged += 1
        usual.lastLoggedAt = date
    }

    /// The line under a usual saved from Log food, e.g. "Barcode · 1 portion" or "Photo, then edited · 1 portion".
    static func detail(for draft: LogDraft) -> String {
        let origin: String
        switch draft.candidate.source {
        case .photo:
            let edited = draft.kcalOverride != nil || key(draft.name) != key(draft.candidate.name)
            origin = edited ? "Photo, then edited" : "Photo estimate"
        case .claude: origin = "Claude estimate"
        case .barcode: origin = "Barcode"
        case .plan: origin = "From your plan"
        case .search: origin = "Search"
        }
        return "\(origin) · \(draft.amountText)"
    }

    /// Saves what's being logged as a usual, or updates the one with the same name.
    /// Returns the new usual, or nil if an existing one was updated.
    @discardableResult
    static func save(_ draft: LogDraft, meal: Meal, into usuals: [Usual], now: Date = .now) -> Usual? {
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let existing = matching(name, in: usuals), existing.kind != .combo {
            existing.name = name
            existing.set(draft.nutrition)
            existing.detail = detail(for: draft)
            existing.amount = draft.amountText
            existing.confidence = draft.confidence?.rawValue
            markLogged(existing, at: now)
            return nil
        }
        let usual = Usual(name: String(name.prefix(80)), kind: .saving(for: meal), nutrition: draft.nutrition,
                          detail: detail(for: draft), amount: draft.amountText, now: now)
        usual.confidence = draft.confidence?.rawValue
        markLogged(usual, at: now)
        return usual
    }

    /// Several things logged together (LARD-104), saved as a combo so the whole breakfast is one tap
    /// next time. Updates the combo with the same name instead. Each thing is saved on its own too.
    @discardableResult
    static func saveCombo(_ drafts: [LogDraft], into usuals: [Usual], now: Date = .now) -> Usual? {
        guard drafts.count > 1 else { return nil }
        let parts = drafts.map { draft in
            let values = draft.nutrition
            return UsualPart(name: String(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80)),
                             kcal: values.roundedKcal, proteinG: (values.protein * 10).rounded() / 10,
                             carbsG: (values.carbs * 10).rounded() / 10, fatG: (values.fat * 10).rounded() / 10,
                             amount: draft.amountText, confidence: draft.confidence?.rawValue)
        }
        let name = comboName(parts.map(\.name))
        if let existing = matching(name, in: usuals), existing.kind == .combo {
            var draft = UsualDraft(existing)
            draft.parts = parts
            draft.apply(to: existing)
            markLogged(existing, at: now)
            return nil
        }
        var draft = UsualDraft()
        draft.name = name
        draft.kind = .combo
        draft.parts = parts
        let usual = draft.makeUsual(now: now)
        markLogged(usual, at: now)
        return usual
    }

    /// "Weetabix, milk & sugar", from the short names.
    static func comboName(_ names: [String]) -> String {
        let short = names.map { name in
            // CoFID names put the food first: "Milk, semi-skimmed, pasteurised" → "Milk".
            String(name.split(separator: ",").first ?? Substring(name)).trimmingCharacters(in: .whitespaces)
        }
        let joined = short.count > 1 ? short.dropLast().joined(separator: ", ") + " & " + short.last! : short.joined()
        return String(joined.prefix(80))
    }

    /// "Save as a usual" on something already logged. Updates the usual with the same name instead.
    @discardableResult
    static func save(entry: FoodLogEntry, into usuals: [Usual], now: Date = .now) -> Usual? {
        let nutrition = entry.nutrition
        let detail = [entry.source, entry.amount ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        if let existing = matching(entry.name, in: usuals), existing.kind != .combo {
            existing.set(nutrition)
            existing.amount = entry.amount
            existing.confidence = entry.confidence
            if !detail.isEmpty, entry.source != logSource { existing.detail = detail }
            return nil
        }
        let kind: UsualKind = entry.meal == Meal.snack.rawValue ? .snack : .meal
        let usual = Usual(name: entry.name, kind: kind, nutrition: nutrition, detail: detail, amount: entry.amount, now: now)
        usual.confidence = entry.confidence
        return usual
    }

    /// "Cooked it" saves the recipe as a meal, one portion. Cooking it again updates it.
    /// Returns the new usual, or nil if one was updated or there are no calories to save.
    @discardableResult
    static func save(recipe: Recipe, into usuals: [Usual], now: Date = .now) -> Usual? {
        guard let nutrition = recipe.nutritionPerServing else { return nil }
        let id = recipe.id.uuidString
        if let existing = usuals.first(where: { $0.recipeID == id }) ?? matching(recipe.title, in: usuals),
           existing.kind != .combo {
            existing.recipeID = id
            existing.set(nutrition)
            existing.confidence = nil
            return nil
        }
        let usual = Usual(name: String(recipe.title.prefix(80)), kind: .meal, nutrition: nutrition,
                          detail: "1 portion · from your plan", amount: "1 portion", now: now)
        usual.recipeID = id
        return usual
    }
}

/// The add/edit form for a usual. Pure, so it's tested.
struct UsualDraft: Equatable {
    var name = ""
    var kind = UsualKind.meal
    var kcal: Int?
    var proteinG: Double?
    var carbsG: Double?
    var fatG: Double?
    var detail = ""
    /// For combos, in the order they were picked.
    var parts: [UsualPart] = []
    /// Kept from a photo estimate, and shown in the form (guardrails, rule 5).
    var confidence: String?
    /// nil: worked out from the name.
    var group: UsualGroup?

    init() {}

    init(_ usual: Usual) {
        name = usual.name
        kind = usual.kind
        kcal = usual.kcal
        proteinG = usual.proteinG
        carbsG = usual.carbsG
        fatG = usual.fatG
        detail = usual.detail
        parts = usual.parts
        confidence = usual.confidence
        group = usual.groupRaw.flatMap(UsualGroup.init(rawValue:))
    }

    var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var nutrition: Nutrition {
        if kind == .combo {
            return parts.reduce(Nutrition.zero) { total, part in
                Nutrition(kcal: total.kcal + part.nutrition.kcal, protein: total.protein + part.proteinG,
                          carbs: total.carbs + part.carbsG, fat: total.fat + part.fatG)
            }
        }
        return FoodLimits.clean(Nutrition(kcal: Double(kcal ?? 0), protein: proteinG ?? 0, carbs: carbsG ?? 0, fat: fatG ?? 0))
    }

    /// Why it can't be saved yet, or nil.
    var problem: String? {
        if trimmedName.isEmpty { return "Give it a name." }
        if kind == .combo {
            return parts.count < 2 ? "Pick at least two usuals for a combo." : nil
        }
        guard let kcal, kcal >= 0 else { return "Add the calories." }
        if Double(kcal) > FoodLimits.maxKcal { return "That's more than \(Int(FoodLimits.maxKcal).formatted()) kcal." }
        return nil
    }

    var comboDetail: String { parts.map(\.name).joined(separator: " + ") }

    func apply(to usual: Usual) {
        usual.name = String(trimmedName.prefix(80))
        usual.kind = kind
        usual.groupRaw = group?.rawValue
        usual.set(nutrition)
        if kind == .combo {
            usual.parts = parts
            usual.detail = comboDetail
            usual.amount = nil
            usual.confidence = nil
        } else {
            usual.partsJSON = nil
            usual.detail = detail.trimmingCharacters(in: .whitespacesAndNewlines)
            usual.confidence = confidence
        }
    }

    func makeUsual(now: Date = .now) -> Usual {
        let usual = Usual(name: "", kind: kind, nutrition: .zero, now: now)
        apply(to: usual)
        return usual
    }
}

extension Usual {
    /// The design's sample usuals, for previews and the simulator.
    static var samples: [Usual] {
        func make(_ name: String, _ kind: UsualKind, _ kcal: Double, _ p: Double, _ c: Double, _ f: Double,
                  _ detail: String, times: Int) -> Usual {
            let usual = Usual(name: name, kind: kind, nutrition: Nutrition(kcal: kcal, protein: p, carbs: c, fat: f),
                              detail: detail, amount: "1 portion")
            usual.timesLogged = times
            return usual
        }
        let porridge = make("Porridge & banana", .meal, 380, 12, 64, 8, "Search, then edited · 1 bowl", times: 9)
        let flatWhite = make("Flat white", .snack, 110, 6, 9, 6, "Semi-skimmed", times: 8)
        var combo = UsualDraft()
        combo.name = "Weekday breakfast"
        combo.kind = .combo
        combo.parts = [porridge.asPart, flatWhite.asPart]
        let breakfast = combo.makeUsual()
        breakfast.timesLogged = 5
        return [
            breakfast, porridge, flatWhite,
            make("Weekday lunch box", .meal, 520, 40, 55, 14, "Chicken, rice, greens · from recipe", times: 6),
            make("Chicken, leek & mushroom pie", .meal, 650, 32, 48, 36, "1 portion · from your plan", times: 1),
            make("Protein bar", .snack, 210, 20, 16, 8, "Barcode · 1 bar", times: 4),
            make("Greek yoghurt & honey", .snack, 150, 10, 18, 4, "Photo, then edited · 1 pot", times: 3),
        ]
    }
}
