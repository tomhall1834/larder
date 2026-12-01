import Foundation
import HealthKit
import WorkoutKit

/// Turns a session into a WorkoutKit plan. On iPhone, Apple's preview sheet sends it to the Watch's
/// Workout app; on the Watch, Larder opens it in the Workout app (docs/decisions.md, sections 7 and 9).
enum WatchWorkout {
    /// nil for rest days and Fitness+ sessions (those start in the Fitness app).
    static func plan(for kind: SessionKind, exercises: [Exercise]) -> WorkoutPlan? {
        switch kind {
        case .rest, .hiit:
            return nil
        case .walk:
            return WorkoutPlan(.goal(SingleGoalWorkout(activity: .walking, location: .outdoor,
                                                       goal: .time(Double(kind.minutes), .minutes))))
        case .longCardio:
            return WorkoutPlan(.goal(SingleGoalWorkout(activity: .walking, location: .outdoor,
                                                       goal: .time(Double(kind.minutes), .minutes))))
        case .strengthA, .strengthB:
            return WorkoutPlan(.custom(strength(kind, exercises: exercises)))
        }
    }

    /// One block per exercise: a work step (open for reps, timed for holds), then a minute's rest,
    /// repeated for each set. Five-minute warm-up and cool-down.
    static func strength(_ kind: SessionKind, exercises: [Exercise]) -> CustomWorkout {
        let blocks = exercises.map { exercise in
            let goal: WorkoutGoal = exercise.seconds.map { .time(Double($0), .seconds) } ?? .open
            let name = exercise.reps.map { "\(exercise.name) × \($0)\(exercise.eachSide ? " each" : "")" } ?? exercise.name
            return IntervalBlock(steps: [
                IntervalStep(.work, step: WorkoutStep(goal: goal, displayName: name)),
                IntervalStep(.recovery, step: WorkoutStep(goal: .time(Double(SessionContent.restBetweenSets), .seconds),
                                                          displayName: "Rest")),
            ], iterations: exercise.sets)
        }
        return CustomWorkout(activity: .traditionalStrengthTraining, location: .indoor, displayName: kind.shortTitle,
                             warmup: WorkoutStep(goal: .time(5, .minutes), displayName: "Warm up"),
                             blocks: blocks,
                             cooldown: WorkoutStep(goal: .time(5, .minutes), displayName: "Cool down"))
    }
}
