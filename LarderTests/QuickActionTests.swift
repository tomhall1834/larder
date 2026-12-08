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
