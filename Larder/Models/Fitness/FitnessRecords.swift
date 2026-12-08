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

/// Another session on a day (LARD-101): a run and some weights, or squash and weights. The plan's
/// own session stays as it is; these sit under it, each with its own "done". Private to this phone.
@Model
final class ExtraSession {
    var id: UUID = UUID()
    /// Start of the day.
    var day: Date = Date.now
    var kindRaw: String = SessionKind.walk.rawValue
    /// A session from the library or Claude, as JSON. Empty for the standard sessions.
    var customJSON: String = ""
    var addedAt: Date = Date.now
    /// Ticked by hand; Apple Health workouts also count (see `ExtraPlan.done`).
    var doneAt: Date? = nil

    init(day: Date, kind: SessionKind, custom: CustomSession? = nil, calendar: Calendar = TrainingPlanner.calendar) {
        id = UUID()
        self.day = calendar.startOfDay(for: day)
        kindRaw = kind.rawValue
        customJSON = custom?.json ?? ""
        addedAt = .now
    }

    var plan: ExtraPlan {
        ExtraPlan(id: id, day: day, kind: SessionKind(rawValue: kindRaw) ?? .walk,
                  custom: CustomSession.from(json: customJSON), addedAt: addedAt, doneAt: doneAt)
    }
}

/// An added session as a plain value. Pure parts, so they're tested.
struct ExtraPlan: Equatable, Identifiable, Sendable {
    var id: UUID
    var day: Date
    var kind: SessionKind
    var custom: CustomSession?
    var addedAt: Date
    var doneAt: Date?

    var planned: PlannedDay { PlannedDay(date: day, kind: kind, custom: custom) }

    /// Which of a day's added sessions are done: ticked by hand, replaced by a Health workout the
    /// person chose (LARD-111), or matched by an Apple Health workout that day that the plan's own
    /// session hasn't already used.
    static func done(_ extras: [ExtraPlan], main: PlannedDay?, workouts: [WorkoutRecord], marked: Set<Date>,
                     decisions: WorkoutDecisions = .init(), calendar: Calendar = TrainingPlanner.calendar) -> Set<UUID> {
        var done = Set<UUID>()
        for (day, group) in Dictionary(grouping: extras, by: { calendar.startOfDay(for: $0.day) }) {
            done.formUnion(match(day: day, extras: group, main: main, workouts: workouts, marked: marked,
                                 decisions: decisions, calendar: calendar).done)
        }
        return done
    }

    /// Apple Health workouts on the day that no session in the plan used (LARD-106): a run or a
    /// game of squash that wasn't planned still shows, and still counts. Ones that look like an open
    /// planned session are left out: they're offered as a replacement instead (`duplicates`).
    static func unplanned(on day: Date, extras: [ExtraPlan], main: PlannedDay?, workouts: [WorkoutRecord],
                          marked: Set<Date>, decisions: WorkoutDecisions = .init(),
                          calendar: Calendar = TrainingPlanner.calendar) -> [WorkoutRecord] {
        let start = calendar.startOfDay(for: day)
        let own = extras.filter { calendar.isDate($0.day, inSameDayAs: start) }
        let result = match(day: start, extras: own, main: main, workouts: workouts, marked: marked,
                           decisions: decisions, calendar: calendar)
        var left = result.left
        // A session ticked by hand was most likely this workout, so it isn't shown twice.
        if let main, marked.contains(start), calendar.isDate(main.date, inSameDayAs: start),
           let used = ExtraPlan.best(in: left, for: main.kind) {
            left.remove(at: used)
        }
        let offered = Set(result.duplicates.map { WorkoutMatch.key($0.workout) })
        return left.filter { !offered.contains(WorkoutMatch.key($0)) }
    }

    /// Workouts that look like a planned session that isn't done (LARD-111): "You had a planned run
    /// today. Replace it with this run?" One per planned session, and none the person has decided on.
    static func duplicates(on day: Date, extras: [ExtraPlan], main: PlannedDay?, workouts: [WorkoutRecord],
                           marked: Set<Date>, decisions: WorkoutDecisions = .init(),
                           calendar: Calendar = TrainingPlanner.calendar) -> [DuplicateSuggestion] {
        let start = calendar.startOfDay(for: day)
        let own = extras.filter { calendar.isDate($0.day, inSameDayAs: start) }
        return match(day: start, extras: own, main: main, workouts: workouts, marked: marked,
                     decisions: decisions, calendar: calendar).duplicates
    }

    /// The workout that counts for a session: the longest that matches (LARD-141), so a 2 minute
    /// accidental start doesn't use up the planned session ahead of the real one.
    static func best(in workouts: [WorkoutRecord], for kind: SessionKind) -> Int? {
        workouts.indices.filter { kind.isMatched(by: workouts[$0]) }
            .max { workouts[$0].minutes < workouts[$1].minutes }
    }

    /// The day's Health workouts that counted for a planned session (LARD-113, LARD-141): every one
    /// not already listed as unplanned or offered as a replacement, so each Health workout shows once.
    static func counted(on day: Date, extras: [ExtraPlan], main: PlannedDay?, workouts: [WorkoutRecord],
                        marked: Set<Date>, decisions: WorkoutDecisions = .init(),
                        calendar: Calendar = TrainingPlanner.calendar) -> [WorkoutRecord] {
        let shown = unplanned(on: day, extras: extras, main: main, workouts: workouts, marked: marked,
                              decisions: decisions, calendar: calendar)
            + duplicates(on: day, extras: extras, main: main, workouts: workouts, marked: marked,
                         decisions: decisions, calendar: calendar).map(\.workout)
        let keys = Set(shown.map(WorkoutMatch.key))
        return workouts.filter { calendar.isDate($0.start, inSameDayAs: day) && !keys.contains(WorkoutMatch.key($0)) }
            .sorted { $0.start < $1.start }
    }

    /// Workouts the person said replace a planned session go to it. Then Health workouts go to the
    /// plan's own session first, then to added sessions in the order they were added. A session
    /// ticked by hand doesn't use one up. What's left that looks like an open session is offered.
    private static func match(day: Date, extras: [ExtraPlan], main: PlannedDay?, workouts: [WorkoutRecord],
                              marked: Set<Date>, decisions: WorkoutDecisions, calendar: Calendar)
        -> (done: Set<UUID>, left: [WorkoutRecord], duplicates: [DuplicateSuggestion]) {
        var done = Set<UUID>()
        var left = workouts.filter { calendar.isDate($0.start, inSameDayAs: day) }.sorted { $0.start < $1.start }
        var mainDone = main.map { marked.contains(calendar.startOfDay(for: $0.date)) || $0.kind.isRest } ?? true
        let mainToday = main.map { calendar.isDate($0.date, inSameDayAs: day) } ?? false
        // Chosen replacements first.
        left.removeAll { workout in
            switch decisions.replaced[WorkoutMatch.key(workout)] {
            case .main(let date) where mainToday && calendar.isDate(date, inSameDayAs: day):
                mainDone = true
                return true
            case .extra(let id) where extras.contains(where: { $0.id == id }):
                done.insert(id)
                return true
            default:
                return false
            }
        }
        if let main, mainToday, !marked.contains(day), !mainDone,
           let used = ExtraPlan.best(in: left, for: main.kind) {
            left.remove(at: used)
            mainDone = true
        }
        for extra in extras.sorted(by: { $0.addedAt < $1.addedAt }) where !done.contains(extra.id) {
            if extra.doneAt != nil { done.insert(extra.id); continue }
            if let index = ExtraPlan.best(in: left, for: extra.kind) {
                left.remove(at: index)
                done.insert(extra.id)
            }
        }
        // Open sessions, the plan's own first, then added ones.
        var open: [(PlannedTarget, PlannedDay)] = []
        if let main, mainToday, !mainDone { open.append((.main(calendar.startOfDay(for: main.date)), main)) }
        for extra in extras.sorted(by: { $0.addedAt < $1.addedAt }) where !done.contains(extra.id) {
            open.append((.extra(extra.id), extra.planned))
        }
        var duplicates: [DuplicateSuggestion] = []
        for workout in left where !decisions.isDecided(workout) {
            guard let index = open.firstIndex(where: { WorkoutMatch.isSimilar(workout, to: $0.1, calendar: calendar) }) else { continue }
            duplicates.append(DuplicateSuggestion(workout: workout, target: open[index].0, planned: open[index].1))
            open.remove(at: index)
        }
        return (done, left, duplicates)
    }
}
