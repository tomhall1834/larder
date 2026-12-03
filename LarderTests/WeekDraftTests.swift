import Foundation
import Testing
@testable import Larder

/// LARD-74: "Plan my week".
@MainActor
@Suite struct WeekDraftTests {
    private let calendar = Calendar(identifier: .gregorian)
    private let now = Date(timeIntervalSinceReferenceDate: 818_000_000) // a fixed day

    private var week: [Date] { WeekPlan.days(from: now, calendar: calendar) }
    private func day(_ offset: Int) -> Date { week[offset] }

    private func recipe(_ title: String, _ ingredients: [Ingredient]) -> Recipe {
        Recipe(title: title, minutes: 30, kcalPerServing: 500, servings: 2, ingredients: ingredients, method: ["Cook it."])
    }

    private func cooked(_ recipe: Recipe, daysAgo: Int) -> PlanEntry {
        let date = calendar.date(byAdding: .day, value: -daysAgo, to: calendar.startOfDay(for: now))!
        return PlanEntry(day: date, recipe: recipe, cookedAt: date)
    }

    private var eggs: PantryItem { PantryItem(name: "Eggs", location: .fridge, quantity: 6, useBy: calendar.date(byAdding: .day, value: 3, to: now)) }
    private var dozenEggs: PantryItem { PantryItem(name: "Eggs", location: .fridge, quantity: 12, useBy: calendar.date(byAdding: .day, value: 3, to: now)) }
    private var chicken: PantryItem { PantryItem(name: "Chicken thighs", location: .fridge, quantity: 4, useBy: calendar.date(byAdding: .day, value: 1, to: now)) }

    private var omelette: Recipe { recipe("Omelette", [Ingredient(name: "Eggs", quantity: 6, unit: "count")]) }
    private var frittata: Recipe { recipe("Frittata", [Ingredient(name: "Eggs", quantity: 4, unit: "count")]) }
    private var curry: Recipe { recipe("Chicken curry", [Ingredient(name: "Chicken thighs", quantity: 4, unit: "count")]) }
    private var beans: Recipe { recipe("Beans on toast", [Ingredient(name: "Baked beans", quantity: 1, unit: "pack")]) }

    // MARK: Fill order

    @Test func fillsFromMealsCookedBeforeThenSavedIdeasAndLeavesGapsForClaude() {
        let favourites = [beans]
        let ideas = [omelette]
        let days = (0..<3).map { DraftDay(day: day($0)) }
        let filled = WeekDrafter.fill(days, favourites: favourites, ideas: ideas, pantry: [eggs],
                                      exclude: [], now: now, calendar: calendar)
        #expect(filled[0].recipe?.title == "Beans on toast")
        #expect(filled[0].reason == .favourite)
        #expect(filled[1].recipe?.title == "Omelette")
        #expect(filled[1].reason == .usesStock)
        // Nothing left: a gap for the one Claude call.
        #expect(filled[2].isOpen)
    }

    @Test func soonestUseByGoesFirst() {
        let filled = WeekDrafter.fill([DraftDay(day: day(0)), DraftDay(day: day(1))], favourites: [omelette, curry],
                                      ideas: [], pantry: [eggs, chicken], exclude: [], now: now, calendar: calendar)
        // The chicken goes off tomorrow, the eggs in 3 days.
        #expect(filled.map { $0.recipe?.title } == ["Chicken curry", "Omelette"])
    }

    @Test func favouritesAreCookedMealsOnceEachNewestFirst() {
        let plan = [cooked(curry, daysAgo: 20), cooked(omelette, daysAgo: 10), cooked(curry, daysAgo: 30),
                    PlanEntry(day: day(1), recipe: beans)]
        #expect(WeekDrafter.favourites(from: plan).map(\.title) == ["Omelette", "Chicken curry"])
    }

    // MARK: No repeats

    @Test func noMealTwiceAndNothingCookedInTheLastWeek() {
        let plan = [cooked(curry, daysAgo: 3), cooked(omelette, daysAgo: 12)]
        let recent = WeekDrafter.recentlyCooked(plan, now: now, calendar: calendar)
        #expect(recent == [WeekDrafter.key("Chicken curry")])

        let days = (0..<3).map { DraftDay(day: day($0)) }
        let filled = WeekDrafter.fill(days, favourites: WeekDrafter.favourites(from: plan), ideas: [omelette, frittata],
                                      pantry: [dozenEggs, chicken], exclude: recent, now: now, calendar: calendar)
        let titles = filled.compactMap { $0.recipe?.title }
        #expect(!titles.contains("Chicken curry"))
        #expect(Set(titles).count == titles.count)
        #expect(titles == ["Omelette", "Frittata"])
    }

    @Test func lockedAndPickedMealsAreKeptEvenIfCookedRecently() {
        var days = [DraftDay(day: day(0)), DraftDay(day: day(1))]
        days[0].recipe = curry
        days[0].reason = .yourPick
        days[0].locked = true
        let filled = WeekDrafter.fill(days, favourites: [curry, beans], ideas: [], pantry: [],
                                      exclude: [WeekDrafter.key("Chicken curry")], now: now, calendar: calendar)
        #expect(filled[0].recipe?.title == "Chicken curry")
        #expect(filled[1].recipe?.title == "Beans on toast")
    }

    // MARK: Regenerate

    @Test func regenerateKeepsLockedAndRemovedDays() {
        var days = (0..<3).map { DraftDay(day: day($0)) }
        days[0].recipe = curry; days[0].locked = true
        days[1].recipe = omelette
        days[2].removed = true
        let (reset, cleared) = WeekDrafter.clearUnlocked(days)
        #expect(reset[0].recipe?.title == "Chicken curry")
        #expect(reset[1].recipe == nil)
        #expect(reset[2].removed)
        #expect(cleared == [WeekDrafter.key("Omelette")])
    }

    @Test func modelRegenerateRedoesOnlyUnlockedDays() async throws {
        let model = WeekDraftModel(service: FixtureMealIdeasService(delay: .zero), defaults: freshDefaults())
        model.options.skipped = []
        let plan = [cooked(curry, daysAgo: 9), cooked(beans, daysAgo: 9), cooked(omelette, daysAgo: 9)]
        model.start(week: Array(week.prefix(3)), plan: plan, pantry: [eggs, chicken], savedIdeas: [frittata],
                    now: now, calendar: calendar)
        await settle(model)
        let first = model.days.map { $0.recipe?.title }
        #expect(first.allSatisfy { $0 != nil })
        model.toggleLock(DraftKey(day: day(0), slot: .dinner))
        model.regenerate(now: now, calendar: calendar)
        await settle(model)
        #expect(model.days[0].recipe?.title == first[0])
        #expect(model.days[1].recipe?.title != first[1])
        #expect(model.days.compactMap { $0.recipe?.title }.count == 3)
    }

    /// Always gives the same two ideas, whatever it's asked to avoid.
    struct SameIdeas: MealIdeasService {
        func ideas(for request: IdeasRequest,
                   onIdea: @escaping @Sendable (Recipe) async -> Void) async throws(MealIdeasError) -> IdeasParseResult {
            let ideas = ["Soup", "Stew"].map { Recipe(title: $0, ingredients: [], method: [], usesPantryIDs: [], toBuy: []) }
            return IdeasParseResult(ideas: Array(ideas.prefix(request.count)), skipped: 0)
        }
    }

    @Test func regenerateKeepsARepeatRatherThanLeaveADayEmpty() async {
        let model = WeekDraftModel(service: SameIdeas(), defaults: freshDefaults())
        model.options.skipped = []
        model.start(week: Array(week.prefix(2)), plan: [], pantry: [], savedIdeas: [], now: now, calendar: calendar)
        await settle(model)
        #expect(model.days.map { $0.recipe?.title } == ["Soup", "Stew"])
        model.regenerate(now: now, calendar: calendar)
        await settle(model)
        #expect(model.days.allSatisfy { $0.recipe != nil })
        #expect(model.message == nil)
    }

    // MARK: Stock

    @Test func stockUsedByAnEarlierDayIsNotCountedAgain() {
        var days = [DraftDay(day: day(0)), DraftDay(day: day(1))]
        days[0].recipe = omelette   // all 6 eggs
        days[1].recipe = frittata   // 4 more eggs
        let stock = WeekDrafter.stock(for: days, pantry: [eggs])
        #expect(stock[DraftKey(day: day(0), slot: .dinner)] == DraftStock(uses: ["eggs"], buy: []))
        #expect(stock[DraftKey(day: day(1), slot: .dinner)] == DraftStock(uses: [], buy: ["eggs"]))

        // Some left over is still stock.
        days[0].recipe = recipe("Boiled egg", [Ingredient(name: "Eggs", quantity: 2, unit: "count")])
        #expect(WeekDrafter.stock(for: days, pantry: [eggs])[DraftKey(day: day(1), slot: .dinner)] == DraftStock(uses: ["eggs"], buy: []))
    }

    @Test func shortIdeasClaimTheirStockForTheRestOfTheWeek() {
        let items = [eggs]
        var days = [DraftDay(day: day(0)), DraftDay(day: day(1))]
        days[0].recipe = outline("Egg fried rice", uses: [items[0]], buy: ["Rice"])
        days[1].recipe = frittata
        let stock = WeekDrafter.stock(for: days, pantry: items)
        #expect(stock[DraftKey(day: day(0), slot: .dinner)] == DraftStock(uses: ["eggs"], buy: ["rice"]))
        // No amounts yet, so Monday's idea claims the eggs: Tuesday doesn't count on them (LARD-76).
        #expect(stock[DraftKey(day: day(1), slot: .dinner)] == DraftStock(uses: [], buy: ["eggs"]))

        // Two short ideas on the same item: the second shows it under Buy.
        days[1].recipe = outline("Shakshuka", uses: [items[0]])
        #expect(WeekDrafter.stock(for: days, pantry: items)[DraftKey(day: day(1), slot: .dinner)] == DraftStock(uses: [], buy: ["eggs"]))
    }

    /// LARD-76: Tommy saw the same ingredients used every day.
    @Test func savedIdeasSpreadTheStockAcrossTheWeek() {
        let items = [chicken, eggs]
        let ideas = [outline("Chicken curry", uses: [items[0]]), outline("Chicken pie", uses: [items[0]]),
                     outline("Omelette", uses: [items[1]])]
        let days = (0..<3).map { DraftDay(day: day($0)) }
        let filled = WeekDrafter.fill(days, favourites: [], ideas: ideas, pantry: items,
                                      exclude: [], now: now, calendar: calendar)
        // The chicken goes off first, so it's Monday; Tuesday uses the eggs, not the same chicken again.
        #expect(filled[0].recipe?.title == "Chicken curry")
        #expect(filled[1].recipe?.title == "Omelette")
        // The other chicken idea has nothing left to use, so Wednesday is left for Claude.
        #expect(filled[2].isOpen)
    }

    @Test func leftoverIsWhatTheDraftHasNotClaimed() {
        let items = [chicken, eggs]
        var days = [DraftDay(day: day(0)), DraftDay(day: day(1))]
        days[0].recipe = outline("Chicken curry", uses: [items[0]])
        #expect(WeekDrafter.leftover(days, pantry: items).map(\.name) == ["Eggs"])
        days[0].removed = true
        #expect(WeekDrafter.leftover(days, pantry: items).count == 2)
    }

    // MARK: Options

    @Test func optionsChooseTheMealsAndDays() {
        let plan = [PlanEntry(day: day(2), recipe: beans)]
        var options = WeekDraftOptions()
        options.toggle(day(0), .dinner, calendar: calendar)
        let gaps = options.keys(week: week, plan: plan, calendar: calendar)
        #expect(gaps.count == 5)
        #expect(!gaps.contains(DraftKey(day: day(0), slot: .dinner)))
        #expect(!gaps.contains(DraftKey(day: day(2), slot: .dinner)))
        options.mode = .replace
        #expect(options.keys(week: week, plan: plan, calendar: calendar).count == 6)

        // LARD-79: breakfast too, but no weekday lunches.
        options.slots = [.breakfast, .lunch, .dinner]
        for day in week where !calendar.isDateInWeekend(day) { options.toggle(day, .lunch, calendar: calendar) }
        let keys = options.keys(week: week, plan: plan, calendar: calendar)
        let weekendDays = week.filter { calendar.isDateInWeekend($0) }.count
        #expect(keys.filter { $0.slot == .lunch }.count == weekendDays)
        #expect(keys.filter { $0.slot == .breakfast }.count == 7)
        // In eating order within a day.
        #expect(keys == keys.sorted())
    }

    @Test func optionsAreRemembered() {
        let defaults = freshDefaults()
        var options = WeekDraftOptions()
        options.servings = 4
        options.slots = [.breakfast, .dinner]
        options.toggle(day(0), .dinner, calendar: calendar)
        options.mode = .replace
        options.guide.add(use: "Salmon")
        options.guide.add(avoid: "mushrooms")
        options.guide.styles = [.thai]
        options.save(defaults)
        #expect(WeekDraftOptions.load(defaults) == options)
    }

    @Test func optionsSavedBeforeMealTypesStillLoad() throws {
        let defaults = freshDefaults()
        let old = #"{"skippedWeekdays":[1,7],"servings":3,"mode":"replace"}"#
        defaults.set(Data(old.utf8), forKey: WeekDraftOptions.key)
        let options = WeekDraftOptions.load(defaults)
        #expect(options.servings == 3)
        #expect(options.mode == .replace)
        #expect(options.slots == [.dinner])
        #expect(options.skipped == ["1-dinner", "7-dinner"])
    }

    // MARK: Claude for the gaps

    final class CountingIdeas: MealIdeasService, @unchecked Sendable {
        private let lock = NSLock()
        private var _requests: [IdeasRequest] = []
        var requests: [IdeasRequest] { lock.withLock { _requests } }

        func ideas(for request: IdeasRequest,
                   onIdea: @escaping @Sendable (Recipe) async -> Void) async throws(MealIdeasError) -> IdeasParseResult {
            lock.withLock { _requests.append(request) }
            return try await FixtureMealIdeasService(delay: .zero).ideas(for: request, onIdea: onIdea)
        }
    }

    @Test func gapsAreFilledWithOneCall() async {
        let ideas = CountingIdeas()
        let model = WeekDraftModel(service: ideas, defaults: freshDefaults())
        model.options.skipped = []
        model.start(week: Array(week.prefix(4)), plan: [cooked(beans, daysAgo: 10)], pantry: [eggs], savedIdeas: [],
                    now: now, calendar: calendar)
        await settle(model)
        #expect(ideas.requests.count == 1)
        #expect(ideas.requests.first?.count == 3)
        #expect(ideas.requests.first?.alreadySuggested.contains("Beans on toast") == true)
        #expect(model.days.allSatisfy { $0.recipe != nil })
        #expect(model.days.filter { $0.reason == .new }.count == 3)
    }

    /// LARD-76: Claude gets only the stock the draft hasn't used, and is told the meals share it.
    @Test func gapCallGetsTheLeftoverStockAndSpreadsIt() async {
        let ideas = CountingIdeas()
        let model = WeekDraftModel(service: ideas, defaults: freshDefaults())
        model.options.skipped = []
        let items = [chicken, eggs]
        model.start(week: Array(week.prefix(3)), plan: [], pantry: items,
                    savedIdeas: [outline("Chicken curry", uses: [items[0]])], now: now, calendar: calendar)
        await settle(model)
        guard let request = ideas.requests.first else { Issue.record("No Claude call"); return }
        #expect(request.pantry.map(\.name) == ["Eggs"])
        #expect(request.sharedWeek)
        #expect(request.count == 2)
        let message = IdeasPrompt.userMessage(request, pantryText: "")
        #expect(message.contains("use each item in only one meal"))
    }

    @Test func gapCallGetsTheWholeStockWhenTheDraftHasUsedItAll() async {
        let ideas = CountingIdeas()
        let model = WeekDraftModel(service: ideas, defaults: freshDefaults())
        model.options.skipped = []
        let item = chicken
        model.start(week: Array(week.prefix(2)), plan: [], pantry: [item],
                    savedIdeas: [outline("Chicken curry", uses: [item])], now: now, calendar: calendar)
        await settle(model)
        // An empty kitchen would get no ideas back at all; the meal can say what to buy instead.
        #expect(ideas.requests.first?.pantry.count == 1)
    }

    @Test func ideasScreenIsNotAWeek() {
        let message = IdeasPrompt.userMessage(IdeasRequest(pantry: [], count: 3), pantryText: "")
        #expect(!message.contains("same week"))
    }

    @Test func noCallWhenEverythingIsKnown() async {
        let ideas = CountingIdeas()
        let model = WeekDraftModel(service: ideas, defaults: freshDefaults())
        model.options.skipped = []
        model.start(week: Array(week.prefix(2)), plan: [cooked(beans, daysAgo: 10)], pantry: [eggs],
                    savedIdeas: [omelette], now: now, calendar: calendar)
        #expect(model.phase == .ready)
        #expect(ideas.requests.isEmpty)
    }

    // MARK: Cancel and Accept

    @Test func cancelChangesNothing() async throws {
        let store = HouseholdStore(kind: .inMemory)
        try store.add([eggs])
        try store.addToPlan(beans, on: WeekPlan.days()[1])
        let planBefore = store.plan
        let shoppingBefore = store.shopping

        let model = WeekDraftModel(service: FixtureMealIdeasService(delay: .zero), defaults: freshDefaults())
        model.options.skipped = []
        model.options.mode = .replace
        model.start(week: WeekPlan.days(), plan: store.plan, pantry: store.pantry, savedIdeas: [omelette])
        await settle(model)
        #expect(!model.days.isEmpty)
        model.cancel()

        #expect(store.plan == planBefore)
        #expect(store.shopping == shoppingBefore)
        #expect(model.days.isEmpty)
    }

    @Test func acceptWritesThePlanGetsFullRecipesAndBuildsTheShoppingList() async throws {
        let store = HouseholdStore(kind: .inMemory)
        try store.add([eggs])
        let model = WeekDraftModel(service: FixtureMealIdeasService(delay: .zero), defaults: freshDefaults())
        model.options.skipped = []
        let week = Array(WeekPlan.days().prefix(2))
        model.start(week: week, plan: store.plan, pantry: store.pantry, savedIdeas: [])
        await settle(model)
        #expect(model.days.allSatisfy { $0.recipe?.isOutline == true })

        let details = FixtureRecipeDetailService(delay: .zero)
        let count = await model.accept(store: store) { outline, pantry throws(MealIdeasError) in
            try await details.details(for: outline, pantry: pantry)
        }
        let planned = WeekPlan.rows(store.plan, slot: .dinner, days: week)
        #expect(planned.allSatisfy { $0?.recipe?.isOutline == false })
        #expect((count ?? 0) > 0)
        #expect(!store.shopping.isEmpty)
    }

    @Test func failedRecipeFetchSavesNothing() async throws {
        let store = HouseholdStore(kind: .inMemory)
        let model = WeekDraftModel(service: FixtureMealIdeasService(delay: .zero), defaults: freshDefaults())
        model.options.skipped = []
        model.start(week: Array(WeekPlan.days().prefix(2)), plan: [], pantry: [eggs], savedIdeas: [])
        await settle(model)
        let count = await model.accept(store: store) { _, _ throws(MealIdeasError) in throw .claude(.offline) }
        #expect(count == nil)
        #expect(store.plan.isEmpty)
        #expect(model.phase == .ready)
        #expect(model.message != nil)
    }

    @Test func servingsScaleACopyNotTheMealCookedBefore() async throws {
        let store = HouseholdStore(kind: .inMemory)
        let model = WeekDraftModel(service: FixtureMealIdeasService(delay: .zero), defaults: freshDefaults())
        model.options.skipped = []
        model.options.servings = 4
        let today = WeekPlan.days()[0]
        let favourite = omelette
        model.start(week: [today], plan: [cooked(favourite, daysAgo: 10)], pantry: [], savedIdeas: [])
        _ = await model.accept(store: store) { recipe, _ throws(MealIdeasError) in recipe }
        let planned = try #require(store.plan.first?.recipe)
        #expect(planned.servings == 4)
        #expect(planned.ingredients.first?.quantity == 12)
        #expect(planned.id != favourite.id)
        #expect(favourite.ingredients.first?.quantity == 6)
    }

    // MARK: Helpers

    private func outline(_ title: String, uses: [PantryItem], buy: [String] = []) -> Recipe {
        Recipe(title: title, ingredients: [], method: [], usesPantryIDs: uses.map(\.id), toBuy: buy)
    }

    private func freshDefaults() -> UserDefaults {
        UserDefaults(suiteName: "WeekDraftTests-\(UUID().uuidString)")!
    }

    private func settle(_ model: WeekDraftModel) async {
        for _ in 0..<400 where model.isDrafting { try? await Task.sleep(for: .milliseconds(5)) }
    }
}
