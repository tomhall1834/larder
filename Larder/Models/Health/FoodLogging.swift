import Foundation

/// Energy and macros for an amount of food.
struct Nutrition: Equatable, Sendable {
    var kcal: Double
    var protein: Double = 0
    var carbs: Double = 0
    var fat: Double = 0

    static let zero = Nutrition(kcal: 0)

    static func * (lhs: Nutrition, factor: Double) -> Nutrition {
        Nutrition(kcal: lhs.kcal * factor, protein: lhs.protein * factor,
                  carbs: lhs.carbs * factor, fat: lhs.fat * factor)
    }

    var roundedKcal: Int { Int(kcal.rounded()) }
}

enum Meal: String, CaseIterable, Identifiable, Sendable {
    case breakfast, lunch, dinner, snack

    var id: Self { self }
    var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    /// What someone is most likely logging at this time of day.
    static func likely(at date: Date = .now, calendar: Calendar = .current) -> Meal {
        let minutes = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
        switch minutes {
        case 300..<660: return .breakfast   // 05:00–10:59
        case 660..<900: return .lunch       // 11:00–14:59
        case 1_020..<1_320: return .dinner  // 17:00–21:59
        default: return .snack
        }
    }
}

/// How sure an estimate is. Photo estimates always show this (guardrails, rule 5).
enum EstimateConfidence: String, CaseIterable, Sendable {
    case low, medium, high

    var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
}

/// Something about to be logged, from any source, before the portion is chosen.
struct FoodCandidate: Equatable, Sendable {
    enum Source: Equatable, Sendable {
        case photo(EstimateConfidence)
        /// Asked Claude by name (search found nothing).
        case claude(EstimateConfidence)
        case barcode
        case plan
        case search

        var logText: String {
            switch self {
            case .photo: "Photo estimate"
            case .claude: "Claude estimate"
            case .barcode: "Barcode"
            case .plan: "From the plan"
            case .search: "Search"
            }
        }
    }

    enum Amount: Equatable, Sendable {
        /// `nutrition` is one portion; the person picks ½, 1 or 1½.
        case portion
        /// `nutrition` is per 100 g (or 100 ml); the person types grams.
        case per100(unit: String)
    }

    var name: String
    var nutrition: Nutrition
    var source: Source
    var amount: Amount = .portion
    /// e.g. "tortilla, chicken, spinach" for photos, or the brand for barcodes.
    var detail: String?
    /// Where the amount starts, e.g. 50 g for a slice of bread. Nil: one portion, or 100 g.
    var startQuantity: Double? = nil
    /// Set for scanned food, so logging it can find the same thing in the larder.
    var barcode: String? = nil

    /// Default amount: one portion, or 100 g.
    var defaultQuantity: Double {
        if let startQuantity, startQuantity > 0 { return startQuantity }
        if case .per100 = amount { return 100 }
        return 1
    }

    func with(barcode: String) -> FoodCandidate {
        var copy = self
        copy.barcode = barcode
        return copy
    }

    func nutrition(quantity: Double) -> Nutrition {
        switch amount {
        case .portion: nutrition * quantity
        case .per100: nutrition * (quantity / 100)
        }
    }
}

/// The portion choices for photo and plan estimates.
enum PortionChoice {
    static let multipliers: [Double] = [0.5, 1, 1.5]

    static func label(_ multiplier: Double) -> String {
        switch multiplier {
        case 0.5: "½"
        case 1: "1 portion"
        case 1.5: "1½"
        default: "\(multiplier.formatted()) portions"
        }
    }
}

/// Sanity limits on anything logged, whatever the source.
enum FoodLimits {
    static let maxKcal = 5_000.0
    static let maxGrams = 2_000.0

    /// Clamps nonsense to something loggable; negative or non-finite values become 0.
    static func clean(_ nutrition: Nutrition) -> Nutrition {
        func tidy(_ value: Double, max: Double) -> Double {
            guard value.isFinite, value > 0 else { return 0 }
            return min(value, max)
        }
        return Nutrition(kcal: tidy(nutrition.kcal, max: maxKcal), protein: tidy(nutrition.protein, max: 500),
                         carbs: tidy(nutrition.carbs, max: 1_000), fat: tidy(nutrition.fat, max: 500))
    }
}
