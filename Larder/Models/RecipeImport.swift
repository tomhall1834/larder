import Foundation

/// Importing one recipe from a web page Tommy has open (Tommy, 21/12): BBC Good Food, in Larder's own
/// browser. Only on his tap, one page at a time; no bulk import, no fetching pages by itself.
/// Only the name, servings, time, nutrition and ingredients are kept, with a link back to the page
/// for the method. The page's schema.org Recipe block is read first; Claude reads the page text only
/// when there isn't one. Pure, so it's tested.
enum RecipeImport {
    /// What the browser hands over from the page.
    struct Page: Sendable, Equatable {
        var url: URL
        var title: String
        /// The text of each `<script type="application/ld+json">` block.
        var jsonLD: [String]
        /// The page's main text, for Claude when there's no recipe block.
        var text: String
    }

    // MARK: Which pages

    /// Sites the import browser opens. Sign-in pages (BBC account) can be visited but never read.
    static let site = URL(string: "https://www.bbcgoodfood.com/")!
    static let siteName = "BBC Good Food"

    /// True on a page that may be a recipe: a Good Food page under /recipes/.
    static func canImport(_ url: URL?) -> Bool {
        guard let url, let host = url.host()?.lowercased(), url.scheme == "https" else { return false }
        guard host == "bbcgoodfood.com" || host.hasSuffix(".bbcgoodfood.com") else { return false }
        let path = url.path().lowercased()
        return path.hasPrefix("/recipes/") && path.count > "/recipes/".count
    }

    // MARK: Link back for the method

    static let methodPrefix = "Follow the method on "

    /// The single method step an imported recipe keeps: where to read the method.
    static func methodStep(site: String = siteName, url: URL) -> String {
        "\(methodPrefix)\(site): \(url.absoluteString)"
    }

    /// The page an imported recipe came from, read back from its method step.
    static func sourceURL(_ recipe: Recipe) -> URL? {
        guard recipe.method.count == 1, let step = recipe.method.first, step.hasPrefix(methodPrefix),
              let range = step.range(of: "https://") else { return nil }
        return URL(string: String(step[range.lowerBound...]).trimmingCharacters(in: .whitespaces))
    }

    /// "BBC Good Food", for the link's label.
    static func sourceName(_ recipe: Recipe) -> String? {
        guard sourceURL(recipe) != nil, let step = recipe.method.first,
              let colon = step.range(of: ": https://") else { return nil }
        return String(step[step.index(step.startIndex, offsetBy: methodPrefix.count)..<colon.lowerBound])
    }

    // MARK: schema.org Recipe

    /// The recipe in the page's JSON-LD, or nil if there isn't one with ingredients.
    static func recipe(fromJSONLD blocks: [String], url: URL) -> Recipe? {
        for block in blocks {
            guard let data = block.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { continue }
            if let node = findRecipe(json), let recipe = recipe(from: node, url: url) { return recipe }
        }
        return nil
    }

    private static func findRecipe(_ json: Any) -> [String: Any]? {
        if let array = json as? [Any] {
            for item in array { if let found = findRecipe(item) { return found } }
            return nil
        }
        guard let object = json as? [String: Any] else { return nil }
        if isRecipe(object["@type"]) { return object }
        if let graph = object["@graph"] { return findRecipe(graph) }
        if let main = object["mainEntity"] { return findRecipe(main) }
        return nil
    }

    private static func isRecipe(_ type: Any?) -> Bool {
        if let type = type as? String { return type.lowercased() == "recipe" }
        if let types = type as? [Any] { return types.contains { ($0 as? String)?.lowercased() == "recipe" } }
        return false
    }

    private static func recipe(from node: [String: Any], url: URL) -> Recipe? {
        let lines = strings(node["recipeIngredient"] ?? node["ingredients"])
        let ingredients = lines.compactMap(ingredient(fromLine:))
        guard !ingredients.isEmpty else { return nil }
        let title = cleanText(strings(node["name"]).first ?? "")
        guard !title.isEmpty else { return nil }
        let nutrition = node["nutrition"] as? [String: Any]
        let minutes = (node["totalTime"] as? String).flatMap(minutes(fromISO:))
            ?? [node["prepTime"], node["cookTime"]].compactMap { ($0 as? String).flatMap(minutes(fromISO:)) }.reduce(0, +)
        return Recipe(title: title,
                      minutes: minutes > 0 ? minutes : nil,
                      kcalPerServing: nutrition.flatMap { number($0["calories"]) }.map { Int($0.rounded()) },
                      servings: servings(node["recipeYield"]) ?? 2,
                      ingredients: ingredients,
                      method: [methodStep(url: url)],
                      mealTypes: mealTypes(strings(node["recipeCategory"])),
                      proteinG: nutrition.flatMap { number($0["proteinContent"]) },
                      carbsG: nutrition.flatMap { number($0["carbohydrateContent"]) },
                      fatG: nutrition.flatMap { number($0["fatContent"]) })
    }

    private static func strings(_ value: Any?) -> [String] {
        if let string = value as? String { return [string] }
        if let array = value as? [Any] { return array.flatMap { strings($0) } }
        if let object = value as? [String: Any] { return strings(object["text"] ?? object["name"]) }
        if let number = value as? NSNumber { return [number.stringValue] }
        return []
    }

    /// "350 calories", "20g", 12.5: the first number.
    static func number(_ value: Any?) -> Double? {
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { return number.doubleValue }
        guard let string = value as? String,
              let match = string.firstMatch(of: /(\d+(?:[.,]\d+)?)/) else { return nil }
        return Double(match.1.replacingOccurrences(of: ",", with: "."))
    }

    /// "Serves 4", "4", ["4", "4 servings"], "Makes 12": the first whole number, kept sensible.
    static func servings(_ value: Any?) -> Int? {
        for string in strings(value) {
            if let match = string.firstMatch(of: /(\d+)/), let count = Int(match.1), (1...24).contains(count) { return count }
        }
        return nil
    }

    /// "PT1H30M" → 90. "P0DT0H45M" → 45.
    static func minutes(fromISO value: String) -> Int? {
        guard let match = value.uppercased().wholeMatch(of: /P(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:\d+S)?)?/) else { return nil }
        let days = match.1.flatMap { Int($0) } ?? 0
        let hours = match.2.flatMap { Int($0) } ?? 0
        let mins = match.3.flatMap { Int($0) } ?? 0
        let total = days * 1440 + hours * 60 + mins
        return total > 0 ? total : nil
    }

    private static func mealTypes(_ categories: [String]) -> [MealType]? {
        let text = categories.joined(separator: " ").lowercased()
        var types: [MealType] = []
        if text.contains("breakfast") || text.contains("brunch") { types.append(.breakfast) }
        if text.contains("lunch") { types.append(.lunch) }
        if text.contains("dinner") || text.contains("main") || text.contains("supper") { types.append(.dinner) }
        return types.isEmpty ? nil : types
    }

    // MARK: Ingredient lines

    /// Units as written on recipe sites, to the unit Larder stores.
    private static let units: [(words: [String], unit: String)] = [
        (["kg", "kilo", "kilos", "kilogram", "kilograms"], "kg"),
        (["g", "gram", "grams", "gm", "gms"], "g"),
        (["ml", "millilitre", "millilitres", "milliliter", "milliliters"], "ml"),
        (["l", "litre", "litres", "liter", "liters"], "l"),
        (["tbsp", "tbsps", "tablespoon", "tablespoons", "tbs"], "tbsp"),
        (["tsp", "tsps", "teaspoon", "teaspoons"], "tsp"),
        (["cup", "cups"], "cup"),
        (["clove", "cloves"], "clove"),
        (["pinch", "pinches"], "pinch"),
        (["handful", "handfuls"], "handful"),
        (["bunch", "bunches"], "bunch"),
        (["tin", "tins", "can", "cans"], "tin"),
        (["pack", "packs", "packet", "packets", "pouch", "pouches"], "pack"),
        (["slice", "slices"], "slice"),
        (["sprig", "sprigs"], "sprig"),
        (["sheet", "sheets"], "sheet"),
        (["knob", "knobs"], "knob"),
        (["stick", "sticks"], "stick"),
        (["rasher", "rashers"], "rasher"),
        (["jar", "jars"], "jar"),
    ]

    /// Never bought: assumed in, as in Claude's recipes.
    private static let staples = ["salt", "pepper", "olive oil", "vegetable oil", "sunflower oil", "rapeseed oil",
                                  "water", "oil", "cooking spray", "black pepper", "sea salt"]

    private static let fractions: [Character: Double] = ["½": 0.5, "¼": 0.25, "¾": 0.75, "⅓": 1.0 / 3, "⅔": 2.0 / 3, "⅛": 0.125]

    /// "400g can chopped tomatoes" → chopped tomatoes, 1 tin. "2 tbsp olive oil" → olive oil, 2 tbsp, staple.
    /// "1 large onion, finely chopped" → large onion, 1. "salt and pepper" → staple, no amount.
    static func ingredient(fromLine raw: String) -> Ingredient? {
        var line = cleanText(raw)
        // Drop notes after a comma or in brackets: "onion, finely chopped", "butter (softened)".
        line = line.replacing(/\s*\([^)]*\)/, with: "")
        if let comma = line.firstIndex(of: ",") { line = String(line[..<comma]) }
        line = line.trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty else { return nil }

        var words = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        var quantity: Double?
        var unit = "count"

        // Leading amount: "2", "1½", "1/2", "2-3", "200g", "1.5kg".
        if let first = words.first, let (amount, rest) = leadingAmount(first) {
            quantity = amount
            words.removeFirst()
            if !rest.isEmpty { words.insert(rest, at: 0) }
            // "1 ½ tsp"
            if let next = words.first, let (extra, more) = leadingAmount(next), more.isEmpty, extra < 1 {
                quantity = amount + extra
                words.removeFirst()
            }
            if let word = words.first, let found = unitWord(word) {
                unit = found
                words.removeFirst()
                // "400g can chopped tomatoes", "2 x 400g tins": the tin is the unit to buy.
                if unit == "g" || unit == "ml", let word = words.first, let tin = unitWord(word), tin == "tin" || tin == "pack" {
                    words.removeFirst()
                    unit = tin
                    if quantity ?? 0 > 10 { quantity = 1 }
                }
            }
            if words.first?.lowercased() == "x", words.count > 1, let (size, rest) = leadingAmount(words[1]) {
                // "2 x 400g tins": count of tins.
                _ = size
                words.removeFirst(2)
                if !rest.isEmpty { words.insert(rest, at: 0) }
                if let word = words.first, unitWord(word) != nil { words.removeFirst() }
                if let word = words.first, let tin = unitWord(word) { unit = tin; words.removeFirst() } else { unit = "tin" }
            }
        }
        if words.first?.lowercased() == "of" { words.removeFirst() }
        var name = words.joined(separator: " ").trimmingCharacters(in: .whitespaces)
        name = name.replacing(/(?i)^(a |an )/, with: "")
        guard !name.isEmpty, name.rangeOfCharacter(from: .letters) != nil else { return nil }
        name = name.prefix(1).uppercased() + name.dropFirst()

        let lower = name.lowercased()
        let isStaple = staples.contains(lower) || lower.hasPrefix("salt and") || lower.hasPrefix("salt &")
            || (lower.contains("oil") && !lower.contains("chilli oil") && ["tbsp", "tsp", "count"].contains(unit) && (quantity ?? 1) <= 4)
        return Ingredient(name: String(name.prefix(80)), quantity: quantity, unit: unit, isStaple: isStaple)
    }

    private static func unitWord(_ word: String) -> String? {
        let key = word.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".,"))
        return units.first { $0.words.contains(key) }?.unit
    }

    /// "200g" → (200, "g"); "1½" → 1.5; "1/2" → 0.5; "2-3" → 2; "½" → 0.5.
    private static func leadingAmount(_ word: String) -> (Double, String)? {
        var total = 0.0
        var digits = ""
        var index = word.startIndex
        while index < word.endIndex, word[index].isNumber || word[index] == "." || word[index] == "/" {
            if let fraction = fractions[word[index]] { total += fraction } else { digits.append(word[index]) }
            index = word.index(after: index)
        }
        if digits.contains("/") {
            let parts = digits.split(separator: "/").compactMap { Double($0) }
            guard parts.count == 2, parts[1] > 0 else { return nil }
            total += parts[0] / parts[1]
        } else if !digits.isEmpty {
            guard let value = Double(digits) else { return nil }
            total += value
        }
        guard total > 0 else { return nil }
        var rest = String(word[index...])
        // A range: "2-3" keeps the first number.
        if rest.hasPrefix("-") || rest.hasPrefix("–") {
            rest = String(rest.drop { $0 == "-" || $0 == "–" || $0.isNumber || $0 == "." })
        }
        return (total, rest)
    }

    private static func cleanText(_ text: String) -> String {
        text.replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacing(/<[^>]+>/, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Claude's reply (no recipe block)

    /// Reads Claude's JSON. Nil recipe means Claude said the page isn't a recipe.
    static func parseClaude(_ reply: String, url: URL) throws(ClaudeError) -> Recipe? {
        guard let data = reply.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw .unreadableReply }
        guard json["is_recipe"] as? Bool == true else { return nil }
        let title = cleanText(json["title"] as? String ?? "")
        let rows = json["ingredients"] as? [[String: Any]] ?? []
        let ingredients: [Ingredient] = rows.compactMap { row in
            let name = cleanText(row["name"] as? String ?? "")
            guard !name.isEmpty else { return nil }
            let quantity = number(row["quantity"]).flatMap { $0 > 0 && $0 < 100_000 ? $0 : nil }
            let unit = (row["unit"] as? String).map { unitWord($0) ?? $0.lowercased() } ?? "count"
            return Ingredient(name: String(name.prefix(80)), quantity: quantity, unit: unit.isEmpty ? "count" : unit,
                              isStaple: row["is_staple"] as? Bool ?? false)
        }
        guard !title.isEmpty, !ingredients.isEmpty else { return nil }
        let servings = (json["servings"] as? Int).flatMap { (1...24).contains($0) ? $0 : nil } ?? 2
        let minutes = (json["minutes"] as? Int).flatMap { $0 > 0 && $0 < 24 * 60 ? $0 : nil }
        let kcal = (json["kcal_per_serving"] as? Int).flatMap { $0 > 0 && $0 < 5_000 ? $0 : nil }
        return Recipe(title: String(title.prefix(120)), minutes: minutes, kcalPerServing: kcal, servings: servings,
                      ingredients: ingredients, method: [methodStep(url: url)])
    }

    /// The page text for Claude: trimmed so the request stays small.
    static func textForClaude(_ page: Page, limit: Int = 12_000) -> String {
        "Page: \(page.title.prefix(200))\nAddress: \(page.url.absoluteString)\n\n" + String(page.text.prefix(limit))
    }
}
