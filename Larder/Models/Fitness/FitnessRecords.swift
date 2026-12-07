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
    /// Days they can train, Monday = 0 to Sunday = 6, as "0123456" (LARD-92).
    var trainingDays: String = "0123456"
    var includesHIIT: Bool = true
    /// What they're working towards and what they can use, in their words (LARD-93).
    var goal: String = ""
    var kit: String = ""

    init(startDate: Date = .now, sessionsPerWeek: Int = TrainingPlanner.defaultSessions) {
        createdAt = .now
        self.startDate = startDate
        self.sessionsPerWeek = sessionsPerWeek
    }

    convenience init(startDate: Date, preferences: TrainingPreferences) {
        self.init(startDate: startDate, sessionsPerWeek: preferences.sessions)
        trainingDays = preferences.daysText
        includesHIIT = preferences.includesHIIT
        goal = preferences.goal
        kit = preferences.kit
    }

    var preferences: TrainingPreferences {
        TrainingPreferences(sessions: sessionsPerWeek, days: TrainingPreferences.days(from: trainingDays),
                            includesHIIT: includesHIIT, goal: goal, kit: kit)
    }
}

/// A day's session the person chose themselves, instead of the plan's (LARD-92). The newest for a
/// day wins; "back to the plan" deletes them.
@Model
final class SessionChange {
    /// Start of the day.
    var day: Date = Date.now
    var kindRaw: String = SessionKind.rest.rawValue
    var changedAt: Date = Date.now
    /// A session Claude wrote, as JSON (LARD-93). Empty for the standard sessions.
    var customJSON: String = ""

    init(day: Date, kind: SessionKind, custom: CustomSession? = nil, calendar: Calendar = TrainingPlanner.calendar) {
        self.day = calendar.startOfDay(for: day)
        kindRaw = kind.rawValue
        changedAt = .now
        customJSON = custom?.json ?? ""
    }

    var kind: SessionKind? { SessionKind(rawValue: kindRaw) }
    var custom: CustomSession? { CustomSession.from(json: customJSON) }
}

extension TrainingSetup {
    /// The setup from every plan record (each one's settings apply from the day it was saved) and
    /// the person's changes.
    init(plans: [FitnessPlanRecord], changes: [SessionChange], calendar: Calendar = TrainingPlanner.calendar) {
        var map: [Date: SessionKind] = [:]
        var customs: [Date: CustomSession] = [:]
        for change in changes.sorted(by: { $0.changedAt < $1.changedAt }) {
            guard let kind = change.kind else { continue }
            map[change.day] = kind
            customs[change.day] = change.custom
        }
        // Several saves on one day: the newest wins.
        var byDay: [Date: (at: Date, preferences: TrainingPreferences)] = [:]
        for plan in plans {
            let day = calendar.startOfDay(for: plan.createdAt)
            if byDay[day].map({ $0.at <= plan.createdAt }) ?? true { byDay[day] = (plan.createdAt, plan.preferences) }
        }
        self.init(history: byDay.map { Era(from: $0.key, preferences: $0.value.preferences) }, changes: map, customs: customs)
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
