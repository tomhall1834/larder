import Foundation
import Testing
@testable import Larder

/// LARD-77: the screen stays on while a recipe is open.
@MainActor
@Suite struct ScreenAwakeTests {
    final class Switch { var states: [Bool] = []; var on: Bool { states.last ?? false } }

    private func make(limit: Duration = .seconds(60)) -> (ScreenAwake, Switch) {
        let sw = Switch()
        return (ScreenAwake(limit: limit) { sw.states.append($0) }, sw)
    }

    @Test func onWhileTheRecipeIsOpen() {
        let (awake, sw) = make()
        #expect(!sw.on)
        awake.recipeAppeared()
        #expect(awake.isOn && sw.on)
        awake.recipeDisappeared()
        #expect(!awake.isOn && !sw.on)
    }

    @Test func offInTheBackgroundAndBackOnReturn() {
        let (awake, sw) = make()
        awake.recipeAppeared()
        awake.appActive(false)
        #expect(!sw.on)
        awake.appActive(true)
        #expect(sw.on)
    }

    @Test func theSunTurnsItOffAndItStaysOff() {
        let (awake, sw) = make()
        awake.recipeAppeared()
        awake.toggle()
        #expect(!sw.on)
        // Coming back from the background doesn't override the person's choice.
        awake.appActive(false)
        awake.appActive(true)
        #expect(!sw.on)
        awake.toggle()
        #expect(sw.on)
        // Opening the recipe again starts fresh.
        awake.toggle()
        awake.recipeDisappeared()
        awake.recipeAppeared()
        #expect(sw.on)
    }

    @Test func offAfterTheTimeLimit() async {
        let (awake, sw) = make(limit: .milliseconds(30))
        awake.recipeAppeared()
        #expect(sw.on)
        for _ in 0..<100 where sw.on { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(!sw.on)
        #expect(!awake.isOn)
        // Foregrounding again doesn't restart it; the sun does.
        awake.appActive(false)
        awake.appActive(true)
        #expect(!sw.on)
        awake.toggle()
        #expect(sw.on)
    }

    @Test func noRepeatedSwitching() {
        let (awake, sw) = make()
        awake.recipeAppeared()
        awake.recipeAppeared()
        awake.appActive(true)
        #expect(sw.states == [true])
    }

    @Test func aSecondRecipeKeepsItOnWhenTheFirstCloses() {
        let sw = Switch()
        let hold = IdleTimerHold { sw.states.append($0) }
        let first = UUID(), second = UUID()
        hold.set(true, for: first)
        hold.set(true, for: second)   // pushed on top, appears before the first disappears
        hold.set(false, for: first)
        #expect(sw.on)
        hold.set(false, for: second)
        #expect(!sw.on)
        #expect(sw.states == [true, false])
    }
}
