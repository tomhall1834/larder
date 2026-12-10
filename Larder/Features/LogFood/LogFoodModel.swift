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
        if case .claude(let confidence) = candidate.source { return confidence }
        return nil
    }

    /// 0 kcal is fine: black coffee, tea, water, a diet drink (Tommy, 09/12).
    var isLoggable: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && nutrition.kcal >= 0 && quantity > 0
    }

    mutating func setQuantity(_ value: Double) {
        let limit = candidate.amount == .portion ? 10 : FoodLimits.maxGrams
        quantity = min(max(value, 0), limit)
        kcalOverride = nil
    }

    /// `photo` is kept only for photo estimates.
    func entry(meal: Meal, at date: Date = .now, photo: Data? = nil) -> FoodLogEntry {
        let values = nutrition
        let entry = FoodLogEntry(name: String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80)),
                                 kcal: values.roundedKcal,
                                 proteinG: (values.protein * 10).rounded() / 10,
                                 carbsG: (values.carbs * 10).rounded() / 10,
                                 fatG: (values.fat * 10).rounded() / 10,
                                 meal: meal.rawValue, source: candidate.source.logText, loggedAt: date)
        entry.confidence = confidence?.rawValue
        entry.amount = amountText
        if confidence != nil { entry.photoJPEG = photo }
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
    /// Things added so far, logged together with the draft (LARD-104): Weetabix, milk and sugar.
    var basket: [LogDraft] = []
    /// Branded foods from Open Food Facts for the query, once asked for.
    private(set) var brands: [FoodCandidate] = []
    private(set) var isSearchingBrands = false
    /// The query the brand results answer.
    private(set) var brandsQuery: String?
    var message: String?
    private(set) var isWorking = false
    var query = ""
    private(set) var results: [CoFIDFood] = []
    var barcode = ""
    /// The meal photo behind the current estimate, small enough to keep (see `FoodPhoto`).
    private(set) var photo: Data?
    /// The same photo, decoded once for the result card.
    private(set) var photoImage: UIImage?

    /// Claude's answers for the query, once asked (when search finds nothing useful).
    private(set) var aiFoods: [FoodCandidate] = []
    private(set) var isAsking = false
    private(set) var aiQuery: String?

    @ObservationIgnored private let photos: any FoodPhotoService
    @ObservationIgnored private let lookups: any FoodLookupService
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
        lookups = ClaudeFixtures.enabled("-LarderPhotoFixture") ? FixtureFoodLookupService() : ClaudeFoodLookupService()
    }

    /// Asks Claude what the typed food is likely to be, with typical values (Tommy, 07/12).
    func askClaude() {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 2, !isAsking else { return }
        Task {
            isAsking = true
            defer { isAsking = false }
            message = nil
            do throws(PhotoEstimateError) {
                let found = try await lookups.lookUp(text)
                guard query.trimmingCharacters(in: .whitespacesAndNewlines) == text else { return }
                aiFoods = found
                aiQuery = text
                if found.isEmpty { message = "Claude didn't recognise “\(text)” as a food or drink." }
            } catch {
                message = error.message
            }
        }
    }

    /// Everything that will be logged: the basket, then the draft if it's ready.
    var items: [LogDraft] { basket + (draft.map { $0.isLoggable ? [$0] : [] } ?? []) }
    var totalKcal: Int { items.reduce(0) { $0 + $1.nutrition.roundedKcal } }

    /// "Add another": the draft goes in the basket and the search starts again.
    func addAnother() {
        guard let draft, draft.isLoggable else { return }
        basket.append(draft)
        self.draft = nil
        message = nil
        query = ""
        results = []
        brands = []
        brandsQuery = nil
        aiFoods = []
        aiQuery = nil
        setPhoto(nil)
    }

    func remove(at index: Int) {
        guard basket.indices.contains(index) else { return }
        basket.remove(at: index)
    }

    /// Branded foods by name on Open Food Facts, when the bundled list hasn't got it.
    func searchBrands() {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 2, !isSearchingBrands else { return }
        Task {
            isSearchingBrands = true
            defer { isSearchingBrands = false }
            message = nil
            do throws(OpenFoodFacts.LookupError) {
                let found = try await barcodes.search(text)
                guard query.trimmingCharacters(in: .whitespacesAndNewlines) == text else { return }
                brands = found
                brandsQuery = text
                if found.isEmpty { message = "Nothing with calories on Open Food Facts for “\(text)”. Try asking Claude." }
            } catch {
                message = error.message
            }
        }
    }

    func choose(_ candidate: FoodCandidate) {
        draft = LogDraft(candidate)
        message = nil
        if case .photo = candidate.source {} else { setPhoto(nil) }
    }

    func estimate(_ image: UIImage) {
        guard let jpeg = ScanImage.jpeg(from: image) else {
            message = "Couldn't read that photo. Try another one."
            return
        }
        let kept = FoodPhoto.jpeg(from: image)
        Task {
            isWorking = true
            defer { isWorking = false }
            message = nil
            do throws(PhotoEstimateError) {
                let estimate = try await photos.estimate(jpeg: jpeg)
                choose(estimate.candidate)
                setPhoto(kept)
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
                choose(try await barcodes.lookUpNutrition(value).with(barcode: value))
            } catch {
                message = error.message
            }
        }
    }

    func search() {
        searchTask?.cancel()
        let text = query
        if brandsQuery != text.trimmingCharacters(in: .whitespacesAndNewlines) { brands = []; brandsQuery = nil }
        if aiQuery != text.trimmingCharacters(in: .whitespacesAndNewlines) { aiFoods = []; aiQuery = nil }
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            let found = await CoFIDDatabase.shared.search(text)
            guard !Task.isCancelled else { return }
            results = found
        }
    }

    /// The keyboard's Search key (Tommy, 09/12): search the food list now, not after the pause,
    /// and if it has nothing, go on to brands. `hasOwnMatches` is the person's usuals matching.
    func searchNow(hasOwnMatches: Bool) {
        searchTask?.cancel()
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 2 else { return }
        searchTask = Task {
            let found = await CoFIDDatabase.shared.search(query)
            guard !Task.isCancelled else { return }
            results = found
            if found.isEmpty, !hasOwnMatches, brands.isEmpty { searchBrands() }
        }
    }

    /// Tonight's plan and anything else planned today, one serving each.
    nonisolated static func planCandidates(_ plan: [PlanEntry], on day: Date = .now, calendar: Calendar = .current) -> [FoodCandidate] {
        plan.filter { calendar.isDate($0.day, inSameDayAs: day) }
            .compactMap { entry -> FoodCandidate? in
                guard let recipe = entry.recipe, let nutrition = recipe.nutritionPerServing else { return nil }
                return FoodCandidate(name: recipe.title, nutrition: nutrition, source: .plan,
                                     detail: "Planned \(entry.slot.singular) · 1 of \(recipe.servings) servings")
            }
    }

    /// After logging, ready for the next thing; the sheet stays open until Done (Tommy, 10/12).
    func clearAfterLogging() {
        searchTask?.cancel()
        draft = nil
        basket = []
        query = ""
        results = []
        brands = []
        brandsQuery = nil
        aiFoods = []
        aiQuery = nil
        barcode = ""
        message = nil
        setPhoto(nil)
    }

    private func setPhoto(_ data: Data?) {
        photo = data
        photoImage = data.flatMap(UIImage.init(data:))
    }

    static func preview(with candidate: FoodCandidate? = nil, photo: UIImage? = nil) -> LogFoodModel {
        let model = LogFoodModel(photos: FixtureFoodPhotoService(delay: .zero))
        if let candidate { model.choose(candidate) }
        if let photo { model.setPhoto(FoodPhoto.jpeg(from: photo)) }
        return model
    }

    /// A plain plate shape for previews, drawn rather than bundled.
    static func samplePhoto() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 800, height: 600)).image { context in
            UIColor(red: 0.42, green: 0.36, blue: 0.30, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 800, height: 600))
            UIColor(white: 0.95, alpha: 1).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 180, y: 80, width: 440, height: 440))
            UIColor(red: 0.85, green: 0.62, blue: 0.35, alpha: 1).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 280, y: 180, width: 240, height: 200))
        }
    }
}

extension LogFoodModel {
    /// "High confidence", shown on each of Claude's answers.
    func aiConfidence(_ food: FoodCandidate) -> String {
        if case .claude(let confidence) = food.source { return "\(confidence.title) confidence" }
        return ""
    }
}
