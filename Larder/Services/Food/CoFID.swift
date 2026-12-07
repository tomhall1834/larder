import Foundation

/// One food from UK CoFID 2021 (McCance and Widdowson's, Open Government Licence v3.0).
/// Values are per 100 g, or per 100 ml for alcoholic drinks.
struct CoFIDFood: Decodable, Identifiable, Equatable, Sendable {
    let code: String
    let name: String
    let group: String
    let kcal: Int
    let protein: Double?
    let fat: Double?
    let carbs: Double?
    let perMillilitre: Bool

    var id: String { code }

    enum CodingKeys: String, CodingKey {
        case code = "c", name = "n", group = "g", kcal = "k", protein = "p", fat = "f", carbs = "cb", ml
    }

    init(code: String, name: String, group: String = "", kcal: Int, protein: Double? = nil,
         fat: Double? = nil, carbs: Double? = nil, perMillilitre: Bool = false) {
        self.code = code
        self.name = name
        self.group = group
        self.kcal = kcal
        self.protein = protein
        self.fat = fat
        self.carbs = carbs
        self.perMillilitre = perMillilitre
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = try c.decode(String.self, forKey: .code)
        name = try c.decode(String.self, forKey: .name)
        group = try c.decodeIfPresent(String.self, forKey: .group) ?? ""
        kcal = try c.decode(Int.self, forKey: .kcal)
        protein = try c.decodeIfPresent(Double.self, forKey: .protein)
        fat = try c.decodeIfPresent(Double.self, forKey: .fat)
        carbs = try c.decodeIfPresent(Double.self, forKey: .carbs)
        perMillilitre = (try c.decodeIfPresent(Int.self, forKey: .ml) ?? 0) == 1
    }

    var unit: String { perMillilitre ? "ml" : "g" }

    var candidate: FoodCandidate {
        FoodCandidate(name: name,
                      nutrition: Nutrition(kcal: Double(kcal), protein: protein ?? 0, carbs: carbs ?? 0, fat: fat ?? 0),
                      source: .search, amount: .per100(unit: unit), detail: "UK CoFID · per 100 \(unit)")
    }
}

/// The bundled CoFID table and its search. Loaded once, off the main thread.
actor CoFIDDatabase {
    static let shared = CoFIDDatabase()
    private var foods: [CoFIDFood]?

    func all() -> [CoFIDFood] {
        if foods == nil { foods = Self.load() }
        return foods ?? []
    }

    func search(_ query: String, limit: Int = 40) -> [CoFIDFood] {
        if foods == nil { foods = Self.load() }
        return CoFIDSearch.search(query, in: foods ?? [], limit: limit)
    }

    static func load(bundle: Bundle = .main) -> [CoFIDFood] {
        guard let url = bundle.url(forResource: "cofid-2021", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let foods = try? JSONDecoder().decode([CoFIDFood].self, from: data) else { return [] }
        return foods
    }
}

/// Word search over CoFID names. Pure, so it's tested.
///
/// Every typed word must start a word in the name ("chick bre" finds "Chicken, breast, ..."),
/// singular or plural. Names that start with the first word, then shorter names, come first,
/// so "banana" puts "Bananas, flesh only" above "Bread, banana".
enum CoFIDSearch {
    static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_GB"))
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
    }

    static func search(_ query: String, in foods: [CoFIDFood], limit: Int = 40) -> [CoFIDFood] {
        let terms = words(query)
        guard !terms.isEmpty else { return [] }
        var scored: [(score: Int, food: CoFIDFood)] = []
        for food in foods {
            let nameWords = words(food.name)
            guard terms.allSatisfy({ term in nameWords.contains { matches($0, term) } }) else { continue }
            var score = food.name.count
            if let first = nameWords.first, matches(first, terms[0]) { score -= 1_000 }
            // Plain, raw or "average" entries are the likeliest everyday pick.
            if nameWords.contains("average") { score -= 20 }
            scored.append((score, food))
        }
        return scored.sorted { $0.score == $1.score ? $0.food.name < $1.food.name : $0.score < $1.score }
            .prefix(limit).map(\.food)
    }

    private static func matches(_ word: String, _ term: String) -> Bool {
        if word.hasPrefix(term) { return true }
        // "apples" typed, "apple" in the name.
        if term.count > 3, term.hasSuffix("s"), word.hasPrefix(String(term.dropLast())) { return true }
        return false
    }
}
