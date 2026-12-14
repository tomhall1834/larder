import Foundation
import Testing
@testable import Larder

struct RecipeMatchingTests {
    let chicken = PantryItem(name: "Chicken thighs", location: .fridge, quantity: 6)
    let cream = PantryItem(name: "Double cream", location: .fridge, quantity: 300, unit: .ml)
    let leeks = PantryItem(name: "Leeks", location: .fridge, quantity: 2)

    @Test func pantryIDWinsWhenTheItemStillExists() {
        let ingredient = Ingredient(name: "Something else", quantity: 1, pantryID: chicken.id)
        #expect(RecipeMatching.status(of: ingredient, in: [chicken]) == .have(chicken))
    }

    @Test func fallsBackToNameWhenTheReferencedItemIsGone() {
        let ingredient = Ingredient(name: "Leek", quantity: 1, pantryID: UUID())
        #expect(RecipeMatching.status(of: ingredient, in: [leeks]) == .have(leeks))
    }

    @Test(arguments: [("Cream", true), ("double cream", true), ("Chicken thigh", true), ("Chicken", true),
                      ("Leeks (trimmed)", true), ("Chicken stock", false), ("Ice cream", false), ("Pastry", false)])
    func matchesByName(_ name: String, matches: Bool) {
        let found = RecipeMatching.match(Ingredient(name: name), in: [chicken, cream, leeks])
        #expect((found != nil) == matches)
    }

    @Test func picksTheItemToUseFirstWhenSeveralMatch() {
        let now = Date.now
        let old = PantryItem(name: "Milk", location: .fridge, useBy: now + 86_400)
        let new = PantryItem(name: "Milk", location: .fridge, useBy: now + 6 * 86_400)
        #expect(RecipeMatching.match(Ingredient(name: "Milk"), in: [new, old]) == old)
    }

    @Test func staplesAreNeverToBuy() {
        let salt = Ingredient(name: "Salt", isStaple: true)
        #expect(RecipeMatching.status(of: salt, in: []) == .staple)
    }

    @Test func usesAndNeedLines() {
        let recipe = Recipe.samples[0]
        let pantry = [chicken, cream, leeks]
        #expect(RecipeMatching.usesLine(recipe.ingredients, in: pantry) == "Uses: chicken thighs, leeks, double cream")
        #expect(RecipeMatching.needLine(recipe.ingredients, in: pantry) == "Buy: mushrooms, butter, puff pastry")
        #expect(RecipeMatching.needLine([Ingredient(name: "Leeks", quantity: 2)], in: pantry) == "Nothing to buy")
        #expect(RecipeMatching.usesLine([Ingredient(name: "Saffron")], in: pantry) == nil)
    }

    @Test func scalesServingsAndRoundsSensibly() {
        let recipe = Recipe(title: "Test", servings: 2, ingredients: [
            Ingredient(name: "Eggs", quantity: 3, unit: "count"),
            Ingredient(name: "Flour", quantity: 125, unit: "g"),
            Ingredient(name: "Oil", quantity: 1, unit: "tbsp"),
            Ingredient(name: "Salt", quantity: nil, unit: "pinch"),
            Ingredient(name: "Rice", quantity: 0.3, unit: "kg"),
        ], method: ["Mix."])
        #expect(recipe.ingredients(forServings: 2) == recipe.ingredients)
        let four = recipe.ingredients(forServings: 4).map(\.quantity)
        #expect(four == [6, 250, 2, nil, 0.6])
        let three = recipe.ingredients(forServings: 3).map(\.quantity)
        #expect(three == [4.5, 190, 1.5, nil, 0.45])
        let one = recipe.ingredients(forServings: 1).map(\.quantity)
        #expect(one == [1.5, 63, 0.5, nil, 0.15])
    }

    @Test func ingredientDisplayText() {
        #expect(Ingredient(name: "Chicken thighs", quantity: 4, unit: "count").displayText == "Chicken thighs, 4")
        #expect(Ingredient(name: "Mushrooms", quantity: 200, unit: "grams").displayText == "Mushrooms, 200 g")
        #expect(Ingredient(name: "Olive oil", quantity: 1, unit: "tbsp").displayText == "Olive oil, 1 tbsp")
        #expect(Ingredient(name: "Tomatoes", quantity: 1, unit: "tin").displayText == "Tomatoes, 1 pack")
        #expect(Ingredient(name: "Salt", quantity: nil).displayText == "Salt")
        #expect(Ingredient(name: "Puff pastry", quantity: 1.5, unit: "sheet").displayText == "Puff pastry, 1.5 sheets")
        #expect(Ingredient(name: "Garlic", quantity: 2, unit: "clove").displayText == "Garlic, 2 cloves")
        #expect(Ingredient(name: "Salt", quantity: 2, unit: "pinch").displayText == "Salt, 2 pinches")
        #expect(Ingredient(name: "Oil", quantity: 2, unit: "tbsp").displayText == "Oil, 2 tbsp")
    }
}

struct PantryDeductionTests {
    @Test func convertsWithinADimensionOnly() {
        #expect(PantryUnits.convert(500, from: "g", to: .kg) == 0.5)
        #expect(PantryUnits.convert(1.5, from: "l", to: .ml) == 1500)
        #expect(PantryUnits.convert(25, from: "cl", to: .ml) == 250)
        #expect(PantryUnits.convert(2, from: "items", to: .count) == 2)
        #expect(PantryUnits.convert(200, from: "g", to: .pack) == nil)
        #expect(PantryUnits.convert(1, from: "tbsp", to: .ml) == nil)
        #expect(PantryUnits.convert(100, from: "ml", to: .g) == nil)
    }

    @Test func reducesUsesUpOrLeavesEachItem() {
        let chicken = PantryItem(name: "Chicken thighs", location: .fridge, quantity: 6)
        let leeks = PantryItem(name: "Leeks", location: .fridge, quantity: 2)
        let cream = PantryItem(name: "Double cream", location: .fridge, quantity: 300, unit: .ml)
        let butter = PantryItem(name: "Butter", location: .fridge, quantity: 1, unit: .pack)
        let rice = PantryItem(name: "Rice", location: .cupboard, quantity: 1, unit: .kg)
        let pantry = [chicken, leeks, cream, butter, rice]

        let changes = PantryDeduction.changes(for: [
            Ingredient(name: "Chicken thighs", quantity: 4, unit: "count"),
            Ingredient(name: "Leeks", quantity: 2, unit: "count"),
            Ingredient(name: "Double cream", quantity: 150, unit: "ml"),
            Ingredient(name: "Butter", quantity: 20, unit: "g"),
            Ingredient(name: "Rice", quantity: 300, unit: "g"),
            Ingredient(name: "Puff pastry", quantity: 1, unit: "sheet"),
            Ingredient(name: "Salt", isStaple: true),
        ], pantry: pantry)

        #expect(changes.map(\.item.name) == ["Chicken thighs", "Leeks", "Double cream", "Butter", "Rice"])
        #expect(changes[0].action == .reduce(to: 2))
        #expect(changes[1].action == .useUp)
        #expect(changes[2].action == .reduce(to: 150))
        #expect(changes[3].action == .keep)
        #expect(changes[3].needsCheck)
        #expect(changes[3].usedText == "20 g")
        #expect(changes[4].action == .reduce(to: 0.7))
        #expect(changes.allSatisfy { $0.suggested == $0.action })
    }

    @Test func addsUpSeveralLinesForTheSameItem() {
        let butter = PantryItem(name: "Butter", location: .fridge, quantity: 250, unit: .g)
        let changes = PantryDeduction.changes(for: [
            Ingredient(name: "Butter", quantity: 20, unit: "g"),
            Ingredient(name: "Butter", quantity: 30, unit: "g"),
        ], pantry: [butter])
        #expect(changes.count == 1)
        #expect(changes[0].action == .reduce(to: 200))
        #expect(changes[0].usedText == "20 g + 30 g")
    }

    @Test func usingMoreThanYouHaveUsesItUp() {
        let eggs = PantryItem(name: "Eggs", location: .fridge, quantity: 4)
        let changes = PantryDeduction.changes(for: [Ingredient(name: "Eggs", quantity: 6, unit: "count")], pantry: [eggs])
        #expect(changes[0].action == .useUp)
    }

    @Test func crumbsCountAsUsedUp() {
        let flour = PantryItem(name: "Flour", location: .cupboard, quantity: 252, unit: .g)
        let changes = PantryDeduction.changes(for: [Ingredient(name: "Flour", quantity: 250, unit: "g")], pantry: [flour])
        #expect(changes[0].action == .useUp)
    }

    @Test func toTasteAmountsAreLeftAlone() {
        let pepper = PantryItem(name: "Black pepper", location: .cupboard, quantity: 1, unit: .pack)
        let changes = PantryDeduction.changes(for: [Ingredient(name: "Black pepper", quantity: nil, unit: "pinch")], pantry: [pepper])
        #expect(changes[0].action == .keep)
        #expect(changes[0].usedText == "some")
    }
}

struct WeekPlanTests {
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        return calendar
    }()
    var now: Date { calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 18))! }
    var days: [Date] { WeekPlan.days(from: now, calendar: calendar) }

    func entry(_ index: Int, _ title: String, slot: MealSlot = .dinner) -> PlanEntry {
        PlanEntry(day: days[index], slot: slot, recipe: Recipe(title: title, ingredients: [], method: []))
    }

    @Test func weekStartsTodayAtMidnight() {
        #expect(days.count == 7)
        #expect(days.first == calendar.startOfDay(for: now))
        #expect(calendar.component(.day, from: days.last!) == 6)
    }

    @Test func rowsPutEachEntryOnItsDayAndSlot() {
        let entries = [entry(0, "Pie"), entry(2, "Chilli"), entry(2, "Soup", slot: .lunch)]
        let rows = WeekPlan.rows(entries, slot: .dinner, days: days, calendar: calendar)
        #expect(rows.map { $0?.title } == ["Pie", nil, "Chilli", nil, nil, nil, nil])
        #expect(WeekPlan.firstEmptyDay(entries, slot: .dinner, days: days, calendar: calendar) == days[1])
    }

    @Test func draggingAMealOntoAnEmptyDayMovesOnlyIt() {
        let pie = entry(0, "Pie")
        let rows = WeekPlan.rows([pie], slot: .dinner, days: days, calendar: calendar)
        // Drag Monday's pie below Wednesday's row (SwiftUI offset 3 = before index 3).
        let moves = WeekPlan.move(rows, days: days, fromOffsets: [0], toOffset: 3)
        #expect(moves.count == 1)
        #expect(moves[0].id == pie.id)
        #expect(moves[0].day == days[2])
    }

    @Test func draggingShiftsTheMealsInBetween() {
        let pie = entry(0, "Pie"), frittata = entry(1, "Frittata"), chilli = entry(2, "Chilli")
        let rows = WeekPlan.rows([pie, frittata, chilli], slot: .dinner, days: days, calendar: calendar)
        // Chilli to the top.
        let moves = WeekPlan.move(rows, days: days, fromOffsets: [2], toOffset: 0)
        let byID = Dictionary(uniqueKeysWithValues: moves.map { ($0.id, $0.day) })
        #expect(byID[chilli.id] == days[0])
        #expect(byID[pie.id] == days[1])
        #expect(byID[frittata.id] == days[2])
    }

    @Test func moveToSwapsWithWhateverIsThere() {
        let pie = entry(0, "Pie"), chilli = entry(3, "Chilli")
        let rows = WeekPlan.rows([pie, chilli], slot: .dinner, days: days, calendar: calendar)
        let swap = WeekPlan.moveTo(pie, day: days[3], rows: rows, days: days, calendar: calendar)
        #expect(swap.map(\.id) == [pie.id, chilli.id])
        #expect(swap.map(\.day) == [days[3], days[0]])
        let toEmpty = WeekPlan.moveTo(pie, day: days[5], rows: rows, days: days, calendar: calendar)
        #expect(toEmpty.map(\.id) == [pie.id])
        #expect(WeekPlan.moveTo(pie, day: days[0], rows: rows, days: days, calendar: calendar).isEmpty)
    }

    @Test func droppingInPlaceChangesNothing() {
        let rows = WeekPlan.rows([entry(0, "Pie")], slot: .dinner, days: days, calendar: calendar)
        #expect(WeekPlan.move(rows, days: days, fromOffsets: [0], toOffset: 1).isEmpty)
    }
}

@MainActor
struct PlanStoreTests {
    @Test func planningReplacesTheDayAndRemovingTidiesTheRecipe() throws {
        let store = HouseholdStore(kind: .inMemory)
        let day = Calendar.current.startOfDay(for: .now)
        try store.addToPlan(Recipe.samples[0], on: day)
        try store.addToPlan(Recipe.samples[1], on: day)
        #expect(store.plan.count == 1)
        #expect(store.plan[0].recipe?.title == Recipe.samples[1].title)
        #expect(store.plan[0].recipe?.ingredients == Recipe.samples[1].ingredients)
        #expect(store.plan[0].recipe?.method == Recipe.samples[1].method)

        try store.skip(day: day)
        #expect(store.plan.count == 1)
        #expect(store.plan[0].recipe == nil)
        #expect(store.plan[0].title == "Out / takeaway")

        try store.removePlanEntry(store.plan[0].id)
        #expect(store.plan.isEmpty)
        #expect(store.householdCount == 1)
    }

    @Test func cookedItUpdatesThePantryAndMarksTheDay() throws {
        let store = HouseholdStore(kind: .inMemory)
        try store.add([
            PantryItem(name: "Chicken thighs", location: .fridge, quantity: 6),
            PantryItem(name: "Leeks", location: .fridge, quantity: 2),
            PantryItem(name: "Butter", location: .fridge, quantity: 1, unit: .pack),
        ])
        let recipe = Recipe.samples[0]
        try store.addToPlan(recipe, on: .now)
        let changes = PantryDeduction.changes(for: recipe.ingredients, pantry: store.pantry)
        try store.cooked(changes: changes, planEntry: store.plan[0].id)

        #expect(store.pantry.first { $0.name == "Chicken thighs" }?.quantity == 2)
        #expect(store.pantry.contains { $0.name == "Leeks" } == false)
        #expect(store.pantry.first { $0.name == "Butter" }?.quantity == 1)
        #expect(store.plan[0].cookedAt != nil)
    }

    @Test func movingEntriesChangesTheirDays() throws {
        let store = HouseholdStore(kind: .inMemory)
        let days = WeekPlan.days()
        try store.addToPlan(Recipe.samples[0], on: days[0])
        let id = store.plan[0].id
        try store.moveEntries([(id, days[3])])
        #expect(store.plan[0].day == days[3])
    }
}

struct DefrostReminderTests {
    let salmon = PantryItem(name: "Salmon fillets", location: .freezer, quantity: 2)
    let chilli = PantryItem(name: "Beef chilli (homemade)", location: .freezer, quantity: 2, unit: .portion)
    let peas = PantryItem(name: "Frozen peas", location: .freezer, quantity: 1, unit: .pack)
    let leeks = PantryItem(name: "Leeks", location: .fridge, quantity: 2)

    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        return calendar
    }

    /// Tuesday 1 December 2026, 10:00.
    var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 10))! }

    func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))!
    }

    /// A homemade meal is eaten in portions: a cooked meal only stands in for a "portion" ingredient.
    func line(_ names: [String], on offset: Int) -> String? {
        let ingredients = names.map { Ingredient(name: $0, quantity: 1, unit: $0.contains("chilli") ? "portion" : "count") }
        return RecipeMatching.defrostLine(ingredients, in: [salmon, chilli, peas, leeks],
                                   cookingOn: day(offset), now: now, calendar: calendar)
    }

    @Test func defrostsTheNightBefore() {
        #expect(line(["Salmon fillets"], on: 2) == "Salmon fillets from the freezer: defrost Wednesday night")
        #expect(line(["Salmon fillets"], on: 6) == "Salmon fillets from the freezer: defrost Sunday night")
    }

    @Test func tomorrowIsTonightAndTodayIsNow() {
        #expect(line(["Salmon"], on: 1) == "Salmon fillets from the freezer: defrost tonight")
        #expect(line(["Salmon"], on: 0) == "Salmon fillets from the freezer: defrost now")
    }

    @Test func listsEveryFreezerItemOnceWithoutBrackets() {
        #expect(line(["Beef chilli", "Salmon fillets", "Salmon"], on: 3)
                == "Beef chilli and salmon fillets from the freezer: defrost Thursday night")
    }

    @Test func noReminderForFridgeItemsOrThingsCookedFromFrozen() {
        #expect(line(["Leeks", "Frozen peas"], on: 2) == nil)
        #expect(line(["Puff pastry"], on: 2) == nil)
        #expect(RecipeMatching.toDefrost([Ingredient(name: "Peas")], in: [peas]).isEmpty)
    }
}
