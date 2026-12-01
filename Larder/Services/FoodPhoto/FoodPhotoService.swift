import Foundation

/// A photo estimate, validated. Always shown with its confidence and always editable.
struct PhotoEstimate: Equatable, Sendable {
    var name: String
    var components: [String]
    var nutrition: Nutrition
    var confidence: EstimateConfidence
    var note: String?

    var candidate: FoodCandidate {
        FoodCandidate(name: name, nutrition: nutrition, source: .photo(confidence),
                      detail: components.isEmpty ? nil : components.joined(separator: ", "))
    }
}

enum PhotoEstimateError: Error, Equatable {
    case claude(ClaudeError)
    case unreadable
    case notFood

    var message: String {
        switch self {
        case .claude(.refused): "Claude couldn't help with this photo. Try another one, or search instead."
        case .claude(let error): error.message
        case .unreadable: ClaudeError.unreadableReply.message
        case .notFood: "That doesn't look like food or drink. Try another photo, or search instead."
        }
    }
}

/// Validates Claude's photo reply. Pure, so it's tested.
enum PhotoEstimateParser {
    static func parse(_ text: String) throws(PhotoEstimateError) -> PhotoEstimate {
        guard let data = JSONText.stripCodeFence(text).data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let rawName = object["name"] as? String,
              let kcal = number(object["kcal"])
        else { throw .unreadable }

        let name = String(rawName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        guard !name.isEmpty else { throw .unreadable }
        if name.lowercased() == "not food" || kcal <= 0 { throw .notFood }

        let nutrition = FoodLimits.clean(Nutrition(kcal: kcal,
                                                   protein: number(object["protein_g"]) ?? 0,
                                                   carbs: number(object["carbs_g"]) ?? 0,
                                                   fat: number(object["fat_g"]) ?? 0))
        let components = ((object["components"] as? [Any]) ?? [])
            .compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .prefix(8)
            .map { String($0.prefix(40)) }
        // Anything unexpected counts as low: never claim more certainty than we were given.
        let confidence = (object["confidence"] as? String).flatMap(EstimateConfidence.init(rawValue:)) ?? .low
        let note = (object["note"] as? String).map { String($0.prefix(160)) }.flatMap { $0.isEmpty ? nil : $0 }
        return PhotoEstimate(name: name, components: Array(components), nutrition: nutrition,
                             confidence: confidence, note: note)
    }

    private static func number(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number.doubleValue.isFinite ? number.doubleValue : nil
    }
}

protocol FoodPhotoService: Sendable {
    func estimate(jpeg: Data) async throws(PhotoEstimateError) -> PhotoEstimate
}

/// Claude vision with the prompt and schema in Services/Prompts.
struct ClaudeFoodPhotoService: FoodPhotoService {
    var client = ClaudeClient()

    func estimate(jpeg: Data) async throws(PhotoEstimateError) -> PhotoEstimate {
        guard let prompt = Prompts.text("food-photo"), let schema = Prompts.data("food-photo.schema", ext: "json") else {
            throw .claude(.badResponse)
        }
        let reply: String
        do {
            reply = try await client.jsonReply(.foodPhoto, system: prompt, imageJPEG: jpeg,
                                               text: "Estimate this portion.", schemaJSON: schema)
        } catch {
            throw .claude(error)
        }
        return try PhotoEstimateParser.parse(reply)
    }
}

/// Canned reply for previews and the simulator (`-LarderPhotoFixture`, or `-LarderFixtures`).
struct FixtureFoodPhotoService: FoodPhotoService {
    static let reply = """
    {"name":"Chicken & spinach wrap","components":["tortilla","chicken","spinach","cheese","mayo"],
     "kcal":540,"protein_g":38,"carbs_g":48,"fat_g":20,"confidence":"medium",
     "note":"The amount of mayo is hard to see."}
    """
    var delay: Duration = .seconds(1)

    func estimate(jpeg: Data) async throws(PhotoEstimateError) -> PhotoEstimate {
        try? await Task.sleep(for: delay)
        return try PhotoEstimateParser.parse(Self.reply)
    }
}
