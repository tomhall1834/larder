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

    /// Any day, including a session Claude wrote (LARD-93). nil when the Watch can't run it.
    static func plan(for day: PlannedDay, week: Int) -> WorkoutPlan? {
        guard let custom = day.custom else { return plan(for: day.kind, exercises: day.exercises(week: week)) }
        let exercises = day.exercises(week: week)
        switch custom.type {
        case .walk:
            return WorkoutPlan(.goal(SingleGoalWorkout(activity: .walking, location: .outdoor,
                                                       goal: .time(Double(custom.minutes), .minutes))))
        case .strength:
            return WorkoutPlan(.custom(blocks(.traditionalStrengthTraining, name: custom.title, exercises: exercises)))
        case .hiit, .cardio:
            let activity: HKWorkoutActivityType = custom.type == .hiit ? .highIntensityIntervalTraining : .mixedCardio
            guard CustomWorkout.supportsActivity(activity), !exercises.isEmpty else { return nil }
            return WorkoutPlan(.custom(blocks(activity, name: custom.title, exercises: exercises)))
        }
    }

    /// One block per exercise: a work step (open for reps, timed for holds), then a minute's rest,
    /// repeated for each set. Five-minute warm-up and cool-down.
    static func strength(_ kind: SessionKind, exercises: [Exercise]) -> CustomWorkout {
        blocks(.traditionalStrengthTraining, name: kind.shortTitle, exercises: exercises)
    }

    static func blocks(_ activity: HKWorkoutActivityType, name title: String, exercises: [Exercise]) -> CustomWorkout {
        let blocks = exercises.map { exercise in
            let goal: WorkoutGoal = exercise.seconds.map { .time(Double($0), .seconds) } ?? .open
            let name = exercise.reps.map { "\(exercise.name) × \($0)\(exercise.eachSide ? " each" : "")" } ?? exercise.name
            return IntervalBlock(steps: [
                IntervalStep(.work, step: WorkoutStep(goal: goal, displayName: name)),
                IntervalStep(.recovery, step: WorkoutStep(goal: .time(Double(SessionContent.restBetweenSets), .seconds),
                                                          displayName: "Rest")),
            ], iterations: exercise.sets)
        }
        return CustomWorkout(activity: activity, location: .indoor, displayName: String(title.prefix(30)),
                             warmup: WorkoutStep(goal: .time(5, .minutes), displayName: "Warm up"),
                             blocks: blocks,
                             cooldown: WorkoutStep(goal: .time(5, .minutes), displayName: "Cool down"))
    }
}
