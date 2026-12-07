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
    /// What Health calls it, e.g. "Run" or "Squash", for workouts that weren't planned (LARD-106).
    var name: String? = nil
    /// Active energy burned, if Health has it.
    var kcal: Int? = nil
    /// The workout's id in Apple Health, to open its breakdown (LARD-113).
    var healthID: UUID? = nil

    var title: String { name ?? activity.title }
}

extension WorkoutActivity {
    var title: String {
        switch self {
        case .strength: "Strength"
        case .hiit: "HIIT"
        case .walk: "Walk"
        case .run: "Run"
        case .cycle: "Cycle"
        case .other: "Workout"
        }
    }

    var symbol: String {
        switch self {
        case .strength: "dumbbell"
        case .hiit: "bolt.heart"
        case .walk: "figure.walk"
        case .run: "figure.run"
        case .cycle: "figure.outdoor.cycle"
        case .other: "figure.mixed.cardio"
        }
    }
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
    /// The person chose this day's session themselves (LARD-92), so missed sessions don't move onto it.
    var isChanged = false
    /// A session Claude wrote or the person named (LARD-93); `kind` is its type.
    var custom: CustomSession?
    var id: Date { date }

    var title: String { custom?.title ?? kind.title }
    var shortTitle: String { custom?.title ?? kind.shortTitle }
    var minutes: Int { custom?.minutes ?? kind.minutes }
    var subtitle: String { custom.map { "\($0.minutes) min · \($0.focus)" } ?? kind.subtitle }
    /// Sessions Larder writes are done in the app or on the Watch, never "open Fitness+".
    var tag: SessionTag {
        guard let custom else { return kind.tag }
        return custom.type == .strength || custom.type == .hiit ? .app : .watch
    }

    func exercises(week: Int) -> [Exercise] {
        custom.map { $0.exercises.map(\.exercise) } ?? SessionContent.exercises(for: kind, week: week)
    }
}

/// A session Claude wrote for the person, often round exercises or a class they named (LARD-93).
/// Stored as JSON on the private `SessionChange`; validated by `TrainingIdeasParser` first.
struct CustomSession: Codable, Hashable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable {
        case strength, hiit, cardio, walk

        /// The plan's session type, for hard-day spacing, Apple Health matching and the icon.
        var session: SessionKind {
            switch self {
            case .strength: .strengthA
            case .hiit: .hiit
            case .cardio: .longCardio
            case .walk: .walk
            }
        }

        init?(_ kind: SessionKind) {
            switch kind {
            case .strengthA, .strengthB: self = .strength
            case .hiit: self = .hiit
            case .longCardio: self = .cardio
            case .walk: self = .walk
            case .rest: return nil
            }
        }
    }

    var title: String
    var type: Kind
    var minutes: Int
    /// A few words on what it's for, e.g. "full body, raises your heart rate".
    var focus: String
    var exercises: [CustomExercise]
    /// Anything Claude wants them to know, e.g. that fat can't be lost from one spot.
    var note: String?

    var json: String { (try? JSONEncoder().encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? "" }
    static func from(json: String) -> CustomSession? {
        json.isEmpty ? nil : json.data(using: .utf8).flatMap { try? JSONDecoder().decode(CustomSession.self, from: $0) }
    }
}

struct CustomExercise: Codable, Hashable, Sendable {
    var name: String
    var sets: Int
    var reps: Int?
    var seconds: Int?
    var eachSide = false
    var howTo: String
    /// The closest of `Exercise.Move`, for the diagram; "other" shows no diagram.
    var move: String

    var exercise: Exercise {
        Exercise(name: name, move: Exercise.Move(rawValue: move) ?? .other, sets: sets, reps: reps,
                 seconds: seconds, eachSide: eachSide, howTo: howTo)
    }
}

/// What the person wants from their training (LARD-92). Days are Monday = 0 to Sunday = 6.
struct TrainingPreferences: Hashable, Codable, Sendable {
    var sessions = TrainingPlanner.defaultSessions
    var days: Set<Int> = Set(0...6)
    var includesHIIT = true
    /// What they're working towards, in their words, for Claude (LARD-93). Doesn't change the week's shape.
    var goal = ""
    /// What they can use, e.g. "dumbbells at home, David Lloyd gym".
    var kit = ""

    /// Only the parts that shape the week.
    var shape: TrainingPreferences { TrainingPreferences(sessions: sessions, days: days, includesHIIT: includesHIIT) }

    static let standard = TrainingPreferences()

    /// "0123456" style, for the private store.
    var daysText: String { days.sorted().map(String.init).joined() }
    static func days(from text: String) -> Set<Int> {
        let days = Set(text.compactMap { $0.wholeNumberValue }.filter { (0...6).contains($0) })
        return days.isEmpty ? Set(0...6) : days
    }
}

/// Everything that decides a week's sessions: the preferences over time, plus days the person
/// changed by hand. Each day follows the preferences in place on that day, so rebuilding the plan
/// changes today onwards and leaves past days (and Progress) as they were.
struct TrainingSetup: Equatable, Sendable {
    struct Era: Equatable, Sendable {
        /// Start of the day these preferences took effect.
        var from: Date
        var preferences: TrainingPreferences
    }

    /// Oldest first.
    var history: [Era]
    /// Start of day → the session chosen for it.
    var changes: [Date: SessionKind] = [:]
    /// Start of day → the session Claude wrote for it, when there is one (LARD-93).
    var customs: [Date: CustomSession] = [:]

    init(history: [Era], changes: [Date: SessionKind] = [:], customs: [Date: CustomSession] = [:]) {
        self.history = history.isEmpty ? [Era(from: .distantPast, preferences: .standard)] : history.sorted { $0.from < $1.from }
        self.changes = changes
        self.customs = customs
    }

    init(preferences: TrainingPreferences = .standard, changes: [Date: SessionKind] = [:],
         customs: [Date: CustomSession] = [:]) {
        self.init(history: [Era(from: .distantPast, preferences: preferences)], changes: changes, customs: customs)
    }

    init(sessions: Int) { self.init(preferences: TrainingPreferences(sessions: sessions)) }

    /// The newest preferences.
    var preferences: TrainingPreferences { history.last?.preferences ?? .standard }

    /// The preferences in place on a day; before the first record, the first record's.
    func preferences(on date: Date, calendar: Calendar = TrainingPlanner.calendar) -> TrainingPreferences {
        let day = calendar.startOfDay(for: date)
        return (history.last { $0.from <= day } ?? history.first)?.preferences ?? .standard
    }

    func week(containing date: Date, calendar: Calendar = TrainingPlanner.calendar) -> [PlannedDay] {
        var templates: [TrainingPreferences: [SessionKind]] = [:]
        var days = TrainingPlanner.week(containing: date, sessions: preferences.sessions, calendar: calendar)
        var previous: TrainingPreferences?
        for index in days.indices {
            let wanted = preferences(on: days[index].date, calendar: calendar).shape
            let kinds = templates[wanted] ?? TrainingPlanner.template(wanted)
            templates[wanted] = kinds
            days[index].kind = kinds[index]
            // Where the settings changed mid-week, don't let the new week put a hard day straight
            // after the old one's.
            if let previous, previous != wanted, index > 0, days[index - 1].kind.isHard, days[index].kind.isHard {
                days[index].kind = .walk
            }
            previous = wanted
            let start = calendar.startOfDay(for: days[index].date)
            if let kind = changes[start] {
                days[index].kind = kind
                days[index].isChanged = true
                if let custom = customs[start], custom.type.session == kind || CustomSession.Kind(kind) == custom.type {
                    days[index].custom = custom
                }
            }
        }
        return days
    }

    /// The week with missed sessions moved on (see `TrainingPlanner.adjusted`).
    func adjustedWeek(containing date: Date, workouts: [WorkoutRecord], marked: Set<Date>, today: Date,
                      calendar: Calendar = TrainingPlanner.calendar) -> [PlannedDay] {
        let next = calendar.date(byAdding: .day, value: 7, to: TrainingPlanner.weekStart(for: date, calendar: calendar)) ?? date
        return TrainingPlanner.adjusted(week(containing: date, calendar: calendar), workouts: workouts, marked: marked,
                                        today: today, nextWeek: week(containing: next, calendar: calendar).first?.kind ?? .rest,
                                        calendar: calendar)
    }

    var template: [SessionKind] { TrainingPlanner.template(preferences) }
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

    /// The week for the person's preferences (LARD-92): only on days they can train, hard days never
    /// back to back (next Monday included), and as close to the usual week as that allows. If the days
    /// can't hold every session, the least important go first: a walk, then the long one, then HIIT.
    static func template(_ preferences: TrainingPreferences) -> [SessionKind] {
        if preferences.days.count == 7, preferences.includesHIIT { return template(sessions: preferences.sessions) }
        let usual = template(sessions: preferences.sessions)
        var wanted = usual.filter { !$0.isRest }.map { $0 == .hiit && !preferences.includesHIIT ? SessionKind.walk : $0 }
        // At least one rest day, and only the days they can train.
        let limit = min(preferences.days.count, 6)
        let dropOrder: [SessionKind] = [.walk, .longCardio, .hiit, .walk]
        for kind in dropOrder where wanted.count > limit {
            if let index = wanted.lastIndex(of: kind) { wanted.remove(at: index) }
        }
        while wanted.count > limit { wanted.removeLast() }
        while true {
            if let best = bestLayout(wanted, days: preferences.days, usual: usual) { return best }
            // Too few spaced days for the hard sessions: the least important hard one becomes a walk.
            if let index = wanted.lastIndex(of: .hiit) ?? wanted.lastIndex(of: .strengthB) {
                wanted[index] = .walk
            } else if !wanted.isEmpty {
                wanted.removeLast()
            } else {
                return Array(repeating: .rest, count: 7)
            }
        }
    }

    /// Tries every way of putting the sessions on the allowed days and keeps the one most like the
    /// usual week, with the two strength days furthest apart. Small enough to search in full.
    private static func bestLayout(_ wanted: [SessionKind], days: Set<Int>, usual: [SessionKind]) -> [SessionKind]? {
        var best: (score: Int, kinds: [SessionKind])?
        var layout = Array(repeating: SessionKind.rest, count: 7)
        func place(_ day: Int, _ left: [SessionKind]) {
            if day == 7 {
                guard left.isEmpty, !hasBackToBackHardDays(layout + [layout[0]]) else { return }
                var score = zip(layout, usual).filter { $0 == $1 }.count * 10
                if let a = layout.firstIndex(of: .strengthA), let b = layout.firstIndex(of: .strengthB) {
                    score += min(abs(b - a), 7 - abs(b - a))
                }
                if best == nil || score > best!.score { best = (score, layout) }
                return
            }
            if left.count > 7 - day { return }
            if days.contains(day) {
                var tried: Set<SessionKind> = []
                for (index, kind) in left.enumerated() where !tried.contains(kind) {
                    tried.insert(kind)
                    if kind.isHard, day > 0, layout[day - 1].isHard { continue }
                    layout[day] = kind
                    var rest = left
                    rest.remove(at: index)
                    place(day + 1, rest)
                    layout[day] = .rest
                }
            }
            place(day + 1, left)
        }
        place(0, wanted)
        return best?.kinds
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
                         nextWeek: SessionKind = .strengthA, calendar: Calendar = calendar) -> [PlannedDay] {
        var days = week
        let todayStart = calendar.startOfDay(for: today)
        let missed = days.indices.filter { index in
            calendar.startOfDay(for: days[index].date) < todayStart && !days[index].kind.isRest
                && !isDone(days[index], workouts: workouts, marked: marked, calendar: calendar)
        }
        let priority: [SessionKind] = [.strengthA, .strengthB, .hiit, .longCardio, .walk]
        let ordered = missed.sorted { (priority.firstIndex(of: days[$0].kind) ?? 9) < (priority.firstIndex(of: days[$1].kind) ?? 9) }
        let missedSet = Set(missed)
        // Sunday is checked against next Monday too.
        for index in ordered {
            let kind = days[index].kind
            // A rest day the person chose themselves stays a rest day.
            let candidates = days.indices.filter {
                calendar.startOfDay(for: days[$0].date) >= todayStart && days[$0].kind.isRest && !days[$0].isChanged
            }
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
        /// Anything else (LARD-93): no diagram.
        case other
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
