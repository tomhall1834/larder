import Testing
@testable import Larder

@Suite("Accessibility text")
struct AccessibilityTests {
    let moves: [Exercise.Move] = [.squat, .row, .pushUp, .deadlift, .plank, .lunge, .press, .glute,
                                  .walk, .cycle, .intervals, .stretch]

    @Test func diagramsSayAnimatedOnlyWhenTheyMove() {
        #expect(ExerciseDiagram.description(.squat, animated: true).hasPrefix("Animated diagram: "))
        // Reduce Motion holds the figure still.
        #expect(ExerciseDiagram.description(.squat, animated: false).hasPrefix("Diagram: "))
        // The plank is a hold, so it never moves.
        #expect(ExerciseDiagram.description(.plank, animated: true).hasPrefix("Diagram: "))
    }

    @Test func everyMoveHasItsOwnDescription() {
        let texts = moves.map { ExerciseDiagram.description($0) }
        #expect(Set(texts).count == moves.count)
        #expect(texts.allSatisfy { $0.count > "Animated diagram: ".count })
    }
}
