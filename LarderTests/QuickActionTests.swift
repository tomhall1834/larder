import Testing
@testable import Larder

/// LARD-135/137: the bar above the tab bar hands each action to the screen that handles it, once,
/// even when that screen is built after the tap (a tab opened for the first time).
@MainActor
@Suite struct QuickActionTests {
    @Test func aScreenTakesOnlyItsOwnActionsOnce() {
        let quick = QuickActions()
        quick.send(.water)
        #expect(quick.take([.planWeek, .batch]) == nil)
        #expect(quick.take([.logFood, .snack, .water]) == .water)
        #expect(quick.take([.water]) == nil)
    }

    @Test func aLaterActionReplacesAnUntakenOne() {
        let quick = QuickActions()
        quick.send(.scan)
        quick.send(.editGoal)
        #expect(quick.take([.scan]) == nil)
        #expect(quick.take([.editGoal]) == .editGoal)
    }

    @Test func everyBarActionHasWords() {
        let all: [QuickAction] = [.logFood, .snack, .water, .planWeek, .batch, .scan, .addItem, .cook,
                                  .sendToReminders, .addToList, .startSession, .rebuild, .editGoal]
        for action in all {
            #expect(!action.title.isEmpty)
            #expect(!action.hint.isEmpty)
        }
        #expect(ScanMode.allCases.map(\.title) == ["Shelf", "Barcode", "Meal"])
    }
}

/// LARD-138: each meal card on Today offers one thing.
@Suite struct MealCardActionTests {
    private func entry(_ slot: MealSlot, outline: Bool = false, cooked: Bool = false) -> PlanEntry {
        var recipe = Recipe.samples[0]
        if outline { recipe.ingredients = []; recipe.method = [] }
        var entry = PlanEntry(day: .now, slot: slot, recipe: recipe)
        if cooked { entry.cookedAt = .now }
        return entry
    }

    @Test func loggedWinsOverEverything() {
        #expect(MealCardAction.choose(slot: .dinner, entry: entry(.dinner), loggedCount: 1) == .logged)
    }

    @Test func aPlannedMealOpensTheSheetUntilTheLarderIsUpdated() {
        #expect(MealCardAction.choose(slot: .dinner, entry: entry(.dinner), loggedCount: 0) == .cookedIt)
        #expect(MealCardAction.choose(slot: .lunch, entry: entry(.lunch), loggedCount: 0) == .cookedIt)
        // Cooked but not logged (they turned calories off in the sheet): Log it.
        #expect(MealCardAction.choose(slot: .dinner, entry: entry(.dinner, cooked: true), loggedCount: 0) == .logIt)
    }

    @Test func nothingPlannedOpensLogFood() {
        #expect(MealCardAction.choose(slot: .breakfast, entry: nil, loggedCount: 0) == .log)
    }
}
