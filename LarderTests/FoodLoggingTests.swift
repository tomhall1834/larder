import Foundation
import Testing
@testable import Larder

struct CoFIDTests {
    let foods = [
        CoFIDFood(code: "1", name: "Bread, banana", kcal: 300),
        CoFIDFood(code: "2", name: "Bananas, flesh only", kcal: 95),
        CoFIDFood(code: "3", name: "Chicken, breast, grilled without skin, meat only", kcal: 148),
        CoFIDFood(code: "4", name: "Chicken, average, roasted", kcal: 177),
        CoFIDFood(code: "5", name: "Apples, eating, raw", kcal: 51),
        CoFIDFood(code: "6", name: "Crème fraîche", kcal: 378),
    ]

    @Test func wordsMustAllMatchTheStartOfAWord() {
        #expect(CoFIDSearch.search("chick bre", in: foods).map(\.code) == ["3"])
        #expect(CoFIDSearch.search("icken", in: foods).isEmpty)
    }

    @Test func namesStartingWithTheWordComeFirst() {
        #expect(CoFIDSearch.search("banana", in: foods).map(\.code) == ["2", "1"])
    }

    @Test func averageEntriesRankHigher() {
        #expect(CoFIDSearch.search("chicken", in: foods).first?.code == "4")
    }

    @Test func pluralsAndAccentsMatch() {
        #expect(CoFIDSearch.search("apples", in: foods).map(\.code) == ["5"])
        #expect(CoFIDSearch.search("creme fraiche", in: foods).map(\.code) == ["6"])
    }

    @Test func emptyQueryFindsNothing() {
        #expect(CoFIDSearch.search("  ,", in: foods).isEmpty)
    }

    @Test func bundledTableLoadsAndSearches() {
        let all = CoFIDDatabase.load()
        #expect(all.count > 2_500)
        let porridge = CoFIDSearch.search("porridge oats", in: all)
        #expect(porridge.contains { $0.name == "Porridge oats, unfortified" && $0.kcal == 381 })
    }

    @Test func searchCandidateIsPer100g() {
        let candidate = CoFIDFood(code: "x", name: "Oats", kcal: 381, protein: 10.9, fat: 8.1, carbs: 70.7).candidate
        #expect(candidate.amount == .per100(unit: "g"))
        #expect(candidate.nutrition(quantity: 40).roundedKcal == 152)
    }
}

struct PhotoEstimateParserTests {
    @Test func parsesAGoodReply() throws {
        let estimate = try PhotoEstimateParser.parse(FixtureFoodPhotoService.reply)
        #expect(estimate.name == "Chicken & spinach wrap")
        #expect(estimate.nutrition.kcal == 540)
        #expect(estimate.confidence == .medium)
        #expect(estimate.candidate.source == .photo(.medium))
        #expect(estimate.candidate.detail == "tortilla, chicken, spinach, cheese, mayo")
    }

    @Test func unknownConfidenceCountsAsLow() throws {
        let reply = #"{"name":"Toast","components":[],"kcal":180,"protein_g":5,"carbs_g":30,"fat_g":4,"confidence":"certain","note":null}"#
        #expect(try PhotoEstimateParser.parse(reply).confidence == .low)
    }

    @Test func clampsNonsenseValues() throws {
        let reply = #"{"name":"Feast","components":[],"kcal":90000,"protein_g":-5,"carbs_g":30,"fat_g":4,"confidence":"low","note":""}"#
        let estimate = try PhotoEstimateParser.parse(reply)
        #expect(estimate.nutrition.kcal == FoodLimits.maxKcal)
        #expect(estimate.nutrition.protein == 0)
        #expect(estimate.note == nil)
    }

    @Test func notFoodAndGarbageAreErrors() {
        #expect(throws: PhotoEstimateError.notFood) {
            try PhotoEstimateParser.parse(#"{"name":"Not food","components":[],"kcal":0,"protein_g":0,"carbs_g":0,"fat_g":0,"confidence":"low","note":null}"#)
        }
        #expect(throws: PhotoEstimateError.unreadable) { try PhotoEstimateParser.parse("I think it's a sandwich") }
        #expect(throws: PhotoEstimateError.unreadable) { try PhotoEstimateParser.parse(#"{"name":"Toast"}"#) }
    }

    @Test func schemaFileIsValidJSON() throws {
        let data = try #require(Prompts.data("food-photo.schema", ext: "json"))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["additionalProperties"] as? Bool == false)
        #expect(Prompts.text("food-photo")?.contains("confidence") == true)
    }
}

struct BarcodeNutritionTests {
    private func data(_ json: String) -> Data { Data(json.utf8) }

    @Test func usesTheServingWhenThereIsOne() throws {
        let candidate = try OpenFoodFacts.candidate(from: data("""
        {"status":1,"product":{"product_name":"Protein bar","brands":"Grenade, Other","serving_size":"60 g",
         "nutriments":{"energy-kcal_serving":214,"proteins_serving":20,"carbohydrates_serving":16,"fat_serving":8,
                       "energy-kcal_100g":357}}}
        """))
        #expect(candidate.name == "Protein bar")
        #expect(candidate.amount == .portion)
        #expect(candidate.nutrition.kcal == 214)
        #expect(candidate.detail == "Grenade · per serving (60 g)")
    }

    @Test func fallsBackToPer100gAndKilojoules() throws {
        let candidate = try OpenFoodFacts.candidate(from: data("""
        {"status":1,"product":{"product_name":"Oat milk","nutriments":{"energy-kj_100g":"184","proteins_100g":"1,0"}}}
        """))
        // A drink, so per 100 ml (Tommy, 14/12).
        #expect(candidate.amount == .per100(unit: "ml"))
        #expect(candidate.nutrition.roundedKcal == 44)
        #expect(candidate.nutrition.protein == 1)
    }

    @Test func missingCaloriesAndUnknownProducts() {
        #expect(throws: OpenFoodFacts.LookupError.noNutrition) {
            try OpenFoodFacts.candidate(from: data(#"{"status":1,"product":{"product_name":"Mystery","nutriments":{}}}"#))
        }
        #expect(throws: OpenFoodFacts.LookupError.notFound) {
            try OpenFoodFacts.candidate(from: data(#"{"status":0}"#))
        }
    }
}

struct LogDraftTests {
    let wrap = FoodCandidate(name: "Wrap", nutrition: Nutrition(kcal: 540, protein: 38, carbs: 48, fat: 20),
                             source: .photo(.medium))

    @Test func portionsScaleEverything() {
        var draft = LogDraft(wrap)
        draft.setQuantity(1.5)
        #expect(draft.nutrition.roundedKcal == 810)
        #expect(draft.nutrition.protein == 57)
        #expect(draft.amountText == "1½ portions")
    }

    @Test func editedKcalKeepsMacrosInProportionAndResetsOnPortionChange() {
        var draft = LogDraft(wrap)
        draft.kcalOverride = 270
        #expect(draft.nutrition.roundedKcal == 270)
        #expect(draft.nutrition.protein == 19)
        draft.setQuantity(0.5)
        #expect(draft.kcalOverride == nil)
        #expect(draft.nutrition.roundedKcal == 270)
    }

    @Test func entryKeepsSourceConfidenceAndAmount() {
        var draft = LogDraft(wrap)
        draft.name = "  Chicken wrap "
        let entry = draft.entry(meal: .lunch)
        #expect(entry.name == "Chicken wrap")
        #expect(entry.kcal == 540)
        #expect(entry.meal == "lunch")
        #expect(entry.source == "Photo estimate")
        #expect(entry.confidence == "medium")
        #expect(entry.amount == "1 portion")
        #expect(entry.detail == "Lunch · Photo estimate · medium confidence")
    }

    @Test func gramsForSearchedFood() {
        var draft = LogDraft(CoFIDFood(code: "x", name: "Oats", kcal: 381).candidate)
        #expect(draft.quantity == 100)
        draft.setQuantity(5_000)
        #expect(draft.quantity == FoodLimits.maxGrams)
        draft.setQuantity(40)
        #expect(draft.amountText == "40 g")
        #expect(draft.entry(meal: .breakfast).confidence == nil)
    }

    @Test func nothingToLogWithoutAName() {
        var draft = LogDraft(wrap)
        draft.name = " "
        #expect(!draft.isLoggable)
        draft.name = "Wrap"
        draft.setQuantity(0)
        #expect(!draft.isLoggable)
    }

    /// Black coffee and water are 0 kcal and still loggable (Tommy, 09/12).
    @Test func zeroCaloriesCanBeLogged() {
        let coffee = CoFIDFood(code: "17-159", name: "Coffee, instant, made up with water", kcal: 0).candidate
        #expect(LogDraft(coffee).isLoggable)
        var draft = LogDraft(wrap)
        draft.kcalOverride = 0
        #expect(draft.isLoggable)
    }

    @Test func likelyMealByTimeOfDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        func at(_ hour: Int, _ minute: Int = 0) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: hour, minute: minute))!
        }
        #expect(Meal.likely(at: at(7), calendar: calendar) == .breakfast)
        #expect(Meal.likely(at: at(12, 30), calendar: calendar) == .lunch)
        #expect(Meal.likely(at: at(16), calendar: calendar) == .snack)
        #expect(Meal.likely(at: at(19), calendar: calendar) == .dinner)
        #expect(Meal.likely(at: at(23), calendar: calendar) == .snack)
    }

    @Test func planGivesOneServingOfTodaysRecipes() {
        let today = Calendar.current.startOfDay(for: .now)
        var recipe = Recipe.samples[0]
        recipe.kcalPerServing = 620
        let plan = [PlanEntry(day: today, recipe: recipe),
                    PlanEntry(day: today.addingTimeInterval(86_400), recipe: recipe),
                    PlanEntry(day: today, slot: .lunch, recipe: nil)]
        let candidates = LogFoodModel.planCandidates(plan)
        #expect(candidates.count == 1)
        #expect(candidates.first?.nutrition.kcal == 620)
        #expect(candidates.first?.source == .plan)
    }
}

/// Logging leaves Log food open and empty, ready for the next thing (Tommy, 10/12).
@MainActor
struct LogFoodStaysOpenTests {
    @Test func clearAfterLoggingEmptiesTheDraftAndBasket() {
        let model = LogFoodModel(photos: FixtureFoodPhotoService(delay: .zero))
        let toast = FoodCandidate(name: "Toast", nutrition: Nutrition(kcal: 180, protein: 6, carbs: 30, fat: 3),
                                  source: .search)
        model.choose(toast)
        model.addAnother()
        model.choose(toast)
        model.query = "toa"
        #expect(model.items.count == 2)
        model.clearAfterLogging()
        #expect(model.items.isEmpty)
        #expect(model.draft == nil)
        #expect(model.query.isEmpty)
    }
}
