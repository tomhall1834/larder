import Foundation

/// Asking Claude about a food the food tables and Open Food Facts didn't have, e.g. "sourdough"
/// (Tommy, 07/12). Replies are estimates, so they show their confidence and can be edited, like
/// photo estimates (guardrails, rule 5).
enum FoodLookupParser {
    /// Up to 3 foods, per 100 g or ml, starting at their typical portion. Bad entries are dropped.
    static func parse(_ text: String) throws(PhotoEstimateError) -> [FoodCandidate] {
        guard let data = JSONText.stripCodeFence(text).data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let foods = object["foods"] as? [[String: Any]]
        else { throw .unreadable }
        return foods.prefix(3).compactMap { food -> FoodCandidate? in
            guard let rawName = food["name"] as? String, let kcal = number(food["kcal_per_100"]), kcal > 0, kcal <= 900
            else { return nil }
            let name = String(rawName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
            guard !name.isEmpty else { return nil }
            let portion = (food["portion"] as? String).map { String($0.prefix(40)) }.flatMap { $0.isEmpty ? nil : $0 }
            // Claude sometimes calls a drink grams (Tommy, 14/12), so a drink's name or portion overrides it.
            let unit = (food["unit"] as? String) == "ml" || isDrink(name: name, portion: portion) ? "ml" : "g"
            let grams = number(food["portion_g"]).map { min(max($0, 1), FoodLimits.maxGrams) }
            let confidence = (food["confidence"] as? String).flatMap(EstimateConfidence.init(rawValue:)) ?? .low
            let nutrition = FoodLimits.clean(Nutrition(kcal: kcal, protein: number(food["protein_per_100"]) ?? 0,
                                                       carbs: number(food["carbs_per_100"]) ?? 0,
                                                       fat: number(food["fat_per_100"]) ?? 0))
            let detail = [portion.map { p in grams.map { "\(p) ≈ \(Int($0.rounded())) \(unit)" } ?? p }, "Claude estimate"]
                .compactMap { $0 }.joined(separator: " · ")
            return FoodCandidate(name: name, nutrition: nutrition, source: .claude(confidence), amount: .per100(unit: unit),
                                 detail: detail, startQuantity: grams)
        }
    }

    /// A drink by its name ("Flat white", "Orange juice") or its portion ("1 glass", "330 ml").
    static func isDrink(name: String, portion: String?) -> Bool {
        if UsualGroup.guess(name: name, amount: nil, kind: .snack) == .drinks { return true }
        let words = Set(CoFIDSearch.words(name))
        if words.contains("milk") && !words.contains("chocolate") { return true }
        guard let portion = portion?.lowercased() else { return false }
        if UsualGroup.isLiquidAmount(portion) { return true }
        return ["glass", "bottle", "pint", "mug", "shot", "carton", "ml"].contains { portion.contains($0) }
    }

    private static func number(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number.doubleValue.isFinite ? number.doubleValue : nil
    }
}

protocol FoodLookupService: Sendable {
    func lookUp(_ query: String) async throws(PhotoEstimateError) -> [FoodCandidate]
}

struct ClaudeFoodLookupService: FoodLookupService {
    var client = ClaudeClient()

    func lookUp(_ query: String) async throws(PhotoEstimateError) -> [FoodCandidate] {
        guard let prompt = Prompts.text("food-lookup"), let schema = Prompts.data("food-lookup.schema", ext: "json") else {
            throw .claude(.badResponse)
        }
        let reply: String
        do {
            reply = try await client.jsonReply(.foodLookup, system: prompt, text: "They searched for: \(query.prefix(100))",
                                               schemaJSON: schema, effort: "low", maxTokens: 4_000)
        } catch {
            throw .claude(error)
        }
        return try FoodLookupParser.parse(reply)
    }
}

/// Canned reply for previews and the simulator (`-LarderPhotoFixture`, or `-LarderFixtures`).
struct FixtureFoodLookupService: FoodLookupService {
    static let reply = """
    {"foods":[
     {"name":"Sourdough bread","portion":"1 slice","portion_g":50,"unit":"g","kcal_per_100":250,
      "protein_per_100":9,"carbs_per_100":49,"fat_per_100":1.5,"confidence":"high"},
     {"name":"Sourdough bread, wholemeal","portion":"1 slice","portion_g":50,"unit":"g","kcal_per_100":235,
      "protein_per_100":10,"carbs_per_100":43,"fat_per_100":2,"confidence":"medium"}]}
    """
    var delay: Duration = .seconds(1)

    func lookUp(_ query: String) async throws(PhotoEstimateError) -> [FoodCandidate] {
        try? await Task.sleep(for: delay)
        return try FoodLookupParser.parse(Self.reply)
    }
}
