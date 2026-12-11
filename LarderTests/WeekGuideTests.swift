import Foundation
import Testing
@testable import Larder

/// LARD-79: Plan my week by meal, guided by ingredients and styles.
@MainActor
@Suite struct WeekGuideTests {
    private let calendar = Calendar(identifier: .gregorian)
    private let now = Date(timeIntervalSinceReferenceDate: 818_000_000)
    private var week: [Date] { WeekPlan.days(from: now, calendar: calendar) }

    private func recipe(_ title: String, _ names: [String] = [], types: [MealType]? = nil, minutes: Int = 40) -> Recipe {
        var recipe = Recipe(title: title, minutes: minutes, servings: 2,
                            ingredients: names.map { Ingredient(name: $0, quantity: 1, unit: "count") }, method: ["Cook it."])
        recipe.mealTypes = types
        return recipe
    }

    private func freshDefaults() -> UserDefaults {
        UserDefaults(suiteName: "WeekGuideTests-\(UUID().uuidString)")!
    }

    private func settle(_ model: WeekDraftModel) async {
        for _ in 0..<400 where model.isDrafting { try? await Task.sleep(for: .milliseconds(5)) }
    }

    // MARK: Meal types

    @Test func noBreakfastRecipeInADinnerSlot() {
        let pancakes = recipe("Pancakes", ["Eggs", "Flour"])
        let days = [DraftDay(day: week[0], slot: .breakfast), DraftDay(day: week[0], slot: .dinner)]
        let filled = WeekDrafter.fill(days, favourites: [pancakes], pantry: [], exclude: [],
                                      now: now, calendar: calendar)
        #expect(filled[0].slot == .breakfast)
        #expect(filled[0].recipe?.title == "Pancakes")
        // Dinner is left for Claude rather than getting pancakes.
        #expect(filled[1].isOpen)
        #expect(WeekDrafter.alternatives(for: filled[1].id, in: [filled[1]], favourites: [pancakes], ideas: [],
                                         pantry: [], exclude: [], now: now, calendar: calendar).isEmpty)
    }

    @Test func claudeIdeasForTheWrongMealAreNotPlaced() async {
        // The fixture's three: pie and pasta are lunch or dinner, the frittata is any meal.
        let model = WeekDraftModel(service: FixtureMealIdeasService(delay: .zero), defaults: freshDefaults())
        model.options.slots = [.breakfast]
        model.options.skipped = []
        model.start(week: [week[0]], plan: [], pantry: [], savedIdeas: [], now: now, calendar: calendar)
        await settle(model)
        #expect(model.days.count == 1)
        #expect(model.days[0].recipe?.title == "Spinach & cheddar frittata")
    }

    @Test func pickingByHandShowsMealsForTheSlotFirst() async {
        let model = WeekDraftModel(service: FixtureMealIdeasService(delay: .zero), defaults: freshDefaults())
        model.options.slots = [.dinner]
        model.start(week: [week[0]], plan: [], pantry: [], savedIdeas: [recipe("Porridge"), recipe("Fish pie")],
                    now: now, calendar: calendar)
        await settle(model)
        let titles = model.pickable(for: .dinner).map(\.recipe.title)
        // Pancakes-for-dinner is the person's call, so breakfasts are there, just last.
        #expect(titles.last == "Porridge")
        #expect(titles.contains("Fish pie"))
    }

    // MARK: Guide

    @Test func avoidsNeverAppear() async {
        var guide = WeekGuide()
        guide.add(avoid: "Mushrooms")
        let risotto = recipe("Mushroom risotto", ["Mushrooms", "Rice"])
        let pie = recipe("Chicken pie", ["Chicken thighs"])
        var idea = Recipe(title: "Creamy pasta", ingredients: [], method: [], toBuy: ["mushroom"])
        idea.mealTypes = [.dinner]
        let days = [DraftDay(day: week[0]), DraftDay(day: week[1]), DraftDay(day: week[2])]
        let filled = WeekDrafter.fill(days, favourites: [risotto, pie, idea], pantry: [], exclude: [],
                                      guide: guide, now: now, calendar: calendar)
        #expect(filled.compactMap(\.recipe?.title) == ["Chicken pie"])
        #expect(WeekDrafter.alternatives(for: filled[1].id, in: filled, favourites: [risotto, pie], ideas: [idea],
                                         pantry: [], exclude: [], guide: guide, now: now, calendar: calendar).isEmpty)

        // From Claude too: the fixture's pie has mushrooms in it, so it's never placed.
        let model = WeekDraftModel(service: FixtureMealIdeasService(delay: .zero), defaults: freshDefaults())
        model.options.guide = guide
        model.start(week: Array(week.prefix(3)), plan: [], pantry: [], savedIdeas: [risotto], now: now, calendar: calendar)
        await settle(model)
        let drafted = model.days.compactMap(\.recipe)
        #expect(!drafted.contains { guide.avoids($0, pantry: []) })
        #expect(!model.pickable(for: .dinner).contains { $0.recipe.title == "Mushroom risotto" })
    }

    @Test func avoidingMatchesWholeWordsAndPlurals() {
        var guide = WeekGuide()
        guide.add(avoid: "egg")
        #expect(guide.avoids(recipe("Fried eggs"), pantry: []))
        #expect(!guide.avoids(recipe("Eggplant parmigiana"), pantry: []))
        // Pantry items a short idea uses count too.
        let item = PantryItem(name: "Eggs", location: .fridge, quantity: 6)
        let idea = Recipe(title: "Fried rice", ingredients: [], method: [], usesPantryIDs: [item.id])
        #expect(guide.avoids(idea, pantry: [item]))
    }

    @Test func usingAndAvoidingTheSameThingCantBothBeOn() {
        var guide = WeekGuide()
        guide.add(use: "Chicken")
        guide.add(avoid: "chicken")
        #expect(guide.use.isEmpty)
        #expect(guide.avoid == ["chicken"])
    }

    @Test func theGuideWeightsTheChoice() {
        var guide = WeekGuide()
        guide.add(use: "salmon")
        let days = [DraftDay(day: week[0])]
        // Both use stock that keeps equally well, so without a guide the first one wins.
        let pantry = [PantryItem(name: "Chicken thighs", location: .fridge, quantity: 4),
                      PantryItem(name: "Salmon", location: .fridge, quantity: 2)]
        let ideas = [recipe("Chicken curry", ["Chicken thighs"]), recipe("Salmon traybake", ["Salmon"])]
        #expect(WeekDrafter.fill(days, favourites: ideas, pantry: pantry, exclude: [],
                                 now: now, calendar: calendar)[0].recipe?.title == "Chicken curry")
        #expect(WeekDrafter.fill(days, favourites: ideas, pantry: pantry, exclude: [], guide: guide,
                                 now: now, calendar: calendar)[0].recipe?.title == "Salmon traybake")
        guide = WeekGuide(styles: [.indian])
        #expect(WeekDrafter.fill(days, favourites: ideas.reversed(), pantry: pantry, exclude: [], guide: guide,
                                 now: now, calendar: calendar)[0].recipe?.title == "Chicken curry")
    }

    @Test func likedMealsStillComeBeforeTheGuide() {
        var liked = recipe("Beef chilli", ["Beef mince"])
        liked.rating = .up
        let guide = WeekGuide(use: ["salmon"])
        let filled = WeekDrafter.fill([DraftDay(day: week[0])], favourites: [liked, recipe("Salmon pie", ["Salmon"])],
                                      pantry: [], exclude: [], guide: guide, now: now, calendar: calendar)
        #expect(filled[0].recipe?.title == "Beef chilli")
        #expect(filled[0].reason == .liked)
    }

    @Test func stylesMatchSensibly() {
        let text = { (r: Recipe) in WeekGuide.words(of: r, pantry: []) }
        let pasta = recipe("Creamy chicken pasta", ["Chicken thighs", "Penne"], minutes: 25)
        #expect(GuideStyle.italian.matches(pasta, text: text(pasta)))
        #expect(GuideStyle.quick.matches(pasta, text: text(pasta)))
        #expect(!GuideStyle.veggie.matches(pasta, text: text(pasta)))
        let dal = recipe("Red lentil dal", ["Lentils"])
        #expect(GuideStyle.veggie.matches(dal, text: text(dal)))
        #expect(GuideStyle.indian.matches(dal, text: text(dal)))
    }

    // MARK: Claude

    @Test func gapCallsGetTheMealTypeAndGuide() async {
        let ideas = WeekDraftTests.CountingIdeas()
        let model = WeekDraftModel(service: ideas, defaults: freshDefaults())
        model.options.slots = [.breakfast, .dinner]
        model.options.guide = WeekGuide(use: ["salmon"], avoid: ["mushrooms"], styles: [.thai], note: "One fish night")
        model.start(week: Array(week.prefix(2)), plan: [], pantry: [], savedIdeas: [], now: now, calendar: calendar)
        await settle(model)
        let requests = ideas.requests.sorted { $0.meal.rawValue < $1.meal.rawValue }
        #expect(requests.map(\.meal) == [.breakfast, .dinner])
        #expect(requests.map(\.count) == [2, 2])
        #expect(requests.allSatisfy { $0.guide?.avoid == ["mushrooms"] && $0.sharedWeek })
        let message = IdeasPrompt.userMessage(requests[0], pantryText: "")
        #expect(message.contains("Meal: breakfast"))
        #expect(message.contains("Never use, not even a little: mushrooms"))
        #expect(message.contains("Use these if you can: salmon"))
        #expect(message.contains("Styles wanted, across the week: Thai"))
        #expect(message.contains("this week they're after: \"One fish night\" Follow this closely"))
    }

    /// Tommy, 11/12: "What are you after this week?" goes to Claude whole, up to a long paragraph.
    @Test func ownWordsGoToClaudeWhole() {
        let long = String(repeating: "Warming food midweek. ", count: 30)
        let lines = WeekGuide(note: long).promptLines.joined()
        #expect(lines.contains(String(long.trimmingCharacters(in: .whitespacesAndNewlines).prefix(WeekGuide.maxNote))))
        #expect(WeekQuestion.allCases.first == .lighter)
    }

    /// LARD-84: answers are remembered, and what was saved before the cards still counts.
    @Test func answersAreRememberedAndOldSettingsCarryOver() {
        let defaults = freshDefaults()
        let old = #"{"guide":{"use":[],"avoid":["mushrooms"],"styles":["light","quick","thai"],"note":""},"standing":{"use":["chicken"],"avoid":[],"styles":["veggie"],"note":""}}"#
        defaults.set(Data(old.utf8), forKey: WeekDraftOptions.key)
        var options = WeekDraftOptions.load(defaults)
        #expect(options.guide.use == ["chicken"])
        #expect(options.guide.avoid == ["mushrooms"])
        #expect(options.guide.styles == [.thai])
        #expect(options.guide.lighter == .allWeek && options.guide.weeknights == .quick && options.guide.veggie == .mostly)
        options.guide.fishNights = .two
        options.guide.shop = .small
        options.guide.veggie = nil
        options.save(defaults)
        // "Don't mind" stays that way: nothing standing puts it back.
        #expect(WeekDraftOptions.load(defaults) == options)
    }

    @Test func answersReachClaudeAndSteerTheChoice() {
        let guide = WeekGuide(lighter: .allWeek, fishNights: .one, veggie: .couple, weeknights: .quick, weekends: .ambitious, shop: .small)
        let lines = guide.promptLines.joined(separator: "\n")
        for text in ["400 to 550 kcal", "one fish dinner", "two vegetarian", "30 minutes or less", "more ambitious", "about 10 different"] {
            #expect(lines.contains(text))
        }
        #expect(!guide.isEmpty)
        #expect(guide.summary.contains("Small shop"))
        #expect(WeekGuide(weeknights: .quick).bonus(recipe("Toast", ["Bread"], minutes: 10), pantry: []) > 0)
    }

    @Test func aTweakRemembersAndRedoesTheDraft() async {
        let defaults = freshDefaults()
        let ideas = WeekDraftTests.CountingIdeas()
        let model = WeekDraftModel(service: ideas, defaults: defaults)
        model.options.skipped = []
        model.start(week: Array(week.prefix(2)), plan: [], pantry: [], savedIdeas: [], now: now, calendar: calendar)
        await settle(model)
        model.tweak(now: now, calendar: calendar) { $0.lighter = .allWeek }
        await settle(model)
        #expect(ideas.requests.last?.guide?.lighter == .allWeek)
        #expect(WeekDraftOptions.load(defaults).guide.lighter == .allWeek)
    }

    @Test func acceptPlansEachMealInItsSlotAndShopsForAll() async throws {
        let store = HouseholdStore(kind: .inMemory)
        let model = WeekDraftModel(service: FixtureMealIdeasService(delay: .zero, short: false), defaults: freshDefaults())
        model.options.slots = [.breakfast, .dinner]
        let today = Calendar.current.startOfDay(for: .now)
        model.start(week: [today], plan: [], pantry: [], savedIdeas: [])
        await settle(model)
        _ = await model.accept(store: store) { recipe, _ throws(MealIdeasError) in recipe }
        #expect(Set(store.plan.map(\.slot)) == [.breakfast, .dinner])
        #expect(store.plan.first { $0.slot == .breakfast }?.recipe?.fits(.breakfast) == true)
        #expect(!store.shopping.isEmpty)
    }
}

/// LARD-86: more choice, calories on recipes, and logging what was eaten.
@Suite struct MoreChoiceTests {
    @Test func proteinsCycleAndAreHardWhenLeftOut() {
        var guide = WeekGuide()
        guide.cycle(.lamb)
        #expect(guide.choice(.lamb) == .wanted)
        #expect(guide.promptLines.joined().contains("include each at least once if you can: lamb"))
        guide.cycle(.lamb)
        #expect(guide.choice(.lamb) == .leftOut)
        #expect(guide.avoids(Recipe(title: "Lamb tagine", ingredients: [], method: []), pantry: []))
        #expect(!guide.avoids(Recipe(title: "Chicken tagine", ingredients: [], method: []), pantry: []))
        #expect(guide.promptLines.joined().contains("Never use, not even a little: lamb"))
        guide.cycle(.lamb)
        #expect(guide.choice(.lamb) == .either)
        #expect(guide.isEmpty)
    }

    @Test func leavingOutBeansAndLentilsKeepsGreenBeans() {
        let guide = WeekGuide(leftOut: [.pulses])
        #expect(!guide.avoids(Recipe(title: "Green beans and salmon", ingredients: [], method: []), pantry: []))
        #expect(guide.avoids(Recipe(title: "Red lentil soup", ingredients: [], method: []), pantry: []))
    }

    @Test func everyStyleIsOfferedOnceAndSteers() {
        let offered = GuideStyle.cuisines + GuideStyle.kinds
        #expect(Set(offered).count == offered.count)
        #expect(offered.count == GuideStyle.allCases.count - 3) // quick, light and veggie have their own cards
        #expect(WeekGuide(styles: [.korean]).bonus(Recipe(title: "Gochujang chicken", ingredients: [], method: []), pantry: []) > 0)
    }

    @Test func whatWasEatenIsLogged() throws {
        let pie = Recipe(title: "Pie", minutes: 45, kcalPerServing: 600, ingredients: [], method: [])
        #expect(pie.timeAndKcal == "45 min · ~600 kcal")
        let entry = try #require(BackdatedCooking.logEntry(for: pie, slot: .dinner, at: .now, portions: 1.5))
        #expect(entry.kcal == 900)
        #expect(entry.amount == "1.5 portions")
    }
}
