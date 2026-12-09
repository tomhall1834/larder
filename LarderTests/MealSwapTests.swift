import Foundation
import Testing
@testable import Larder

/// LARD-88 (swap from the plan, straight away), LARD-89 (type what you fancy), LARD-90 (four tabs).
@MainActor
@Suite struct MealSwapTests {
    private let calendar = Calendar(identifier: .gregorian)
    private let now = Date(timeIntervalSinceReferenceDate: 818_000_000) // a fixed day

    private var week: [Date] { WeekPlan.days(from: now, calendar: calendar) }
    private func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))!
    }

    private func recipe(_ title: String, minutes: Int = 30) -> Recipe {
        Recipe(title: title, minutes: minutes, kcalPerServing: 500, servings: 2,
               ingredients: [Ingredient(name: "Eggs", quantity: 2, unit: "count")], method: ["Cook it."])
    }

    // MARK: Known meals (LARD-88)

    @Test func offersMealsCookedBeforeButNotOnesPlannedRecentOrDisliked() {
        var disliked = recipe("Liver and onions")
        disliked.rating = .down
        let plan = [
            PlanEntry(day: day(-20), recipe: recipe("Fish pie"), cookedAt: day(-20)),
            PlanEntry(day: day(-2), recipe: recipe("Chilli"), cookedAt: day(-2)),
            PlanEntry(day: day(-15), recipe: disliked, cookedAt: day(-15)),
            PlanEntry(day: day(-25), recipe: recipe("Risotto"), cookedAt: day(-25)),
            PlanEntry(day: day(2), recipe: recipe("Risotto")),
        ]
        let known = MealSwap.known(for: DraftKey(day: day(1), slot: .dinner), plan: plan, savedIdeas: [recipe("Dal")],
                                   pantry: [], guide: WeekGuide(), week: week, now: now, calendar: calendar)
        let titles = known.map(\.recipe.title)
        #expect(titles.contains("Fish pie"))
        #expect(titles.contains("Dal"))
        #expect(!titles.contains("Chilli"))            // cooked 2 days ago
        #expect(!titles.contains("Liver and onions"))  // thumbs down
        #expect(!titles.contains("Risotto"))           // already planned this week
    }

    @Test func aTypedRequestIsntFilteredButPlainIdeasStillSuitTheMeal() {
        let slow = recipe("Slow lunch stew", minutes: 90)
        let quick = recipe("Quick wrap", minutes: 10)
        #expect(MealSwap.usable([slow, quick], slot: .lunch, wish: nil, guide: WeekGuide(), pantry: []).map(\.title) == ["Quick wrap"])
        #expect(MealSwap.usable([slow, quick], slot: .lunch, wish: "a stew", guide: WeekGuide(), pantry: []).count == 2)
    }

    // MARK: Typed request (LARD-89)

    @Test func theTypedRequestGoesToClaudeCapped() {
        var request = IdeasRequest(pantry: [], count: 3, meal: .dinner)
        #expect(!IdeasPrompt.userMessage(request, pantryText: "").contains("They asked for"))
        request.wish = "something with salmon"
        #expect(IdeasPrompt.userMessage(request, pantryText: "").contains("They asked for: something with salmon"))
        request.wish = String(repeating: "x", count: 500)
        let line = IdeasPrompt.userMessage(request, pantryText: "").split(separator: "\n").first { $0.hasPrefix("They asked for") }
        #expect(line.map { $0.count } == "They asked for: ".count + IdeasPrompt.maxAskLength)
        #expect(Prompts.text("meal-ideas")?.contains("\"They asked for\"") == true)
    }

    @Test func swapIdeasFitWhatWasTyped() async {
        let swap = MealSwapModel(service: FixtureMealIdeasService(delay: .zero))
        let result = await swap.fresh(for: PlanTarget(day: day(1), slot: .dinner), plan: [], pantry: [],
                                      wish: "salmon", shown: [], week: week)
        let titles = (try? result.get())?.map(\.title) ?? []
        #expect(titles.count == 3)
        #expect(titles.allSatisfy { $0.hasSuffix("· salmon") })
    }

    // MARK: Straight away (LARD-88)

    @Test func aShortIdeaGoesInAtOnceThenItsRecipeIsFilledIn() async throws {
        let store = HouseholdStore(kind: .inMemory)
        try store.addToPlan(recipe("Beans on toast"), on: .now, slot: .dinner)
        let ideas = IdeasModel(service: FixtureMealIdeasService(delay: .zero), details: FixtureRecipeDetailService(delay: .milliseconds(50)),
                               cache: IdeasCache(file: nil), askCache: AskCache(file: nil),
                               spend: ClaudeSpendLedger(defaults: UserDefaults(suiteName: "MealSwapTests-\(UUID().uuidString)")!))
        let swap = MealSwapModel(service: FixtureMealIdeasService(delay: .zero))
        var idea = Recipe.samples[1]
        idea.id = UUID()
        idea.ingredients = []
        idea.method = []
        #expect(idea.isOutline)

        try swap.apply(idea, to: PlanTarget(day: .now, slot: .dinner), store: store, ideas: ideas)
        let placed = try #require(PlanMoves.entry(store.plan, day: .now, slot: .dinner))
        #expect(placed.title == idea.title)
        #expect(swap.writing.contains(idea.id))

        for _ in 0..<200 where !swap.writing.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
        let filled = try #require(PlanMoves.entry(store.plan, day: .now, slot: .dinner))
        #expect(filled.id == placed.id)
        #expect(filled.recipe?.isOutline == false)
        #expect(filled.recipe?.id == idea.id)
        #expect(swap.failure == nil)
    }

    // MARK: Four tabs (LARD-90)

    @Test func trainingCoversDaysEitherSideOfAMonday() {
        let cal = TrainingPlanner.calendar
        let saturday = cal.date(from: DateComponents(year: 2026, month: 12, day: 5))!
        let dates = (0..<7).map { cal.date(byAdding: .day, value: $0, to: saturday)! }
        let schedule = TrainingSchedule(dates: dates, setup: TrainingSetup(sessions: 5), planStart: saturday, workouts: [], marked: [],
                                        today: saturday, calendar: cal)
        #expect(dates.allSatisfy { schedule.day(on: $0, calendar: cal) != nil })
        // Monday 7 December starts a new week with strength.
        #expect(schedule.day(on: dates[2], calendar: cal)?.kind == .strengthA)
    }

    @Test func useSoonIsTheNextThreeDaysAndAnythingPastItsDate() {
        let items = [PantryItem(name: "Old milk", location: .fridge, useBy: day(-1)),
                     PantryItem(name: "Chicken", location: .fridge, useBy: day(1)),
                     PantryItem(name: "Yoghurt", location: .fridge, useBy: day(3)),
                     PantryItem(name: "Cheese", location: .fridge, useBy: day(4)),
                     PantryItem(name: "Rice", location: .cupboard)]
        #expect(PantrySorting.useSoon(items, now: now, calendar: calendar).map(\.name) == ["Old milk", "Chicken", "Yoghurt"])
    }

    @Test func oldTabNamesOpenTheirNewHome() {
        #expect(RootView.tab(for: "kitchen") == "today")
        #expect(RootView.tab(for: "plan") == "week")
        #expect(RootView.tab(for: "train") == "fitness")
        // Shop lives inside Larder since LARD-135.
        #expect(RootView.tab(for: "shop") == "larder")
        #expect(RootView.tab(for: "settings") == "settings")
        // LARD-136: Shop opens Larder's shopping list.
        #expect(RootView.larderMode(for: "shop") == .shopping)
        #expect(RootView.larderMode(for: "larder") == .larder)
        #expect(RootView.larderMode(for: "week") == nil)
        #expect(RootView.tab(for: "nonsense") == "today")
    }
}

/// Planning a meal searches your meals and recipe book, and lists meals had before (Tommy, 09/12).
@Suite struct MealSwapSearchTests {
    private let calendar = Calendar(identifier: .gregorian)
    private func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000)))!
    }
    private func recipe(_ title: String, _ ingredients: [String] = []) -> Recipe {
        Recipe(title: title, ingredients: ingredients.map { Ingredient(name: $0) }, method: [])
    }

    @Test func hadBeforeIsMostRecentFirstOncePerDish() {
        let plan = [PlanEntry(day: day(-5), slot: .dinner, recipe: recipe("Chicken pie")),
                    PlanEntry(day: day(-2), slot: .dinner, recipe: recipe("Beef chilli")),
                    PlanEntry(day: day(-1), slot: .lunch, recipe: recipe("Chicken Pie")),
                    PlanEntry(day: day(1), slot: .dinner, recipe: recipe("Fish tacos"))]
        let past = MealSwap.hadBefore(plan: plan, before: day(0), calendar: calendar)
        #expect(past.map(\.recipe.title) == ["Chicken Pie", "Beef chilli"])
        #expect(past.first?.lastDay == day(-1))
    }

    @Test func searchFindsTitlesAndIngredientsAcrossSources() {
        let plan = [PlanEntry(day: day(-3), slot: .dinner, recipe: recipe("Beef chilli", ["mince", "kidney beans"]))]
        let library = MealSwap.library(plan: plan, savedIdeas: [recipe("Salmon traybake", ["salmon", "potatoes"])],
                                       book: [recipe("Beef chilli"), recipe("Salmon teriyaki", ["salmon"])],
                                       before: day(0), calendar: calendar)
        #expect(library.count == 3) // the book's chilli is the one had before
        #expect(MealSwap.search("salmon", in: library).map(\.recipe.title) == ["Salmon traybake", "Salmon teriyaki"])
        #expect(MealSwap.search("kidney", in: library).first?.source.hasPrefix("Had") == true)
        #expect(MealSwap.search("  ", in: library).isEmpty)
    }

    @Test func typosAndPartMatchesStillFindSomething() {
        let library = MealSwap.library(plan: [], savedIdeas: [],
                                       book: [recipe("Chicken fajitas", ["chicken", "peppers"]),
                                              recipe("Chicken club sandwich", ["chicken", "bread"]),
                                              recipe("Beef chilli", ["mince"])],
                                       before: day(0), calendar: calendar)
        let found = MealSwap.search("chicken sandwhich", in: library).map(\.recipe.title)
        #expect(found == ["Chicken club sandwich", "Chicken fajitas"])
        #expect(MealSwap.search("chick", in: library).count == 2)
        #expect(MealSwap.search("fish", in: library).isEmpty)
    }
}

/// Lunch is for one by default (Tommy, 09/12).
@Suite struct MealServingsTests {
    private let pie = Recipe(title: "Chicken pie", servings: 2,
                             ingredients: [Ingredient(name: "Chicken", quantity: 400, unit: "g")], method: ["Bake it."])

    @Test func lunchIsScaledToOneAsANewCopy() {
        let lunch = MealServings.sized(pie, for: .lunch, household: 2)
        #expect(lunch.servings == 1)
        #expect(lunch.ingredients.first?.quantity == 200)
        #expect(lunch.id != pie.id)
    }

    @Test func dinnerAndBreakfastStayForTheHousehold() {
        #expect(MealServings.sized(pie, for: .dinner, household: 2) == pie)
        #expect(MealServings.servings(for: .breakfast, household: 2) == 2)
    }
}
