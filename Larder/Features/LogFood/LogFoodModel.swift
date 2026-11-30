import Foundation
import Observation
import UIKit

/// What will be logged once a candidate and amount are chosen, including any edits.
/// Pure, so it's tested.
struct LogDraft: Equatable {
    var candidate: FoodCandidate
    var name: String
    var quantity: Double
    /// Set when the person types their own kcal; cleared when the amount changes.
    var kcalOverride: Int?

    init(_ candidate: FoodCandidate) {
        self.candidate = candidate
        name = candidate.name
        quantity = candidate.defaultQuantity
    }

    var computed: Nutrition { FoodLimits.clean(candidate.nutrition(quantity: quantity)) }

    /// The macros scale with an edited kcal, so they stay in proportion.
    var nutrition: Nutrition {
        let base = computed
        guard let kcalOverride else { return base }
        let kcal = min(Double(max(kcalOverride, 0)), FoodLimits.maxKcal)
        guard base.kcal > 0 else { return Nutrition(kcal: kcal) }
        return base * (kcal / base.kcal)
    }

    var amountText: String {
        switch candidate.amount {
        case .portion:
            quantity == 1 ? "1 portion" : "\(PortionChoice.label(quantity).replacingOccurrences(of: " portion", with: "")) portions"
        case .per100(let unit):
            "\(Int(quantity.rounded())) \(unit)"
        }
    }

    var confidence: EstimateConfidence? {
        if case .photo(let confidence) = candidate.source { return confidence }
        return nil
    }

    var isLoggable: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && nutrition.roundedKcal > 0 && quantity > 0
    }

    mutating func setQuantity(_ value: Double) {
        let limit = candidate.amount == .portion ? 10 : FoodLimits.maxGrams
        quantity = min(max(value, 0), limit)
        kcalOverride = nil
    }

    func entry(meal: Meal, at date: Date = .now) -> FoodLogEntry {
        let values = nutrition
        let entry = FoodLogEntry(name: String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80)),
                                 kcal: values.roundedKcal,
                                 proteinG: (values.protein * 10).rounded() / 10,
                                 carbsG: (values.carbs * 10).rounded() / 10,
                                 fatG: (values.fat * 10).rounded() / 10,
                                 meal: meal.rawValue, source: candidate.source.logText, loggedAt: date)
        entry.confidence = confidence?.rawValue
        entry.amount = amountText
        return entry
    }
}

enum LogMethod: String, CaseIterable, Identifiable {
    case photo, barcode, plan, search

    var id: Self { self }
    var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    var symbol: String {
        switch self {
        case .photo: "camera"
        case .barcode: "barcode.viewfinder"
        case .plan: "calendar"
        case .search: "magnifyingglass"
        }
    }
}

/// State for Log food: the chosen method, the work in flight, and the draft.
@MainActor
@Observable
final class LogFoodModel {
    var draft: LogDraft?
    var message: String?
    private(set) var isWorking = false
    var query = ""
    private(set) var results: [CoFIDFood] = []
    var barcode = ""

    @ObservationIgnored private let photos: any FoodPhotoService
    @ObservationIgnored private let barcodes: OpenFoodFacts
    @ObservationIgnored private var searchTask: Task<Void, Never>?

    init(photos: (any FoodPhotoService)? = nil, barcodes: OpenFoodFacts = OpenFoodFacts()) {
        if let photos {
            self.photos = photos
        } else if ClaudeFixtures.enabled("-LarderPhotoFixture") {
            self.photos = FixtureFoodPhotoService()
        } else {
            self.photos = ClaudeFoodPhotoService()
        }
        self.barcodes = barcodes
    }

    func choose(_ candidate: FoodCandidate) {
        draft = LogDraft(candidate)
        message = nil
    }

    func estimate(_ image: UIImage) {
        guard let jpeg = ScanImage.jpeg(from: image) else {
            message = "Couldn't read that photo. Try another one."
            return
        }
        Task {
            isWorking = true
            defer { isWorking = false }
            message = nil
            do throws(PhotoEstimateError) {
                let estimate = try await photos.estimate(jpeg: jpeg)
                choose(estimate.candidate)
                message = estimate.note
            } catch {
                message = error.message
            }
        }
    }

    func lookUpBarcode(_ code: String? = nil) {
        let value = code ?? barcode
        guard !isWorking else { return }
        Task {
            isWorking = true
            defer { isWorking = false }
            message = nil
            do throws(OpenFoodFacts.LookupError) {
                choose(try await barcodes.lookUpNutrition(value))
            } catch {
                message = error.message
            }
        }
    }

    func search() {
        searchTask?.cancel()
        let text = query
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            let found = await CoFIDDatabase.shared.search(text)
            guard !Task.isCancelled else { return }
            results = found
        }
    }

    /// Tonight's plan and anything else planned today, one serving each.
    nonisolated static func planCandidates(_ plan: [PlanEntry], on day: Date = .now, calendar: Calendar = .current) -> [FoodCandidate] {
        plan.filter { calendar.isDate($0.day, inSameDayAs: day) }
            .compactMap { entry -> FoodCandidate? in
                guard let recipe = entry.recipe, let kcal = recipe.kcalPerServing, kcal > 0 else { return nil }
                return FoodCandidate(name: recipe.title, nutrition: Nutrition(kcal: Double(kcal)), source: .plan,
                                     detail: "Planned \(entry.slot.singular) · 1 of \(recipe.servings) servings")
            }
    }

    static func preview(with candidate: FoodCandidate? = nil) -> LogFoodModel {
        let model = LogFoodModel(photos: FixtureFoodPhotoService(delay: .zero))
        if let candidate { model.choose(candidate) }
        return model
    }
}
