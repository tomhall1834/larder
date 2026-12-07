import Testing
@testable import Larder

@Suite struct WelcomeTests {
    @Test func newPhoneSeesTheWelcome() {
        #expect(Welcome.shouldShow(done: false, hasPantry: false, hasGoal: false, forced: false))
    }

    @Test func setUpPhoneDoesNot() {
        #expect(!Welcome.shouldShow(done: false, hasPantry: true, hasGoal: false, forced: false))
        #expect(!Welcome.shouldShow(done: false, hasPantry: false, hasGoal: true, forced: false))
        #expect(!Welcome.shouldShow(done: true, hasPantry: false, hasGoal: false, forced: false))
    }

    @Test func forcedAlwaysShows() {
        #expect(Welcome.shouldShow(done: true, hasPantry: true, hasGoal: true, forced: true))
    }

    @Test func fourSteps() {
        #expect(Welcome.Step.allCases.count == 4)
    }
}
