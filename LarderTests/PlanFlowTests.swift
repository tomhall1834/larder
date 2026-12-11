import Foundation
import Testing
@testable import Larder

/// The redesigned Plan my week (Tommy, 11/12): days, cooking style, ideas, and the board.
@MainActor
struct PlanFlowTests {
    private let calendar = Calendar.current
    private var monday: Date {
        calendar.startOfDay(for: calendar.date(from: DateComponents(year: 2030, month: 1, day: 7))!)
    }
    private func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: monday)! }
    private func key(_ offset: Int, _ slot: MealSlot) -> DraftKey { DraftKey(day: day(offset), slot: slot) }

    private func idea(_ title: String, _ slot: MealSlot = .dinner, prep: Bool = false, portions: Int = 1) -> PlanIdea {
        PlanIdea(recipe: Recipe(title: title, minutes: 30, kcalPerServing: 500, servings: 2, ingredients: [], method: []),
                 slot: slot, prep: prep, portions: prep ? portions : 1)
    }

    private func full(_ title: String, servings: Int = 2) -> Recipe {
        Recipe(title: title, minutes: 30, kcalPerServing: 500, servings: servings,
               ingredients: [Ingredient(name: "Beef mince", quantity: 500, unit: "g")], method: ["Cook it."])
    }

    // MARK: How many ideas

    @Test func asksForAboutOneAndAHalfTimesTheMealsNeeded() {
        #expect(PlanIdeaCount.meals(slots: 7, style: .individual) == 7)
        #expect(PlanIdeaCount.meals(slots: 6, style: .prep) == 2)
        #expect(PlanIdeaCount.meals(slots: 7, style: .mix) == 5)
        // Two batches cover six of seven meals; one more is cooked fresh.
        #expect(PlanIdeaCount.meals(slots: 7, style: .mix, prepBatches: 2) == 3)
        #expect(PlanIdeaCount.toAsk(meals: 7) == 11)
        #expect(PlanIdeaCount.toAsk(meals: 2) == 3)
        #expect(PlanIdeaCount.toAsk(meals: 1) == 2)
        #expect(PlanIdeaCount.toAsk(meals: 20) == PlanIdeaCount.maxPerMeal)
        #expect(PlanIdeaCount.toAsk(meals: 0) == 0)
    }

    // MARK: Setup

    @Test func openMealsLeaveOutWhatsPlannedAlready() {
        var setup = PlanSetup()
        setup.start = monday
        setup.length = 3
        setup.slots = [.lunch, .dinner]
        let plan = [PlanEntry(day: day(1), slot: .dinner, recipe: full("Pie"))]
        #expect(setup.keys().count == 6)
        #expect(setup.open(plan: plan).count == 5)
        #expect(!setup.open(plan: plan).contains(key(1, .dinner)))
    }

    @Test func answersAreRememberedButTheStartDayIsNot() throws {
        var setup = PlanSetup()
        setup.start = day(30)
        setup.length = 10
        setup.styles = [.lunch: .prep]
        setup.prepBatches = [.dinner: 2]
        setup.guide.note = "Fakeaway Friday"
        let decoded = try JSONDecoder().decode(PlanSetup.self, from: JSONEncoder().encode(setup))
        #expect(decoded.length == 10)
        #expect(decoded.style(.lunch) == .prep)
        #expect(decoded.style(.dinner) == .individual)
        #expect(decoded.prepBatches[.dinner] == 2)
        #expect(decoded.guide.note == "Fakeaway Friday")
        #expect(calendar.isDateInToday(decoded.start))
    }

    // MARK: Board

    @Test func aMealPrepIdeaOnLaterMealsIsEatenFromTheBatch() {
        let chilli = idea("Chilli", prep: true, portions: 3)
        var board = PlanBoard()
        board.place(chilli, on: key(2, .dinner))
        board.place(chilli, on: key(0, .dinner))
        board.place(chilli, on: key(1, .dinner))
        #expect(board.placements[key(0, .dinner)]?.fromEarlier == false)
        #expect(board.placements[key(1, .dinner)]?.fromEarlier == true)
        #expect(board.placements[key(2, .dinner)]?.fromEarlier == false)
        // Taken off the cook day, the next one becomes the cook.
        board.remove(key(0, .dinner))
        #expect(board.placements[key(1, .dinner)]?.fromEarlier == false)
    }

    @Test func anIndividualIdeaTwiceIsCookedTwice() {
        let pasta = idea("Pasta")
        var board = PlanBoard()
        board.place(pasta, on: key(0, .dinner))
        board.place(pasta, on: key(3, .dinner))
        let meals = board.meals(household: 2)
        #expect(meals.allSatisfy { $0.cookedAt == nil && $0.servings == 2 })
    }

    @Test func servingsAddUpForEverythingEatenFromOneCook() {
        let chilli = idea("Chilli", prep: true, portions: 4)
        let pie = idea("Pie")
        var board = PlanBoard()
        board.place(chilli, on: key(0, .dinner))
        board.place(chilli, on: key(1, .dinner))
        board.place(chilli, on: key(3, .dinner))
        board.place(pie, on: key(2, .dinner))
        board.leftovers(from: key(2, .dinner), into: key(3, .lunch))
        let meals = Dictionary(uniqueKeysWithValues: board.meals(household: 2).map { ($0.key, $0) })
        #expect(meals[key(0, .dinner)]?.servings == 6)
        #expect(meals[key(3, .dinner)]?.cookedAt == key(0, .dinner))
        #expect(meals[key(3, .dinner)]?.daysLater == 3)
        // Lunch is for one, so the pie is cooked for three.
        #expect(meals[key(2, .dinner)]?.servings == 3)
        #expect(meals[key(3, .lunch)]?.cookedAt == key(2, .dinner))
    }

    @Test func leftoversPastTwoDaysAreFrozen() {
        let late = Leftovers.recipe(of: full("Chilli"), servings: 2, slot: .dinner, prep: true, daysLater: 3, cookedOn: monday)
        #expect(late.method.contains { $0.contains("Freeze") })
        #expect(late.mealTypes == [.dinner])
        let soon = Leftovers.recipe(of: full("Chilli"), servings: 1)
        #expect(!soon.method.contains { $0.contains("Freeze") })
        #expect(soon.mealTypes == [.lunch])
    }

    @Test func droppingAnIdeaTakesItOffTheBoard() {
        let model = PlanFlowModel(service: FixturePlanIdeasService(delay: .zero), defaults: UserDefaults(suiteName: "PlanFlowTests")!)
        model.addOwn(full("Pie"), slot: .dinner)
        let pie = model.ideas[0]
        model.place(pie.id, on: key(0, .dinner))
        #expect(model.mealCount == 1)
        model.toggleKeep(pie.id)
        #expect(model.mealCount == 0)
    }

    // MARK: Plan for me without Claude

    @Test func theSimpleArrangerFillsBatchesThenSingles() {
        let oats = idea("Overnight oats", .breakfast, prep: true, portions: 6)
        let pie = idea("Pie")
        let curry = idea("Curry")
        let keys = (0..<3).flatMap { [key($0, .breakfast), key($0, .lunch), key($0, .dinner)] }
        let board = PlanArranger.arrange(PlanBoard(), ideas: [oats, pie, curry], open: keys)
        #expect((0..<3).allSatisfy { board.placements[key($0, .breakfast)]?.idea == oats.id })
        #expect(board.placements[key(0, .dinner)]?.idea == pie.id)
        #expect(board.placements[key(1, .dinner)]?.idea == curry.id)
        #expect(board.placements[key(2, .dinner)] == nil)
        // No lunch ideas: lunches after a dinner are its leftovers.
        #expect(board.placements[key(1, .lunch)] == Placement(idea: pie.id, fromEarlier: true))
        #expect(board.placements[key(2, .lunch)] == Placement(idea: curry.id, fromEarlier: true))
        #expect(board.placements[key(0, .lunch)] == nil)
    }

    @Test func theArrangerLeavesSkippedAndFilledMealsAlone() {
        let pie = idea("Pie")
        let curry = idea("Curry")
        var start = PlanBoard()
        start.skip(key(0, .dinner))
        start.place(curry, on: key(1, .dinner))
        let board = PlanArranger.arrange(start, ideas: [pie, curry], open: [key(0, .dinner), key(1, .dinner), key(2, .dinner)])
        #expect(board.placements[key(0, .dinner)] == nil)
        #expect(board.placements[key(1, .dinner)]?.idea == curry.id)
        #expect(board.placements[key(2, .dinner)]?.idea == pie.id)
    }

    // MARK: Claude's ideas

    private func request(_ meals: [PlanIdeasRequest.Meal], guide: WeekGuide = .init()) -> PlanIdeasRequest {
        PlanIdeasRequest(pantry: [], days: [day(0), day(6)], servings: 2, meals: meals, guide: guide,
                         alreadySuggested: ["Fish pie"], notLiked: [])
    }

    @Test func ideasAreCheckedBeforeTheyreShown() throws {
        var guide = WeekGuide()
        guide.avoid = ["mushrooms"]
        let request = request([.init(slot: .dinner, count: 3, style: .individual, ideas: 2),
                               .init(slot: .lunch, count: 3, style: .prep, ideas: 1)], guide: guide)
        let reply = """
        {"ideas":[
         {"meal":"dinner","title":"Beef chilli","pitch":"Smoky.","minutes":40,"kcal_per_serving":600,"uses":[],"buy":[],"prep":true,"portions":4},
         {"meal":"dinner","title":"Mushroom risotto","pitch":"Creamy.","minutes":40,"kcal_per_serving":600,"uses":[],"buy":[],"prep":false,"portions":1},
         {"meal":"dinner","title":"Fish pie","pitch":"Again.","minutes":40,"kcal_per_serving":600,"uses":[],"buy":[],"prep":false,"portions":1},
         {"meal":"breakfast","title":"Porridge","pitch":"Not asked for.","minutes":5,"kcal_per_serving":300,"uses":[],"buy":[],"prep":false,"portions":1},
         {"meal":"lunch","title":"Lentil soup","pitch":"Keeps.","minutes":30,"kcal_per_serving":350,"uses":[],"buy":[],"prep":false,"portions":40},
         {"meal":"dinner","title":"Beef Chilli","pitch":"Same again.","minutes":40,"kcal_per_serving":600,"uses":[],"buy":[],"prep":false,"portions":1}
        ]}
        """
        let ideas = try PlanIdeasPrompt.parseIdeas(reply, request: request, pantryIDs: [:])
        #expect(ideas.map(\.recipe.title) == ["Beef chilli", "Lentil soup"])
        // Individual dinners are never meal prep; meal-prep lunches always are, within 2 to 6 portions.
        #expect(ideas[0].prep == false && ideas[0].portions == 1)
        #expect(ideas[1].prep == true && ideas[1].portions == PlanIdea.maxPortions)
        #expect(ideas[1].recipe.servings == 1)
        #expect(ideas[0].recipe.isOutline)
    }

    @Test func theMessageSaysHowEachMealIsCookedAndWhatTheyreAfter() {
        var guide = WeekGuide()
        guide.note = "Fakeaway on Friday"
        let text = PlanIdeasPrompt.ideasMessage(request([
            .init(slot: .dinner, count: 7, style: .mix, prepBatches: 2, ideas: 5),
            .init(slot: .lunch, count: 5, style: .prep, ideas: 3),
            .init(slot: .breakfast, count: 0, style: .individual, ideas: 0),
        ], guide: guide), pantryText: "")
        #expect(text.contains("- dinner: 7 to fill. Mix: exactly 2 meal-prep ideas, the rest individual. Ideas wanted: 5."))
        #expect(text.contains("- lunch: 5 to fill. Meal prep. Ideas wanted: 3."))
        #expect(!text.contains("- breakfast"))
        #expect(text.contains("Fakeaway on Friday"))
        #expect(text.contains("- Fish pie"))
    }

    // MARK: Claude's arrangement

    @Test func claudesArrangementIsChecked() throws {
        let chilli = idea("Chilli", prep: true, portions: 5)
        let pie = idea("Pie")
        let wrap = idea("Wrap", .lunch)
        var start = PlanBoard()
        start.place(pie, on: key(0, .dinner))
        let keys = (0..<4).flatMap { [key($0, .lunch), key($0, .dinner)] }
        let request = PlanArrangeRequest(keys: keys, planned: [key(3, .dinner): "Takeaway"], board: start,
                                         ideas: [chilli, pie, wrap], note: "")
        let (text, slots, ideas) = PlanIdeasPrompt.arrangeMessage(request)
        #expect(text.contains("already planned: Takeaway"))
        let slotID = { (k: DraftKey) in slots.first { $0.value == k }!.key }
        let ideaID = { (i: PlanIdea) in ideas.first { $0.value == i.id }!.key }
        let reply = """
        {"placements":[
         {"slot":"\(slotID(key(0, .dinner)))","idea":"\(ideaID(chilli))","from_earlier":false},
         {"slot":"\(slotID(key(1, .lunch)))","idea":"\(ideaID(pie))","from_earlier":true},
         {"slot":"\(slotID(key(1, .dinner)))","idea":"\(ideaID(chilli))","from_earlier":false},
         {"slot":"\(slotID(key(2, .dinner)))","idea":"\(ideaID(chilli))","from_earlier":true},
         {"slot":"\(slotID(key(3, .dinner)))","idea":"\(ideaID(chilli))","from_earlier":true},
         {"slot":"\(slotID(key(0, .lunch)))","idea":"\(ideaID(chilli))","from_earlier":false},
         {"slot":"\(slotID(key(2, .lunch)))","idea":"\(ideaID(wrap))","from_earlier":true},
         {"slot":"\(slotID(key(3, .lunch)))","idea":"\(ideaID(chilli))","from_earlier":true}
        ]}
        """
        let board = try PlanIdeasPrompt.parseArrangement(reply, request: request, slots: slots, ideas: ideas)
        // Meals already filled, or planned, stay as they are.
        #expect(board.placements[key(0, .dinner)]?.idea == pie.id)
        #expect(board.placements[key(3, .dinner)] == nil)
        // Monday's pie for Tuesday's lunch is leftovers; a dinner idea isn't a lunch otherwise.
        #expect(board.placements[key(1, .lunch)] == Placement(idea: pie.id, fromEarlier: true))
        #expect(board.placements[key(0, .lunch)] == nil)
        // The five-portion batch for two: cooked Tuesday, eaten Wednesday, and the spare one is Thursday's lunch.
        #expect(board.placements[key(1, .dinner)] == Placement(idea: chilli.id, fromEarlier: false))
        #expect(board.placements[key(2, .dinner)] == Placement(idea: chilli.id, fromEarlier: true))
        #expect(board.placements[key(3, .lunch)] == Placement(idea: chilli.id, fromEarlier: true))
        // A wrap has nothing earlier to come from, so it's made fresh.
        #expect(board.placements[key(2, .lunch)] == Placement(idea: wrap.id, fromEarlier: false))
    }

    // MARK: Saving

    @Test func spareBatchPortionsGoOnLunches() {
        let chilli = idea("Chilli", prep: true, portions: 6)
        var board = PlanBoard()
        board.place(chilli, on: key(0, .dinner))
        board.place(chilli, on: key(1, .dinner))
        #expect(board.portionsLeft(chilli, household: 2) == 2)
        board.fillRest(chilli, into: [key(0, .lunch), key(1, .lunch), key(2, .lunch), key(3, .lunch)], household: 2)
        // Not the lunch before it's made; then one portion each while they last.
        #expect(board.placements[key(0, .lunch)] == nil)
        #expect(board.placements[key(1, .lunch)] == Placement(idea: chilli.id, fromEarlier: true))
        #expect(board.placements[key(2, .lunch)] == Placement(idea: chilli.id, fromEarlier: true))
        #expect(board.placements[key(3, .lunch)] == nil)
        #expect(board.portionsLeft(chilli, household: 2) == 0)
    }

    @Test func movingSwapsAndKeepsABatchTogether() {
        let chilli = idea("Chilli", prep: true, portions: 4)
        let pie = idea("Pie")
        var board = PlanBoard()
        board.place(chilli, on: key(0, .dinner))
        board.place(chilli, on: key(1, .dinner))
        board.place(pie, on: key(3, .dinner))
        board.move(from: key(1, .dinner), to: key(3, .dinner))
        #expect(board.placements[key(3, .dinner)] == Placement(idea: chilli.id, fromEarlier: true))
        #expect(board.placements[key(1, .dinner)] == Placement(idea: pie.id, fromEarlier: false))
        // Moving the cook after its portions: the first one left is where it's made.
        board.move(from: key(0, .dinner), to: key(2, .dinner))
        #expect(board.placements[key(2, .dinner)] == Placement(idea: chilli.id, fromEarlier: false))
        #expect(board.placements[key(3, .dinner)] == Placement(idea: chilli.id, fromEarlier: true))
    }

    @Test func savingCooksOnceAndPlansTheRestAsLeftovers() async {
        let store = HouseholdStore(kind: .inMemory)
        let defaults = UserDefaults(suiteName: "PlanFlowSaveTests")!
        let model = PlanFlowModel(service: FixturePlanIdeasService(delay: .zero), defaults: defaults)
        model.setup.servings = 2
        model.addOwn(full("Chilli"), slot: .dinner)
        model.setPrep(model.ideas[0].id, portions: 6)
        // The shopping list covers the days ahead, so this plan starts today.
        let today = calendar.startOfDay(for: .now)
        for offset in 0..<3 {
            model.place(model.ideas[0].id, on: DraftKey(day: calendar.date(byAdding: .day, value: offset, to: today)!, slot: .dinner))
        }
        let count = await model.save(store: store, pantry: [], fullRecipe: { recipe, _ in recipe })
        #expect(count != nil)
        let saved = store.plan.filter { $0.day >= today }.sorted { $0.day < $1.day }
        #expect(saved.count == 3)
        // Meal prep: the batch is in Prep & bake, made today for all 6 portions, and every meal is a portion of it.
        let batch = store.batches.first { $0.title == "Chilli" }
        #expect(batch?.day == today && batch?.location == .fridge)
        #expect(batch?.recipe?.servings == 6)
        #expect(batch?.recipe?.ingredients.first?.quantity == 1500)
        #expect(saved.allSatisfy { $0.recipe.map(Leftovers.isLeftover) == true })
        #expect(saved[0].title == "From the fridge: Chilli" && saved[0].recipe?.servings == 2)
        #expect(store.shopping.contains { $0.name.localizedCaseInsensitiveContains("mince") })
    }
}
