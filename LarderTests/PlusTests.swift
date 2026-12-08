import Foundation
import Testing
@testable import Larder

/// Stockfit Plus rules (LARD-142), stubbed until StoreKit: prices, trial length and invite rewards.
@Suite struct PlusTests {
    private let calendar = Calendar(identifier: .gregorian)

    @Test func yearlySavesAThirdOnMonthly() {
        #expect(Plus.yearlyDeal.hasSuffix("a month, save 33%"))
        #expect(Plus.yearlyDeal.contains("3.33"))
    }

    @Test func aFriendCountsAfterThreeDaysOfLogging() {
        #expect(!Plus.Friend(name: "Sam", state: .joined(daysLogged: 2)).counts)
        #expect(Plus.Friend(name: "Anna", state: .joined(daysLogged: 3)).counts)
        #expect(!Plus.Friend(name: "Chris", state: .invited).counts)
    }

    @Test func bonusWeeksStopAtFour() {
        let six = (0..<6).map { Plus.Friend(name: "\($0)", state: .joined(daysLogged: 5)) }
        #expect(Plus.bonusWeeks(six) == 4)
        #expect(Plus.bonusWeeks(PlusStub.sample().friends) == 1)
    }

    @Test func trialIsTwoWeeksPlusEarnedWeeks() {
        let start = calendar.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 9))!
        let end = Plus.trialEnd(start: start, bonusWeeks: 1, calendar: calendar)
        #expect(Plus.daysLeft(until: end, now: start, calendar: calendar) == 21)
        #expect(Plus.daysLeft(until: start, now: end, calendar: calendar) == 0)
    }

    @Test func previewIsOffUnlessAsked() {
        let defaults = UserDefaults(suiteName: "plus-\(UUID().uuidString)")!
        #expect(!Plus.isPreviewOn(defaults: defaults, arguments: []))
        #expect(Plus.isPreviewOn(defaults: defaults, arguments: ["-LarderPlusPreview"]))
        defaults.set(true, forKey: Plus.flagKey)
        #expect(Plus.isPreviewOn(defaults: defaults, arguments: []))
    }
}
