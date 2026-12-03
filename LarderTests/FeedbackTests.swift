import Foundation
import Testing
@testable import Larder

/// LARD-81: which haptic and sound each moment gets, and the Sounds switch.
@MainActor
@Suite struct FeedbackTests {
    private func feedback() -> (Feedback, UserDefaults) {
        let defaults = UserDefaults(suiteName: "FeedbackTests-\(UUID().uuidString)")!
        return (Feedback(defaults: defaults), defaults)
    }

    @Test func soundsAreOnByDefault() {
        let (feedback, _) = feedback()
        #expect(feedback.soundsOn)
        #expect(feedback.plan(.tick).sound == "tick")
        #expect(feedback.plan(.cooked).sound == "cooked")
        #expect(feedback.plan(.timerDone).sound == "chime")
    }

    @Test func soundsSwitchOffKeepsHaptics() {
        let (feedback, defaults) = feedback()
        defaults.set(false, forKey: Feedback.soundsKey)
        for event in FeedbackEvent.allCases {
            #expect(feedback.plan(event).sound == nil)
            #expect(feedback.plan(event).haptic == event.haptic)
        }
    }

    @Test func movesAndErrorsAreSilent() {
        #expect(FeedbackEvent.move.sound == nil)
        #expect(FeedbackEvent.error.sound == nil)
        #expect(FeedbackEvent.error.haptic == .error)
        #expect(FeedbackEvent.cooked.haptic == .success)
    }

    @Test func everySoundIsBundled() {
        let names = Set(FeedbackEvent.allCases.compactMap(\.sound))
        for name in names {
            #expect(Bundle.main.url(forResource: name, withExtension: "wav") != nil, "\(name).wav missing")
        }
    }
}
