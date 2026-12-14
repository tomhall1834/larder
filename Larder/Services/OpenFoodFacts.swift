import Foundation
import os

/// Barcode lookups on Open Food Facts (data under the ODbL; attribution is in Settings).
struct OpenFoodFacts: Sendable {
    enum LookupError: Error, Equatable {
        case invalidBarcode
        case notFound
        case offline
        case badResponse
        case noNutrition
        /// Name search refused or failing (Open Food Facts limits its old search page, 09/12).
        case busy

        var message: String {
            switch self {
            case .invalidBarcode: "Barcodes are 8 to 14 digits. Check the number and try again."
            case .notFound: "That barcode isn't on Open Food Facts yet. You can add the item by hand."
            case .offline: "Couldn't reach Open Food Facts. Check your connection and try again."
            case .badResponse: "Open Food Facts sent something unexpected. Try again, or add the item by hand."
            case .noNutrition: "Open Food Facts has this product but not its calories. Try searching for it instead."
            case .busy: "Open Food Facts search is busy. Try again in a minute, or ask Claude."
            }
        }
    }

    /// Open Food Facts asks every app to identify itself. Deliberately no personal contact details.
    static let userAgent = "Stockfit/0.1 (iOS; personal use)"
    static let fields = "code,product_name,product_name_en,generic_name,brands,quantity,product_quantity,product_quantity_unit"
    static let nutritionFields = "code,product_name,product_name_en,generic_name,brands,serving_size,serving_quantity,nutriments,quantity,nutrition_data_per"

    var session: URLSession = .shared
    private static let log = Logger(subsystem: "com.tommyhall.Larder", category: "OpenFoodFacts")

    /// Digits only, 8–14 long (EAN-8, UPC-A, EAN-13, GTIN-14). Spaces and dashes are ignored.
    static func normalisedBarcode(_ raw: String) -> String? {
        let digits = raw.filter { !$0.isWhitespace && $0 != "-" }
        guard (8...14).contains(digits.count), digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return digits
    }

    func lookUp(_ rawBarcode: String, location: StorageLocation) async throws(LookupError) -> PantryItem {
        guard let barcode = Self.normalisedBarcode(rawBarcode) else { throw .invalidBarcode }
        let data = try await productData(barcode, fields: Self.fields)
        return try Self.item(from: data, barcode: barcode, location: location)
    }

    /// For food logging: energy and macros per serving if the label gives one, else per 100 g.
    func lookUpNutrition(_ rawBarcode: String) async throws(LookupError) -> FoodCandidate {
        guard let barcode = Self.normalisedBarcode(rawBarcode) else { throw .invalidBarcode }
        let data = try await productData(barcode, fields: Self.nutritionFields)
        return try Self.candidate(from: data)
    }

    /// Branded foods by name, for food logging (LARD-104): "weetabix" finds Weetabix with its label
    /// calories, per serving when the label gives one. UK products, as Larder is used in the UK.
    func search(_ query: String, limit: Int = 12) async throws(LookupError) -> [FoodCandidate] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 2 else { return [] }
        // The search service first; the old search page (now limited to signed-in users at busy
        // times, 09/12) only if that fails.
        var offline = 0
        for url in [Self.searchURL(text), Self.legacySearchURL(text)] {
            var request = URLRequest(url: url, timeoutInterval: 20)
            request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            guard let (data, response) = try? await session.data(for: request) else { offline += 1; continue }
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let found = try? Self.candidates(fromSearch: data, limit: limit) else { continue }
            return found
        }
        throw offline == 2 ? .offline : .busy
    }

    /// Open Food Facts' search service (search-a-licious).
    static func searchURL(_ text: String) -> URL {
        var components = URLComponents(string: "https://search.openfoodfacts.org/search")!
        components.queryItems = [URLQueryItem(name: "q", value: String(text.prefix(60))),
                                 URLQueryItem(name: "page_size", value: "24"),
                                 URLQueryItem(name: "langs", value: "en"),
                                 URLQueryItem(name: "fields", value: nutritionFields)]
        return components.url!
    }

    static func legacySearchURL(_ text: String) -> URL {
        var components = URLComponents(string: "https://uk.openfoodfacts.org/cgi/search.pl")!
        components.queryItems = [URLQueryItem(name: "search_terms", value: String(text.prefix(60))),
                                 URLQueryItem(name: "search_simple", value: "1"),
                                 URLQueryItem(name: "action", value: "process"),
                                 URLQueryItem(name: "json", value: "1"),
                                 URLQueryItem(name: "page_size", value: "24"),
                                 URLQueryItem(name: "fields", value: nutritionFields)]
        return components.url!
    }

    /// Products with calories from a name search, one per name. Pure, so it's tested.
    static func candidates(fromSearch data: Data, limit: Int = 12) throws(LookupError) -> [FoodCandidate] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              // "hits" from the search service, "products" from the old search page.
              let products = (object["hits"] ?? object["products"]) as? [[String: Any]] else { throw .badResponse }
        var seen = Set<String>()
        var result: [FoodCandidate] = []
        for product in products {
            guard let candidate = try? candidate(product: product, source: .search), !name(from: product).isEmpty,
                  seen.insert(UsualBook.key("\(candidate.name) \(candidate.detail ?? "")")).inserted else { continue }
            result.append(candidate)
            if result.count == limit { break }
        }
        return result
    }

    private func productData(_ barcode: String, fields: String) async throws(LookupError) -> Data {
        var components = URLComponents(string: "https://world.openfoodfacts.org/api/v2/product/\(barcode)")!
        components.queryItems = [URLQueryItem(name: "fields", value: fields)]

        var request = URLRequest(url: components.url!, timeoutInterval: 20)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw .offline
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        // v2 answers 404 with {"status":0} for unknown products.
        guard status == 200 || status == 404 else {
            Self.log.error("Open Food Facts returned HTTP \(status, privacy: .public)")
            throw .badResponse
        }
        return data
    }

    /// Maps an Open Food Facts product response to a pantry item. Pure, so it's tested.
    static func item(from data: Data, barcode: String, location: StorageLocation,
                     now: Date = .now) throws(LookupError) -> PantryItem {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw .badResponse }
        let found = (object["status"] as? NSNumber)?.intValue == 1
        guard found, let product = object["product"] as? [String: Any] else { throw .notFound }

        let (quantity, unit) = amount(from: product)
        return PantryItem(name: name(from: product),
                          location: location,
                          quantity: quantity,
                          unit: unit,
                          useBy: nil,
                          source: .barcode,
                          addedAt: now,
                          barcode: barcode)
    }

    /// English name if there is one, else the main name, else the generic name, else the brand.
    static func name(from product: [String: Any]) -> String {
        let candidates = ["product_name_en", "product_name", "generic_name"]
            .compactMap { (product[$0] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let name = candidates.first(where: { !$0.isEmpty }) { return String(name.prefix(80)) }
        return brand(from: product) ?? ""
    }

    /// The first brand: "Weetabix, Weetabix Ltd" from the old API, or ["xx:Bundaberg"] from the
    /// search service, whose tags carry a language prefix.
    static func brand(from product: [String: Any]) -> String? {
        let first: Substring?
        if let text = product["brands"] as? String { first = text.split(separator: ",").first }
        else if let list = product["brands"] as? [String] { first = list.first.map { Substring($0) } }
        else { first = nil }
        guard var brand = first.map({ String($0).trimmingCharacters(in: .whitespaces) }), !brand.isEmpty else { return nil }
        if let colon = brand.firstIndex(of: ":"), brand.distance(from: brand.startIndex, to: colon) == 2 {
            brand = String(brand[brand.index(after: colon)...])
        }
        return brand.isEmpty ? nil : brand
    }

    /// Uses the structured product_quantity/unit fields when present, else parses
    /// the free-text "quantity" ("415 g", "1L", "4 x 125 g", "6 eggs"). Falls back to 1 pack.
    static func amount(from product: [String: Any]) -> (Double, PantryUnit) {
        let structuredQuantity: Double? = {
            if let number = product["product_quantity"] as? NSNumber { return number.doubleValue }
            if let text = product["product_quantity"] as? String { return Double(text.replacingOccurrences(of: ",", with: ".")) }
            return nil
        }()
        if let value = structuredQuantity, value > 0,
           let unitText = product["product_quantity_unit"] as? String,
           let converted = convert(value, unitText) {
            return converted
        }
        if let text = product["quantity"] as? String, let parsed = parse(quantityText: text) {
            return parsed
        }
        return (1, .pack)
    }

    static func parse(quantityText: String) -> (Double, PantryUnit)? {
        let text = quantityText.lowercased().replacingOccurrences(of: ",", with: ".")
        let number = #"(\d+(?:\.\d+)?)"#
        // Multipacks: "4 x 125 g" → 500 g.
        if let match = text.firstMatch(of: try! Regex(#"(\d+)\s*[x×]\s*"# + number + #"\s*([a-z]+)"#)),
           let count = Double(match.output[1].substring ?? ""),
           let each = Double(match.output[2].substring ?? ""),
           let unit = match.output[3].substring,
           let converted = convert(count * each, String(unit)) {
            return converted
        }
        if let match = text.firstMatch(of: try! Regex(number + #"\s*([a-z]+)"#)),
           let value = Double(match.output[1].substring ?? ""),
           let unit = match.output[2].substring {
            if let converted = convert(value, String(unit)) { return converted }
            // "6 eggs", "12 rolls": a count of things.
            return value > 0 ? (value, .count) : nil
        }
        return nil
    }

    private static func convert(_ value: Double, _ unitText: String) -> (Double, PantryUnit)? {
        guard value > 0, value.isFinite else { return nil }
        switch unitText.lowercased() {
        case "cl": return (value * 10, .ml)
        case "dl": return (value * 100, .ml)
        case "mg": return nil
        default:
            guard let unit = PantryUnit(loose: unitText), unit != .count else { return nil }
            return (value, unit)
        }
    }
}

extension OpenFoodFacts {
    /// Maps a product's nutriments to something to log. Pure, so it's tested.
    /// Uses the label's serving when there is one (logged in portions), else per 100 g (logged in grams).
    static func candidate(from data: Data) throws(LookupError) -> FoodCandidate {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw .badResponse }
        guard (object["status"] as? NSNumber)?.intValue == 1, let product = object["product"] as? [String: Any] else {
            throw .notFound
        }
        return try candidate(product: product, source: .barcode)
    }

    static func candidate(product: [String: Any], source: FoodCandidate.Source) throws(LookupError) -> FoodCandidate {
        let nutriments = product["nutriments"] as? [String: Any] ?? [:]
        func value(_ key: String) -> Double? {
            if let number = nutriments[key] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { return number.doubleValue }
            if let text = nutriments[key] as? String { return Double(text.replacingOccurrences(of: ",", with: ".")) }
            return nil
        }
        // kcal, or kJ / 4.184 when only kJ is on the label.
        func energy(_ suffix: String) -> Double? {
            value("energy-kcal_\(suffix)") ?? value("energy-kj_\(suffix)").map { $0 / 4.184 }
        }
        func nutrition(_ suffix: String) -> Nutrition? {
            guard let kcal = energy(suffix) else { return nil }
            return FoodLimits.clean(Nutrition(kcal: kcal, protein: value("proteins_\(suffix)") ?? 0,
                                              carbs: value("carbohydrates_\(suffix)") ?? 0, fat: value("fat_\(suffix)") ?? 0))
        }

        let name = Self.name(from: product)
        let brand = brand(from: product)
        let displayName = name.isEmpty ? (source == .barcode ? "Scanned item" : "Food") : name

        if let perServing = nutrition("serving"), perServing.kcal > 0 {
            let size = (product["serving_size"] as? String)?.trimmingCharacters(in: .whitespaces)
            let detail = [brand, size.map { "per serving (\($0))" } ?? "per serving"].compactMap(\.self).joined(separator: " · ")
            return FoodCandidate(name: displayName, nutrition: perServing, source: source, amount: .portion, detail: detail)
        }
        guard let per100 = nutrition("100g") else { throw .noNutrition }
        // A drink's label is per 100 ml (Tommy, 14/12): Open Food Facts keeps it under "100g" anyway.
        let quantity = product["quantity"] as? String
        let perML = (product["nutrition_data_per"] as? String) == "100ml" || UsualGroup.isLiquidAmount(quantity)
            || FoodLookupParser.isDrink(name: displayName, portion: nil)
        let unit = perML ? "ml" : "g"
        let detail = [brand, "per 100 \(unit)"].compactMap(\.self).joined(separator: " · ")
        return FoodCandidate(name: displayName, nutrition: per100, source: source, amount: .per100(unit: unit), detail: detail)
    }
}
