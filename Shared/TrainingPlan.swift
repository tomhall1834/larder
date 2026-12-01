import Foundation

/// What Apple Health says a workout was. Kept free of HealthKit so the plan logic is pure.
enum WorkoutActivity: String, Codable, Sendable {
    case strength, hiit, walk, run, cycle, other
}

/// A finished workout from Apple Health.
struct WorkoutRecord: Equatable, Sendable {
    var start: Date
    var minutes: Int
    var activity: WorkoutActivity
    /// Recorded during an Apple Fitness+ session (HKMetadataKeyAppleFitnessPlusSession).
    var isFitnessPlus = false
}

/// How a session is done: in Larder, on the Watch, with Fitness+, or not at all.
enum SessionTag: String, Sendable {
    case app = "App", watch = "Watch", fitnessPlus = "Fitness+", rest = "Rest", done = "Done"
}

/// The kinds of day in a week's training.
enum SessionKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case strengthA, strengthB, walk, hiit, longCardio, rest

    var id: Self { self }

    /// Hard days are never back to back (docs/roadmap.md, Milestone 3).
    var isHard: Bool { self == .strengthA || self == .strengthB || self == .hiit }
    var isRest: Bool { self == .rest }

    var title: String {
        switch self {
        case .strengthA: "Strength A: full body"
        case .strengthB: "Strength B: full body"
        case .walk: "Brisk walk"
        case .hiit: "HIIT 20"
        case .longCardio: "Long walk or cycle"
        case .rest: "Rest"
        }
    }

    var shortTitle: String {
        switch self {
        case .strengthA: "Strength A"
        case .strengthB: "Strength B"
        default: title
        }
    }

    var minutes: Int {
        switch self {
        case .strengthA, .strengthB: 30
        case .walk: 45
        case .hiit: 20
        case .longCardio: 60
        case .rest: 0
        }
    }

    var subtitle: String {
        switch self {
        case .strengthA: "30 min · bodyweight and dumbbells"
        case .strengthB: "30 min · dumbbells"
        case .walk: "45 min · outdoors"
        case .hiit: "20 min · Fitness+"
        case .longCardio: "60 min, easy pace"
        case .rest: "Stretch if you like"
        }
    }

    var tag: SessionTag {
        switch self {
        case .strengthA, .strengthB: .app
        case .walk, .longCardio: .watch
        case .hiit: .fitnessPlus
        case .rest: .rest
        }
    }

    /// Workouts in Apple Health that count as this session.
    func isMatched(by workout: WorkoutRecord) -> Bool {
        switch self {
        case .strengthA, .strengthB: workout.activity == .strength
        case .hiit: workout.activity == .hiit || (workout.isFitnessPlus && workout.activity != .walk)
        case .walk: [.walk, .run].contains(workout.activity) && workout.minutes >= 15
        case .longCardio: [.walk, .run, .cycle].contains(workout.activity) && workout.minutes >= 30
        case .rest: false
        }
    }
}

/// One day of the week's plan.
struct PlannedDay: Equatable, Identifiable, Sendable {
    var date: Date
    var kind: SessionKind
    /// Set when a missed session was moved here.
    var movedFrom: Date?
    var id: Date { date }
}

/// Builds the week's training and moves missed sessions. Pure, so it's tested (LarderTests/TrainingPlanTests).
enum TrainingPlanner {
    static let blockWeeks = 8
    static let sessionChoices = [3, 4, 5]
    static let defaultSessions = 5

    /// Weeks start on Monday, as in the design.
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        calendar.timeZone = .current
        return calendar
    }

    static func weekStart(for date: Date, calendar: Calendar = calendar) -> Date {
        calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
    }

    /// 1-based week of the plan. After week 8 it carries on counting.
    static func weekNumber(planStart: Date, on date: Date, calendar: Calendar = calendar) -> Int {
        let first = weekStart(for: planStart, calendar: calendar), current = weekStart(for: date, calendar: calendar)
        let days = calendar.dateComponents([.day], from: first, to: current).day ?? 0
        return max(1, days / 7 + 1)
    }

    /// Monday to Sunday. Every template keeps hard days apart, Sunday included (it's always rest).
    static func template(sessions: Int) -> [SessionKind] {
        switch sessions {
        case ...3: [.strengthA, .rest, .walk, .rest, .strengthB, .rest, .rest]
        case 4: [.strengthA, .walk, .rest, .rest, .strengthB, .longCardio, .rest]
        default: [.strengthA, .walk, .hiit, .rest, .strengthB, .longCardio, .rest]
        }
    }

    static func week(containing date: Date, sessions: Int, calendar: Calendar = calendar) -> [PlannedDay] {
        let start = weekStart(for: date, calendar: calendar)
        return template(sessions: sessions).enumerated().map { index, kind in
            PlannedDay(date: calendar.date(byAdding: .day, value: index, to: start) ?? start, kind: kind)
        }
    }

    /// No two hard days next to each other.
    static func hasBackToBackHardDays(_ kinds: [SessionKind]) -> Bool {
        zip(kinds, kinds.dropFirst()).contains { $0.isHard && $1.isHard }
    }

    /// Whether a planned day was done: a matching Health workout that day, or marked done by hand.
    static func isDone(_ day: PlannedDay, workouts: [WorkoutRecord], marked: Set<Date>, calendar: Calendar = calendar) -> Bool {
        guard !day.kind.isRest else { return false }
        let start = calendar.startOfDay(for: day.date)
        if marked.contains(start) { return true }
        return workouts.contains { calendar.isDate($0.start, inSameDayAs: start) && day.kind.isMatched(by: $0) }
    }

    /// Missed sessions move to a later rest day this week, as long as that doesn't put two hard days
    /// together and at least one rest day is left. Anything that can't move is dropped: no catching up
    /// by doubling up, and no penalty (guardrails, rule 4). Strength first, as it matters most.
    static func adjusted(_ week: [PlannedDay], workouts: [WorkoutRecord], marked: Set<Date>, today: Date,
                         calendar: Calendar = calendar) -> [PlannedDay] {
        var days = week
        let todayStart = calendar.startOfDay(for: today)
        let missed = days.indices.filter { index in
            calendar.startOfDay(for: days[index].date) < todayStart && !days[index].kind.isRest
                && !isDone(days[index], workouts: workouts, marked: marked, calendar: calendar)
        }
        let priority: [SessionKind] = [.strengthA, .strengthB, .hiit, .longCardio, .walk]
        let ordered = missed.sorted { (priority.firstIndex(of: days[$0].kind) ?? 9) < (priority.firstIndex(of: days[$1].kind) ?? 9) }
        let missedSet = Set(missed)
        // Next Monday is always a hard day, so Sunday is checked against it too.
        let nextWeek = template(sessions: 5).first ?? .strengthA
        for index in ordered {
            let kind = days[index].kind
            let candidates = days.indices.filter { calendar.startOfDay(for: days[$0].date) >= todayStart && days[$0].kind.isRest }
            for target in candidates {
                var trial = days.map(\.kind)
                trial[target] = kind
                // A missed day didn't happen, so it counts as rest for spacing, but not as a rest day left.
                let spacing = trial.enumerated().map { missedSet.contains($0.offset) ? SessionKind.rest : $0.element } + [nextWeek]
                let restLeft = trial.enumerated().filter { $0.element.isRest && !missedSet.contains($0.offset) }.count
                guard !hasBackToBackHardDays(spacing), restLeft >= 1 else { continue }
                days[target].kind = kind
                days[target].movedFrom = days[index].date
                break
            }
        }
        return days
    }
}

/// One exercise in a session.
struct Exercise: Equatable, Identifiable, Sendable {
    enum Move: String, Sendable {
        case squat, row, pushUp, deadlift, plank, lunge, press, glute, walk, cycle, intervals, stretch
    }

    var name: String
    var move: Move
    var sets: Int
    /// Reps per set; nil for timed ones.
    var reps: Int?
    var seconds: Int?
    var eachSide = false
    var howTo: String
    var id: String { name }

    var dose: String {
        if let reps { return "\(sets) × \(reps)\(eachSide ? " each" : "")" }
        if let seconds {
            if sets == 1 { return seconds >= 60 ? "\(seconds / 60) min" : "\(seconds) s" }
            return "\(sets) × \(seconds) s"
        }
        return "\(sets) sets"
    }
}

/// What each session holds, getting a little harder over the 8 weeks. Pure, so it's tested.
enum SessionContent {
    /// Weeks 1–2: 2 sets. Weeks 3–5: 3 sets. Weeks 6 on: 3 sets with 2 more reps.
    static func sets(week: Int) -> Int { week <= 2 ? 2 : 3 }
    static func extraReps(week: Int) -> Int { week >= 6 ? 2 : 0 }

    static let restBetweenSets = 60

    static func exercises(for kind: SessionKind, week: Int) -> [Exercise] {
        let sets = sets(week: week), extra = extraReps(week: week)
        let plankSeconds = min(60, 20 + 5 * (week - 1))
        switch kind {
        case .strengthA:
            return [
                Exercise(name: "Bodyweight squat", move: .squat, sets: sets, reps: 12 + extra,
                         howTo: "Feet shoulder-width apart. Sit back and down as if onto a chair, chest up, then stand."),
                Exercise(name: "Push-up (knees if needed)", move: .pushUp, sets: sets, reps: 8 + extra,
                         howTo: "Hands under shoulders, body in a straight line. Lower your chest towards the floor, then push away."),
                Exercise(name: "Reverse lunge", move: .lunge, sets: sets, reps: 8 + extra, eachSide: true,
                         howTo: "Step one foot back and lower until both knees are bent. Push through the front heel to stand."),
                Exercise(name: "Glute bridge", move: .glute, sets: sets, reps: 12 + extra,
                         howTo: "Lie on your back, knees bent. Squeeze your glutes to lift your hips, pause, then lower."),
                Exercise(name: "Plank", move: .plank, sets: sets, seconds: plankSeconds,
                         howTo: "Forearms under shoulders, body straight from head to heels. Breathe steadily."),
            ]
        case .strengthB:
            return [
                Exercise(name: "Goblet squat", move: .squat, sets: sets, reps: 10 + extra,
                         howTo: "Hold one dumbbell at your chest. Sit back and down until your thighs are about level, keeping your chest up. Drive up through your heels."),
                Exercise(name: "Dumbbell row", move: .row, sets: sets, reps: 10 + extra, eachSide: true,
                         howTo: "One hand on a bench or chair, back flat. Pull the dumbbell to your hip, then lower it slowly."),
                Exercise(name: "Push-up (knees if needed)", move: .pushUp, sets: sets, reps: 8 + extra,
                         howTo: "Hands under shoulders, body in a straight line. Lower your chest towards the floor, then push away."),
                Exercise(name: "Romanian deadlift", move: .deadlift, sets: sets, reps: 10 + extra,
                         howTo: "Dumbbells in front of your thighs. Push your hips back with a soft bend in the knees, then stand tall."),
                Exercise(name: "Plank", move: .plank, sets: sets, seconds: plankSeconds,
                         howTo: "Forearms under shoulders, body straight from head to heels. Breathe steadily."),
            ]
        case .walk:
            return [Exercise(name: "Brisk walk", move: .walk, sets: 1, seconds: 45 * 60,
                             howTo: "A pace where you can talk but not sing. Start the walk on your Watch so it's recorded.")]
        case .longCardio:
            return [Exercise(name: "Long walk or cycle", move: .cycle, sets: 1, seconds: 60 * 60,
                             howTo: "Easy and steady. You should be able to hold a conversation the whole way.")]
        case .hiit:
            return [Exercise(name: "HIIT with Fitness+", move: .intervals, sets: 1, seconds: 20 * 60,
                             howTo: "Pick any 20-minute HIIT workout in the Fitness app. Go at your own level; the trainers show easier options.")]
        case .rest:
            return [Exercise(name: "Stretch", move: .stretch, sets: 1, seconds: 10 * 60,
                             howTo: "Optional. Gentle stretches for your hips, hamstrings and shoulders.")]
        }
    }
}
