import Foundation
import SwiftData

/// The person's training plan settings. Private (SwiftData, CloudKit private database);
/// every property is defaulted and there are no unique constraints. The newest record wins.
@Model
final class FitnessPlanRecord {
    var createdAt: Date = Date.now
    /// The plan's week 1 starts the Monday of this date.
    var startDate: Date = Date.now
    var sessionsPerWeek: Int = TrainingPlanner.defaultSessions

    init(startDate: Date = .now, sessionsPerWeek: Int = TrainingPlanner.defaultSessions) {
        createdAt = .now
        self.startDate = startDate
        self.sessionsPerWeek = sessionsPerWeek
    }
}

/// A session ticked by hand ("Mark as done"), for workouts Apple Health didn't record.
@Model
final class SessionMark {
    /// Start of the day the session was planned for.
    var day: Date = Date.now
    var kindRaw: String = SessionKind.strengthA.rawValue
    var markedAt: Date = Date.now

    init(day: Date, kind: SessionKind, calendar: Calendar = TrainingPlanner.calendar) {
        self.day = calendar.startOfDay(for: day)
        kindRaw = kind.rawValue
        markedAt = .now
    }
}

extension GoalRecord {
    /// A new record with the check-in's target, keeping everything else, and the next review in 2 weeks.
    func recalibrated(to targetKcal: Int, now: Date = .now) -> GoalRecord {
        let profile = BodyProfile(weightKg: startWeightKg, heightCm: heightCm, age: age, sex: sex)
        let safe = CalorieTarget.safeTarget(targetKcal, sex: sex)
        let plan = CaloriePlan(maintenanceKcal: maintenanceKcal, targetKcal: safe,
                               floorApplied: safe == CalorieTarget.floor(for: sex),
                               expectedKgPerWeek: Recalibration.plannedKgPerWeek(targetKcal: safe, maintenanceKcal: maintenanceKcal),
                               weeksToGoal: nil, isMaintaining: goalWeightKg >= startWeightKg - 0.1)
        return GoalRecord(profile: profile, goalWeightKg: goalWeightKg, rate: rate, plan: plan, now: now)
    }
}
