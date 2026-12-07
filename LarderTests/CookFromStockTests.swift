import Foundation
import Testing
import UIKit
@testable import Larder

/// LARD-95: cook from what's in, counting amounts. LARD-96: several photos in one scan.
@MainActor
@Suite struct CookFromStockTests {
    private let calendar = Calendar(identifier: .gregorian)
    private let now = Date(timeIntervalSinceReferenceDate: 818_000_000)
    private var week: [Date] { WeekPlan.days(from: now, calendar: calendar) }

    private func recipe(_ title: String, _ ingredients: [Ingredient]) -> Recipe {
        Recipe(title: title, minutes: 30, kcalPerServing: 500, servings: 2, ingredients: ingredients, method: ["Cook it."],
               mealTypes: [.dinner])
    }

    private var eggs: PantryItem { PantryItem(name: "Eggs", location: .fridge, quantity: 6) }
    private var chicken: PantryItem { PantryItem(name: "Chicken thighs", location: .fridge, quantity: 4,
                                                 useBy: calendar.date(byAdding: .day, value: 1, to: now)) }
    private var rice: PantryItem { PantryItem(name: "Rice", location: .cupboard, quantity: 500, unit: .g) }
    private var onions: PantryItem { PantryItem(name: "Onions", location: .cupboard, quantity: 2) }

    private var omelette: Recipe { recipe("Omelette", [Ingredient(name: "Eggs", quantity: 6, unit: "count"),
                                                        Ingredient(name: "Cheddar", quantity: 50, unit: "g")]) }
    private var frittata: Recipe { recipe("Frittata", [Ingredient(name: "Eggs", quantity: 4, unit: "count"),
                                                        Ingredient(name: "Onion", quantity: 1, unit: "count")]) }
    private var curry: Recipe { recipe("Chicken curry", [Ingredient(name: "Chicken thighs", quantity: 4, unit: "count"),
                                                          Ingredient(name: "Rice", quantity: 250, unit: "g"),
                                                          Ingredient(name: "Onion", quantity: 1, unit: "count"),
                                                          Ingredient(name: "Salt", isStaple: true)]) }
    private var friedRice: Recipe { recipe("Egg fried rice", [Ingredient(name: "Eggs", quantity: 3, unit: "count"),
                                                              Ingredient(name: "Rice", quantity: 250, unit: "g"),
                                                              Ingredient(name: "Onion", quantity: 1, unit: "count"),
                                                              Ingredient(name: "Peas", quantity: 100, unit: "g")]) }
    private var bigShop: Recipe { recipe("Lasagne", [Ingredient(name: "Onion", quantity: 1, unit: "count"),
                                                      Ingredient(name: "Mince", quantity: 500, unit: "g"),
                                                      Ingredient(name: "Lasagne sheets", quantity: 1, unit: "pack"),
                                                      Ingredient(name: "Passata", quantity: 500, unit: "g"),
                                                      Ingredient(name: "Mozzarella", quantity: 1, unit: "pack")]) }

    // MARK: Amounts

    @Test func amountsAreCountedSoTheSameEggsArentUsedTwice() {
        let pantry = [eggs]
        #expect(StockPlanner.cover(omelette, servings: 2, ledger: pantry) == .init(have: ["eggs"], buy: ["cheddar"]))
        let after = StockPlanner.take(omelette, servings: 2, from: pantry)
        #expect(after.isEmpty)
        // Six eggs make one omelette, not an omelette and a frittata.
        #expect(StockPlanner.cover(frittata, servings: 2, ledger: after).have.isEmpty)
        // Not enough of something means buying more of it.
        #expect(StockPlanner.cover(frittata, servings: 4, ledger: pantry).buy.contains("eggs"))
        // What's left after part of it is used.
        let half = StockPlanner.take(frittata, servings: 2, from: [eggs, onions])
        #expect(half.first { $0.name == "Eggs" }?.quantity == 2)
        #expect(half.first { $0.name == "Onions" }?.quantity == 1)
    }

    @Test func onlyMealsFromWhatsInAndAFewThingsToBuy() {
        let pantry = [chicken, rice, onions, eggs]
        #expect(StockPlanner.suitable(curry, cover: StockPlanner.cover(curry, servings: 2, ledger: pantry)))
        // Lasagne uses one onion and needs four things: not "from what's in".
        let lasagne = StockPlanner.cover(bigShop, servings: 2, ledger: pantry)
        #expect(lasagne.buy.count == 4)
        #expect(!StockPlanner.suitable(bigShop, cover: lasagne))
        #expect(StockPlanner.enoughLeft(pantry))
        #expect(!StockPlanner.enoughLeft([eggs]))
    }

    @Test func theWeekStopsWhenTheFoodRunsOut() {
        let days = week.prefix(5).map { DraftDay(day: $0, slot: .dinner) }
        let candidates = [bigShop, omelette, frittata, curry, friedRice].map { (recipe: $0, reason: DraftReason.book) }
        let filled = StockPlanner.fill(days, candidates: candidates, pantry: [chicken, rice, onions, eggs], servings: 2,
                                       exclude: [], now: now, calendar: calendar)
        let titles = filled.compactMap { $0.recipe?.title }
        // Chicken goes off first, so the curry is first. What's left makes one more meal, then it runs out.
        #expect(titles.first == "Chicken curry")
        #expect(titles.count == 2)
        #expect(!titles.contains("Lasagne") && !titles.contains("Omelette"))
        let stock = StockPlanner.stock(for: filled, pantry: [chicken, rice, onions, eggs], servings: 2)
        #expect(stock[filled[0].id]?.buy == [])
        #expect(stock[filled[1].id].map { $0.buy.count <= StockPlanner.maxBuy && $0.uses.count >= 2 } == true)
    }

    @Test func planMyWeekFromWhatsInLeavesTheRestFree() async {
        let defaults = UserDefaults(suiteName: "CookFromStock-\(UUID().uuidString)")!
        let model = WeekDraftModel(service: OutlineIdeas(), defaults: defaults)
        model.options.fromStock = true
        model.options.skipped = []
        model.start(week: Array(week.prefix(3)), plan: [], pantry: [chicken, rice, onions], savedIdeas: [],
                    book: [curry, bigShop], now: now, calendar: calendar)
        for _ in 0..<400 where model.isDrafting { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(model.days.compactMap { $0.recipe?.title } == ["Chicken curry"])
        #expect(model.days.filter(\.removed).count == 2)
        #expect(model.mealCount == 1)
        #expect(model.message == "What's in covers 1 meal. 2 meals left free: tap Add back to plan one anyway.")
        #expect(WeekDraftOptions.load(defaults).fromStock)
    }

    /// LARD-103: from what's in, Claude plans from the latest larder first; the recipe book only
    /// fills what it leaves.
    @Test func whatsInAsksClaudeBeforeTheRecipeBook() async {
        let defaults = UserDefaults(suiteName: "CookFromStock-\(UUID().uuidString)")!
        let bake = recipe("Chicken tray bake", [Ingredient(name: "Chicken thighs", quantity: 4, unit: "count"),
                                                Ingredient(name: "Onion", quantity: 1, unit: "count")])
        let model = WeekDraftModel(service: FreshIdeas(ideas: [bake]), defaults: defaults)
        model.options.fromStock = true
        model.options.skipped = []
        model.start(week: Array(week.prefix(2)), plan: [], pantry: [chicken, rice, onions, eggs], savedIdeas: [],
                    book: [curry, friedRice], now: now, calendar: calendar)
        for _ in 0..<400 where model.isDrafting { try? await Task.sleep(for: .milliseconds(5)) }
        let titles = model.days.compactMap { $0.recipe?.title }
        #expect(titles.first == "Chicken tray bake")
        // The book fills the meal Claude didn't.
        #expect(titles.contains("Egg fried rice"))
        #expect(!titles.contains("Chicken curry"))
    }

    struct FreshIdeas: MealIdeasService {
        var ideas: [Recipe]
        func ideas(for request: IdeasRequest,
                   onIdea: @escaping @Sendable (Recipe) async -> Void) async throws(MealIdeasError) -> IdeasParseResult {
            IdeasParseResult(ideas: Array(ideas.prefix(request.count)), skipped: 0)
        }
    }

    @Test func claudeIsToldToCookFromWhatsIn() {
        var request = WeekPlanRequest(pantry: [rice], meals: [.init(key: DraftKey(day: week[0], slot: .dinner))])
        #expect(!WeekPlanPrompt.userMessage(request, pantryText: "[p1] Rice").contains("Cook from what's in"))
        request.fromStock = true
        let message = WeekPlanPrompt.userMessage(request, pantryText: "[p1] Rice")
        #expect(message.contains("Cook from what's in"))
        #expect(message.contains("at most 3 things bought"))
        // Options saved before LARD-95 plan a full week.
        let old = try? JSONDecoder().decode(WeekDraftOptions.self, from: Data(#"{"servings":2}"#.utf8))
        #expect(old?.fromStock == false)
    }

    /// Ideas that use nothing in the kitchen, so cooking from what's in turns them down.
    struct OutlineIdeas: MealIdeasService {
        func ideas(for request: IdeasRequest,
                   onIdea: @escaping @Sendable (Recipe) async -> Void) async throws(MealIdeasError) -> IdeasParseResult {
            let ideas = ["Fish pie", "Roast beef"].map {
                Recipe(title: $0, ingredients: [], method: [], usesPantryIDs: [], toBuy: ["fish", "potatoes"], mealTypes: [.dinner])
            }
            return IdeasParseResult(ideas: Array(ideas.prefix(request.count)), skipped: 0)
        }
    }

    // MARK: Several photos

    private func item(_ name: String, _ quantity: Double, _ unit: PantryUnit = .count, sure: Bool = true,
                      useBy: Int? = nil, at place: StorageLocation? = .fridge) -> ScannedItem {
        ScannedItem(name: name, quantity: quantity, unit: unit, isConfident: sure, useByDays: useBy, note: nil, location: place)
    }

    @Test func theSameThingInTwoPhotosIsAddedUp() {
        let first = [item("Eggs", 6, useBy: 14), item("Rice", 500, .g), item("Butter", 1, .pack), item("Milk", 2)]
        let second = [item("eggs", 4, sure: false, useBy: 10), item("Rice", 1, .kg), item("Butter", 250, .g),
                      item("Milk", 1, at: .freezer), item("Leeks", 2)]
        let merged = ScanMerge.merge(first, second)
        let eggs = merged.first { $0.name == "Eggs" }
        #expect(eggs?.quantity == 10)
        #expect(eggs?.useByDays == 10)
        #expect(eggs?.isConfident == false)
        #expect(merged.first { $0.name == "Rice" }?.quantity == 1500)
        // A pack and grams don't add up, and the freezer's milk is separate.
        #expect(merged.filter { $0.name == "Butter" }.count == 2)
        #expect(merged.filter { $0.name == "Milk" }.count == 2)
        #expect(merged.count == 7)
    }

    @Test func aScanReadsEveryPhotoIntoOneList() async throws {
        let model = ScanModel(location: .fridge, service: FixtureFridgeScanService(delay: .zero))
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { _ in }
        model.add([photo, photo])
        for _ in 0..<400 where model.reading > 0 { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(model.phase == .review)
        #expect(model.photos.count == 2)
        #expect(model.items.first { $0.name == "Chicken thighs" }?.quantity == 12)
        #expect(model.items.count == 9)
        // The freezer next: those stay in the freezer, and the fridge's stay in the fridge.
        model.location = .freezer
        model.add([photo])
        for _ in 0..<400 where model.reading > 0 { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(model.locations == [.fridge, .freezer])
        #expect(model.pantryItems().filter { $0.location == .freezer }.count == 9)
        model.retake()
        #expect(model.photos.isEmpty && model.items.isEmpty && model.phase == .choosing)
    }
}

extension CookFromStockTests {
    @Test func claudesShortIdeasRunTheStockDownToo() {
        let thighs = PantryItem(name: "Chicken thighs", location: .fridge, quantity: 12)
        let idea = Recipe(title: "Chicken traybake", ingredients: [], method: [], usesPantryIDs: [thighs.id], toBuy: ["peppers"])
        var ledger = [thighs]
        var meals = 0
        while StockPlanner.suitable(idea, cover: StockPlanner.cover(idea, servings: 2, ledger: ledger)) {
            ledger = StockPlanner.take(idea, servings: 2, from: ledger)
            meals += 1
        }
        #expect(meals == 3)
    }
}

/// LARD-97: "I've got this" on something a recipe says to buy.
extension CookFromStockTests {
    @Test func gotItAddsWhatTheRecipeNeeds() {
        let item = GotIt.pantryItem("cheddar", recipe: omelette, servings: 4)
        #expect(item.name == "Cheddar")
        #expect(item.quantity == 100 && item.unit == .g)
        #expect(item.source == .manual)
        // Now the omelette has nothing to buy.
        let pantry = [eggs, item]
        #expect(StockPlanner.cover(omelette, servings: 2, ledger: pantry).buy.isEmpty)
        // A short idea's name with no amount: one of it.
        let plain = GotIt.pantryItem("puff pastry")
        #expect(plain.name == "Puff pastry" && plain.quantity == 1)
    }

    @Test func gotItOnADraftMealCountsItAsIn() async {
        let store = HouseholdStore(kind: .inMemory)
        let defaults = UserDefaults(suiteName: "GotIt-\(UUID().uuidString)")!
        let model = WeekDraftModel(service: OutlineIdeas(), defaults: defaults)
        model.options.skipped = []
        model.options.slots = [.dinner]
        model.start(week: Array(week.prefix(1)), plan: [], pantry: [], savedIdeas: [], now: now, calendar: calendar)
        for _ in 0..<400 where model.isDrafting { try? await Task.sleep(for: .milliseconds(5)) }
        let key = model.days[0].id
        #expect(model.stock[key]?.buy == ["fish", "potatoes"])
        let added = model.gotIt("potatoes", for: key, store: store)
        #expect(added?.name == "Potatoes")
        #expect(store.pantry.map(\.name) == ["Potatoes"])
        #expect(model.stock[key]?.buy == ["fish"])
        #expect(model.stock[key]?.uses == ["potatoes"])
    }
}
