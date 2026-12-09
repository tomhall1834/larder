import Foundation
import Testing
@testable import Larder

/// LARD-83: the week planned in one call, with a real shop, light lunches and leftovers.
@MainActor
@Suite struct WholeWeekTests {
    private var week: [Date] { WeekPlan.days() }
    private func key(_ day: Int, _ slot: MealSlot) -> DraftKey { DraftKey(day: week[day], slot: slot) }

    private func full(_ title: String, minutes: Int = 30, types: [MealType] = [.dinner]) -> Recipe {
        Recipe(title: title, minutes: minutes, servings: 2,
               ingredients: [Ingredient(name: title + " base", quantity: 200, unit: "g")], method: ["Cook it."], mealTypes: types)
    }

    private func cooked(_ recipe: Recipe, daysAgo: Int) -> PlanEntry {
        let date = Calendar.current.date(byAdding: .day, value: -daysAgo, to: week[0])!
        return PlanEntry(day: date, recipe: recipe, cookedAt: date)
    }

    private func settle(_ model: WeekDraftModel) async {
        for _ in 0..<400 where model.isDrafting { try? await Task.sleep(for: .milliseconds(5)) }
    }

    /// Two dinners; day 2's lunch is day 1's leftovers; a lunch repeated; leftovers arrive first.
    struct Scripted: MealIdeasService {
        func ideas(for request: IdeasRequest,
                   onIdea: @escaping @Sendable (Recipe) async -> Void) async throws(MealIdeasError) -> IdeasParseResult {
            IdeasParseResult(ideas: [], skipped: 0)
        }

        func week(for request: WeekPlanRequest,
                  onMeal: @escaping @Sendable (PlannedMeal) async -> Void) async throws(MealIdeasError) {
            let keys = request.meals.map(\.key).sorted()
            let dinners = keys.filter { $0.slot == .dinner }, lunches = keys.filter { $0.slot == .lunch }
            await onMeal(.leftovers(lunches[1], of: dinners[0]))
            await onMeal(.same(lunches[2], as: lunches[0]))
            for (index, dinner) in dinners.enumerated() {
                await onMeal(.meal(Recipe(title: "Dinner \(index)", minutes: 40, ingredients: [], method: [],
                                          toBuy: ["Spinach"], mealTypes: [.dinner]), slot: .dinner, key: dinner))
            }
            // A dinner offered as a lunch is refused.
            await onMeal(.meal(Recipe(title: "Slow stew", minutes: 120, ingredients: [], method: [],
                                      mealTypes: [.lunch]), slot: .lunch, key: lunches[0]))
            await onMeal(.meal(Recipe(title: "Cheese toastie", minutes: 10, ingredients: [], method: [],
                                      toBuy: ["Bread"], mealTypes: [.lunch]), slot: .lunch, key: lunches[0]))
        }
    }

    private func drafted() async -> WeekDraftModel {
        let model = WeekDraftModel(service: Scripted(), defaults: UserDefaults(suiteName: "WholeWeekTests-\(UUID().uuidString)")!)
        model.options.slots = [.lunch, .dinner]
        model.options.skipped = []
        model.start(week: Array(week.prefix(3)), plan: [], pantry: [], savedIdeas: [])
        await settle(model)
        return model
    }

    private func meal(_ model: WeekDraftModel, _ key: DraftKey) -> DraftDay? { model.days.first { $0.id == key } }

    @Test func leftoversAndRepeatsAreLinkedWhateverOrderTheyArrive() async {
        let model = await drafted()
        #expect(meal(model, key(0, .lunch))?.recipe?.title == "Cheese toastie")
        #expect(meal(model, key(1, .lunch))?.recipe?.title == "Leftovers: Dinner 0")
        #expect(meal(model, key(1, .lunch))?.reason == .leftovers)
        #expect(meal(model, key(2, .lunch))?.reason == .again)
        #expect(model.isCookedDouble(key(0, .dinner)))
        #expect(model.shop.items == ["bread", "spinach"])
        #expect(model.shop.shared == ["spinach"])
        #expect(model.message == nil)
    }

    @Test func leftoversFollowTheirDinner() async {
        let model = await drafted()
        model.choose(full("Fish pie"), reason: .yourPick, for: key(0, .dinner))
        #expect(meal(model, key(1, .lunch))?.recipe?.title == "Leftovers: Fish pie")
        model.remove(key(0, .dinner))
        #expect(meal(model, key(1, .lunch))?.recipe == nil)
        #expect(meal(model, key(1, .lunch))?.leftoverOf == nil)
    }

    @Test func acceptCooksTheDinnerDoubleAndFetchesARepeatOnce() async throws {
        let model = await drafted()
        let store = HouseholdStore(kind: .inMemory)
        var asked: [(String, Int)] = []
        let count = await model.accept(store: store) { outline, _ throws(MealIdeasError) in
            asked.append((outline.title, outline.servings))
            var recipe = outline
            recipe.ingredients = [Ingredient(name: outline.title + " base", quantity: Double(outline.servings) * 100, unit: "g")]
            recipe.method = ["Cook it."]
            return recipe
        }
        #expect(count != nil)
        #expect(asked.filter { $0.0 == "Cheese toastie" }.count == 1)
        #expect(asked.first { $0.0 == "Dinner 0" }?.1 == 4)
        #expect(asked.first { $0.0 == "Dinner 1" }?.1 == 2)
        #expect(store.plan.count == 6)
        // Two toasties' worth, each lunch for one (Tommy, 09/12), and nothing to buy for the leftovers.
        #expect(store.shopping.first { $0.name == "Cheese toastie base" }?.quantity == 200)
        #expect(!store.shopping.contains { $0.name.hasPrefix("Leftover") })
    }

    @Test func aFewFavouritesThenClaude() {
        let favourites = (0..<6).map { full("Meal \($0)") }
        let filled = WeekDrafter.fill((0..<7).map { DraftDay(day: week[$0]) }, favourites: favourites, pantry: [], exclude: [])
        #expect(filled.filter { $0.recipe != nil }.count == WeekDrafter.maxFavourites)
    }

    @Test func lunchesAreQuick() {
        #expect(!WeekDrafter.suits(full("Beef stew", minutes: 90, types: [.lunch, .dinner]), .lunch))
        #expect(WeekDrafter.suits(full("Leek soup", minutes: 20, types: [.lunch]), .lunch))
        // No time and nothing in the title to say lunch.
        #expect(!WeekDrafter.suits(Recipe(title: "Chicken curry", ingredients: [], method: []), .lunch))
    }

    @Test func leftoversOnlyComeFromTheNightBefore() {
        var days = [DraftDay(day: week[0]), DraftDay(day: week[2], slot: .lunch)]
        days[0].recipe = full("Chilli")
        #expect(!Leftovers.canFollow(lunch: key(2, .lunch), dinner: key(0, .dinner), in: days))
        #expect(Leftovers.canFollow(lunch: key(1, .lunch), dinner: key(0, .dinner), in: days))
    }

    @Test func leftoversAreNeverAFavourite() {
        let leftovers = Leftovers.recipe(of: full("Chilli"), servings: 2)
        #expect(WeekDrafter.favourites(from: [cooked(leftovers, daysAgo: 9)]).isEmpty)
    }

    @Test func theRequestListsTheWeekAndTheReplyIsChecked() {
        let meals = [WeekPlanRequest.Meal(key: key(0, .dinner), chosen: "Pie", buys: ["pastry"]),
                     WeekPlanRequest.Meal(key: key(1, .lunch)), WeekPlanRequest.Meal(key: key(1, .dinner))]
        let request = WeekPlanRequest(pantry: [], meals: meals)
        let message = WeekPlanPrompt.userMessage(request, pantryText: "")
        #expect(message.contains("dinner: already chosen: Pie (buying: pastry)"))
        #expect(message.contains("m2: "))

        let reply = """
        {"ideas":[
          {"id":"m3","same_as":null,"leftovers_of":null,"title":"Dal","pitch":"x","minutes":30,"kcal_per_serving":500,"uses":[],"buy":["lentils"],"meal_types":["dinner"]},
          {"id":"m2","same_as":null,"leftovers_of":"m1","title":"Pie","pitch":"x","minutes":5,"kcal_per_serving":null,"uses":[],"buy":[],"meal_types":["lunch"]},
          {"id":"m1","same_as":null,"leftovers_of":null,"title":"Already chosen","pitch":"x","minutes":5,"kcal_per_serving":null,"uses":[],"buy":[],"meal_types":["dinner"]},
          {"id":"m9","same_as":null,"leftovers_of":null,"title":"Unknown","pitch":"x","minutes":5,"kcal_per_serving":null,"uses":[],"buy":[],"meal_types":["dinner"]}
        ]}
        """
        var reader = WeekPlanReader(mealIDs: WeekPlanPrompt.ids(meals), gaps: Set(request.gaps), pantryIDs: [:], servings: 2)
        let read = reader.read(reply)
        #expect(read.count == 2)
        guard read.count == 2, case .meal(let dal, .dinner, key(1, .dinner)) = read[0],
              case .leftovers(let lunch, let dinner) = read[1] else { Issue.record("Unexpected: \(read)"); return }
        #expect(dal.toBuy == ["lentils"])
        #expect(lunch == key(1, .lunch) && dinner == key(0, .dinner))
        #expect(reader.read(reply).isEmpty)
    }

    @Test func thePromptAndSchemaAreBundled() {
        #expect(Prompts.text("week-plan") != nil)
        #expect(Prompts.data("week-plan.schema", ext: "json") != nil)
    }
}
