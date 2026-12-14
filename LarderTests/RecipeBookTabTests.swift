import Foundation
import Testing
@testable import Larder

/// The recipe book in the Larder tab (Tommy, 14/12): saving recipes, the filters, and suggestions
/// from what's in stock.
@MainActor
@Suite struct RecipeBookTabTests {
    private let calendar = Calendar(identifier: .gregorian)
    private let now = Date(timeIntervalSinceReferenceDate: 818_000_000)
    private func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))!
    }

    private func recipe(_ title: String, _ names: [String], meals: [MealType] = [.dinner]) -> Recipe {
        Recipe(title: title, minutes: 30, kcalPerServing: 500,
               ingredients: names.map { Ingredient(name: $0, quantity: 1, unit: "count") },
               method: ["Cook it."], mealTypes: meals)
    }

    private let builtIn = Recipe(title: "Leek and potato soup", minutes: 40, kcalPerServing: 350,
                                 ingredients: [Ingredient(name: "Leeks", quantity: 2, unit: "count")],
                                 method: ["Simmer."], mealTypes: [.lunch])

    // MARK: Saving

    @Test func savingAClaudeRecipeAddsACopyMarkedSaved() {
        let added = RecipeBook.toggleSaved(recipe("Chicken traybake", ["Chicken"]), added: [], bundled: [builtIn])
        #expect(added.count == 1)
        #expect(added[0].saved == true)
        #expect(RecipeBook.isSaved("chicken traybake", added: added))
    }

    @Test func savingPutsLeftOutIngredientsBackAndDropsTheRating() {
        var planned = recipe("Chicken traybake", ["Chicken"])
        planned.leftOut = [Ingredient(name: "Peppers", quantity: 2, unit: "count")]
        planned.rating = .up
        let saved = RecipeBook.toggleSaved(planned, added: [], bundled: [])[0]
        #expect(saved.ingredients.map(\.name) == ["Chicken", "Peppers"])
        #expect(saved.leftOut == nil)
        #expect(saved.rating == nil)
    }

    @Test func unsavingAClaudeRecipeKeepsItInTheBook() {
        let saved = RecipeBook.toggleSaved(recipe("Chicken traybake", ["Chicken"]), added: [], bundled: [])
        let unsaved = RecipeBook.toggleSaved(saved[0], added: saved, bundled: [])
        #expect(unsaved.count == 1)
        #expect(unsaved[0].saved == nil)
        #expect(RecipeBook.savedKeys(unsaved).isEmpty)
    }

    @Test func savingABuiltInRecipeAndUnsavingItLeavesNoCopy() {
        let saved = RecipeBook.toggleSaved(builtIn, added: [], bundled: [builtIn])
        #expect(RecipeBook.isSaved(builtIn.title, added: saved))
        #expect(RecipeBook.toggleSaved(builtIn, added: saved, bundled: [builtIn]).isEmpty)
        // The book still lists it once.
        #expect(RecipeBook.recipes(bundled: [builtIn], added: saved, removed: [], plan: []).count == 1)
    }

    @Test func savingARefreshIdeaFillsInTheFullRecipe() {
        var idea = recipe("Chicken traybake", [])
        idea.method = []
        idea.pitch = "Roast chicken and veg"
        #expect(idea.isOutline)
        let full = recipe("Chicken traybake", ["Chicken"])
        let added = RecipeBook.toggleSaved(full, added: [idea], bundled: [])
        #expect(added.count == 1)
        #expect(added[0].saved == true)
        #expect(!added[0].isOutline)
    }

    @Test func trimmingKeepsEverySavedRecipe() {
        var added = (0..<5).map { recipe("Idea \($0)", ["Rice"]) }
        added[0].saved = true
        let kept = RecipeBook.trimmed(added, max: 2)
        #expect(kept.map(\.title) == ["Idea 0", "Idea 3", "Idea 4"])
    }

    // MARK: Filters

    @Test func filtersBySavedAndBuiltIn() {
        let claude = recipe("Chicken traybake", ["Chicken"])
        let book = [builtIn, claude]
        let saved: Set<String> = [RecipeMatching.normalised(claude.title)]
        #expect(RecipeBookFilter.apply(book, search: "", meal: nil, source: .saved, saved: saved, bundled: [builtIn])
            .map(\.title) == ["Chicken traybake"])
        #expect(RecipeBookFilter.apply(book, search: "", meal: nil, source: .builtIn, saved: saved, bundled: [builtIn])
            .map(\.title) == ["Leek and potato soup"])
        #expect(RecipeBookFilter.apply(book, search: "", meal: .lunch, source: .all, saved: saved, bundled: [builtIn])
            .map(\.title) == ["Leek and potato soup"])
    }

    @Test func emptySavedSaysHowToSave() {
        #expect(RecipeBookText.empty(source: .saved, search: "").contains("bookmark"))
        #expect(RecipeBookText.summary(total: 10, added: 2, saved: 3).hasPrefix("10 recipes, 3 saved, 2 added by Refresh"))
    }

    // MARK: Suggested from stock

    @Test func suggestsRecipesThatUseTwoThingsInStockSoonestUseByFirst() {
        let pantry = [
            PantryItem(name: "Chicken thighs", location: .fridge, quantity: 4, useBy: day(5)),
            PantryItem(name: "Peppers", location: .fridge, quantity: 2, useBy: day(5)),
            PantryItem(name: "Spinach", location: .fridge, quantity: 1, useBy: day(1)),
            PantryItem(name: "Eggs", location: .fridge, quantity: 6, useBy: day(10)),
        ]
        let book = [
            recipe("Chicken and peppers", ["Chicken thighs", "Peppers", "Onion"]),
            recipe("Spinach omelette", ["Spinach", "Eggs"], meals: [.breakfast]),
            recipe("Only chicken", ["Chicken thighs", "Rice"]),
        ]
        let found = RecipeBook.suggested(book, pantry: pantry, now: now, calendar: calendar)
        #expect(found.map(\.recipe.title) == ["Spinach omelette", "Chicken and peppers"])
        #expect(found[0].uses == ["spinach", "eggs"])
        #expect(found[0].toBuy == 0)
        #expect(found[1].toBuy == 1)
        #expect(RecipeBookText.suggestionDetail(found[0]).hasPrefix("Nothing to buy"))
        #expect(RecipeBook.suggested(book, pantry: pantry, meal: .dinner, now: now, calendar: calendar)
            .map(\.recipe.title) == ["Chicken and peppers"])
    }

    @Test func staplesDontCountTowardsASuggestion() {
        let pantry = [
            PantryItem(name: "Rice", location: .cupboard, quantity: 1, staple: .have),
            PantryItem(name: "Olive oil", location: .cupboard, quantity: 1, staple: .have),
            PantryItem(name: "Chicken thighs", location: .fridge, quantity: 4),
        ]
        let book = [recipe("Chicken rice", ["Chicken thighs", "Rice", "Olive oil"])]
        #expect(RecipeBook.suggested(book, pantry: pantry, now: now, calendar: calendar).isEmpty)
    }

    // MARK: Leftovers aren't ingredients (Tommy, 14/12)

    @Test func leftoversDontMatchAnIngredient() {
        let soup = PantryItem(name: "Leek & potato soup", location: .fridge, quantity: 2, unit: .portion, useBy: day(1))
        let batch = PantryItem(name: "Chicken curry", location: .freezer, quantity: 4, unit: .portion, source: .batch)
        let leeks = Ingredient(name: "Leeks", quantity: 2, unit: "count")
        let chicken = Ingredient(name: "Chicken", quantity: 400, unit: "g")
        #expect(RecipeMatching.match(leeks, in: [soup, batch]) == nil)
        #expect(RecipeMatching.match(chicken, in: [soup, batch]) == nil)
        // Even when Claude pointed at it.
        var pointed = leeks
        pointed.pantryID = soup.id
        #expect(RecipeMatching.match(pointed, in: [soup]) == nil)
        // A meal eaten from the freezer still finds its portions.
        let portion = Ingredient(name: "Chicken curry", quantity: 2, unit: "portion")
        #expect(RecipeMatching.match(portion, in: [batch])?.id == batch.id)
    }

    @Test func leftoversDontMakeASuggestion() {
        let pantry = [
            PantryItem(name: "Leek & potato soup", location: .fridge, quantity: 2, unit: .portion, useBy: day(1)),
            PantryItem(name: "Leeks", location: .fridge, quantity: 3, useBy: day(4)),
        ]
        let pie = recipe("Chicken and leek pie", ["Chicken thighs", "Leeks", "Potatoes"])
        #expect(RecipeBook.suggested([pie], pantry: pantry, now: now, calendar: calendar).isEmpty)
    }

    @Test func claudeIsNotSentLeftoversAsIngredients() {
        let pantry = [
            PantryItem(name: "Leek & potato soup", location: .fridge, quantity: 2, unit: .portion),
            PantryItem(name: "Leeks", location: .fridge, quantity: 3),
        ]
        let text = IdeasPrompt.pantryList(pantry, now: now, calendar: calendar).text
        #expect(text.contains("Leeks"))
        #expect(!text.contains("soup"))
    }
}
