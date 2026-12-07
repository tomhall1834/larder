import Foundation
import SwiftData

/// One exercise in Larder's library (LARD-94): bundled, written once by Claude, or kept from a
/// session Claude wrote. Pure value; tested.
struct LibraryExercise: Codable, Hashable, Sendable {
    enum Kit: String, Codable, CaseIterable, Sendable {
        case none, dumbbells, kettlebell, band, bench, gym, cardioMachine = "cardio-machine", pool, outdoors
    }

    enum Muscle: String, Codable, CaseIterable, Sendable {
        case legs, glutes, core, back, chest, shoulders, arms, full, heart
    }

    var name: String
    var types: [CustomSession.Kind]
    var kit: [Kit]
    var muscles: [Muscle]
    /// 1 easy to 3 harder.
    var level: Int
    var sets: Int
    var reps: Int?
    var seconds: Int?
    var eachSide = false
    var move: String
    var howTo: String
    /// Kept from a Claude session (kit unknown): found by search, never picked automatically.
    /// Optional so the bundled JSON can leave it out.
    var claude: Bool?
    var fromClaude: Bool { claude == true }

    var isLong: Bool { (seconds ?? 0) >= 15 * 60 }
    var key: String { ExerciseLibrary.key(name) }

    func custom(sets override: Int? = nil) -> CustomExercise {
        CustomExercise(name: name, sets: override ?? sets, reps: reps, seconds: seconds, eachSide: eachSide,
                       howTo: howTo, move: move)
    }
}

/// An exercise kept from a session Claude wrote (LARD-94). Private, like the rest of training.
@Model
final class SavedExercise {
    var name: String = ""
    var json: String = ""
    var savedAt: Date = Date.now

    init(_ exercise: LibraryExercise) {
        name = exercise.name
        json = (try? JSONEncoder().encode(exercise)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        savedAt = .now
    }

    var exercise: LibraryExercise? { json.data(using: .utf8).flatMap { try? JSONDecoder().decode(LibraryExercise.self, from: $0) } }
}

/// Builds sessions from the library on the phone, with no Claude call (LARD-94). Claude stays for
/// anything the library can't do. Deterministic for a given seed, so "More" gives other picks.
enum ExerciseLibrary {
    static let bundled: [LibraryExercise] = load()

    static func load(bundle: Bundle = .main) -> [LibraryExercise] {
        guard let url = bundle.url(forResource: "exercise-library", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([LibraryExercise].self, from: data)) ?? []
    }

    static func key(_ name: String) -> String {
        name.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    // MARK: Reading what they typed

    /// What they can use, from "What can you use?". Bodyweight and outdoors always; with nothing
    /// typed, a pair of dumbbells at home too (as the standard plan and the Claude prompt assume).
    static func kit(from text: String) -> Set<LibraryExercise.Kit> {
        let text = text.lowercased()
        var kit: Set<LibraryExercise.Kit> = [.none, .outdoors]
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return kit.union([.dumbbells]) }
        let rules: [([String], [LibraryExercise.Kit])] = [
            (["dumbbell", "weights"], [.dumbbells]),
            (["kettle"], [.kettlebell]),
            (["band"], [.band]),
            (["bench", "step"], [.bench]),
            (["gym", "david lloyd", "leisure", "fitness first", "nuffield", "virgin active", "better"],
             [.gym, .cardioMachine, .bench, .dumbbells, .kettlebell, .band]),
            (["pool", "swim", "david lloyd", "nuffield", "virgin active"], [.pool]),
            (["bike", "treadmill", "rower", "rowing machine", "cross trainer", "peloton"], [.cardioMachine]),
        ]
        for (words, adds) in rules where words.contains(where: text.contains) { kit.formUnion(adds) }
        return kit
    }

    /// Muscles a goal or request points to, e.g. "burn belly fat" → core, heart, full body.
    static func focus(from text: String) -> [LibraryExercise.Muscle] {
        let text = text.lowercased()
        let rules: [([String], [LibraryExercise.Muscle])] = [
            (["belly", "tummy", "stomach", "abs", "core", "six pack", "waist", "love handle"], [.core, .heart, .full]),
            (["leg", "thigh", "ski", "run", "quad", "hamstring", "calves", "lower body"], [.legs, .glutes]),
            (["bum", "glute", "booty", "hip"], [.glutes, .legs]),
            (["arm", "bingo", "bicep", "tricep"], [.arms, .shoulders]),
            (["back", "posture"], [.back, .core]),
            (["chest", "push-up", "press-up"], [.chest, .arms]),
            (["shoulder"], [.shoulders]),
            (["upper body"], [.chest, .back, .shoulders, .arms]),
            (["fat", "weight", "fitness", "fit", "stamina", "cardio", "heart", "tone", "energy"], [.heart, .full]),
            (["strong", "strength", "muscle"], [.full]),
        ]
        var result: [LibraryExercise.Muscle] = []
        for (words, muscles) in rules where words.contains(where: text.contains) {
            for muscle in muscles where !result.contains(muscle) { result.append(muscle) }
        }
        return result
    }

    /// The kind note a goal aimed at one spot gets, as in the Claude prompt.
    static func spotNote(goal: String) -> String? {
        let text = goal.lowercased()
        let spots = ["belly", "tummy", "stomach fat", "love handle", "bingo wing", "thigh fat", "arm fat", "chin", "muffin top"]
        guard spots.contains(where: text.contains) else { return nil }
        return "Fat can't be lost from one spot. Strength work and cardio help across your whole body, alongside steady eating, and core work makes those muscles stronger."
    }

    /// Exercises whose name matches what they typed, e.g. "kettlebell" or "spin".
    static func matches(_ text: String, in library: [LibraryExercise]) -> [LibraryExercise] {
        let words = text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
            .filter { $0.count >= 3 && !["and", "the", "with", "some", "class", "for", "want", "like", "please"].contains($0) }
        guard !words.isEmpty else { return [] }
        let scored = library.map { exercise -> (LibraryExercise, Int) in
            let name = exercise.name.lowercased()
            return (exercise, words.filter { word in name.contains(word) || (word.count > 4 && name.contains(word.dropLast())) }.count)
        }
        let best = scored.map(\.1).max() ?? 0
        return best == 0 ? [] : scored.filter { $0.1 == best }.map(\.0)
    }

    // MARK: Building a session

    /// Harder moves come in as the plan goes on.
    static func maxLevel(week: Int) -> Int { week <= 2 ? 1 : week <= 5 ? 2 : 3 }
    static func sets(week: Int) -> Int { week <= 2 ? 2 : 3 }

    /// A session of `type` from the library: anything named first, then the focus, then a balanced
    /// spread. Only kit they have. nil when the library can't make one.
    static func session(_ type: CustomSession.Kind, focus: [LibraryExercise.Muscle] = [], kit: Set<LibraryExercise.Kit>,
                        including named: [LibraryExercise] = [], week: Int = 1, seed: Int = 0,
                        library: [LibraryExercise] = ExerciseLibrary.bundled) -> CustomSession? {
        // If the kit leaves too few easy moves, harder ones are allowed rather than leaving the day empty.
        build(type, focus: focus, kit: kit, including: named, week: week, level: maxLevel(week: week), seed: seed, library: library)
            ?? build(type, focus: focus, kit: kit, including: named, week: week, level: 3, seed: seed, library: library)
    }

    private static func build(_ type: CustomSession.Kind, focus: [LibraryExercise.Muscle], kit: Set<LibraryExercise.Kit>,
                              including named: [LibraryExercise], week: Int, level: Int, seed: Int,
                              library: [LibraryExercise]) -> CustomSession? {
        let usable = library.filter { exercise in
            !exercise.fromClaude && exercise.types.contains(type) && exercise.level <= level
                && exercise.kit.contains(where: kit.contains) && exercise.move != "stretch"
        }
        switch type {
        case .walk, .cardio:
            let long = usable.filter(\.isLong)
            let named = named.filter { $0.types.contains(type) || $0.isLong }
            let pool = named.isEmpty ? prefer(long, focus) : named
            guard !pool.isEmpty else { return nil }
            let pick = pool[seed % pool.count]
            let minutes = max(type == .walk ? 30 : 30, (pick.seconds ?? 2700) / 60)
            return CustomSession(title: pick.name, type: type, minutes: minutes,
                                 focus: type == .walk ? "easy on the joints, raises your heart rate" : "raises your heart rate",
                                 exercises: [pick.custom(sets: 1)])
        case .strength, .hiit:
            let short = usable.filter { !$0.isLong }
            var chosen = named.filter { !$0.isLong }.prefix(2).map { $0 }
            // A balanced spread: legs, push, pull, hinge, core. Focus muscles get the first say.
            let slots: [[LibraryExercise.Muscle]] = type == .hiit
                ? [[.heart, .full], [.legs], [.core], [.heart], [.full, .arms]]
                : [[.legs], [.chest, .shoulders], [.back], [.glutes], [.core]]
            var wanted = focus.filter { $0 != .heart || type == .hiit }.map { [$0] } + slots
            wanted = Array(wanted.prefix(focus.contains(.core) ? 6 : 5))
            for (index, muscles) in wanted.enumerated() where chosen.count < 5 {
                let pool = short.filter { exercise in
                    exercise.muscles.contains(where: muscles.contains) && !chosen.contains { $0.key == exercise.key }
                        // Strength: one of each movement. Intervals often share one, so they don't count.
                        && (type == .hiit || !chosen.contains { $0.move == exercise.move && exercise.move != "other" })
                }
                guard !pool.isEmpty else { continue }
                chosen.append(pool[(seed + index) % pool.count])
            }
            guard chosen.count >= 3 else { return nil }
            let setCount = sets(week: week)
            let exercises = chosen.map { $0.custom(sets: type == .hiit ? max($0.sets, 3) : min($0.sets, setCount)) }
            let name = title(type, focus: focus, named: named, chosen: chosen)
            let minutes = type == .hiit ? 25 : min(45, 10 + exercises.reduce(0) { $0 + $1.sets * 2 })
            return CustomSession(title: name, type: type, minutes: minutes, focus: focusText(chosen),
                                 exercises: exercises)
        }
    }

    private static func prefer(_ pool: [LibraryExercise], _ focus: [LibraryExercise.Muscle]) -> [LibraryExercise] {
        let preferred = pool.filter { $0.muscles.contains(where: focus.contains) }
        return preferred.isEmpty ? pool : preferred
    }

    static func title(_ type: CustomSession.Kind, focus: [LibraryExercise.Muscle], named: [LibraryExercise],
                      chosen: [LibraryExercise]) -> String {
        let kind = type == .hiit ? "intervals" : "strength"
        if let first = named.first {
            return "\(first.name.split(separator: " ").prefix(2).joined(separator: " ")) \(kind)"
        }
        let words: [LibraryExercise.Muscle: String] = [.legs: "Legs", .glutes: "Glutes", .core: "Core", .back: "Back",
                                                       .chest: "Chest", .shoulders: "Shoulders", .arms: "Arms"]
        let labels = focus.compactMap { words[$0] }.prefix(2)
        if labels.isEmpty { return "Full-body \(kind)" }
        return "\(labels.joined(separator: " and ")) \(kind)"
    }

    static func focusText(_ chosen: [LibraryExercise]) -> String {
        let counts = Dictionary(chosen.flatMap(\.muscles).filter { $0 != .full && $0 != .heart }.map { ($0, 1) }, uniquingKeysWith: +)
        let top = counts.sorted { $0.value == $1.value ? $0.key.rawValue < $1.key.rawValue : $0.value > $1.value }
            .prefix(3).map(\.key.rawValue)
        return top.isEmpty ? "full body" : top.joined(separator: ", ")
    }

    /// Up to three options for a day, from what they typed (if anything) and their goal and kit.
    /// Empty when the library has nothing that fits: that's when Claude helps.
    static func options(for text: String, dayType: CustomSession.Kind?, preferences: TrainingPreferences, week: Int,
                        library: [LibraryExercise]) -> [CustomSession] {
        let available = kit(from: preferences.kit)
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let named = matches(trimmed, in: library)
        let wanted = trimmed.isEmpty ? focus(from: preferences.goal) : focus(from: trimmed)
        if !trimmed.isEmpty, named.isEmpty, wanted.isEmpty { return [] }
        // What they named decides the type; otherwise the day's type, then the usual three.
        let primary = named.first.flatMap { exercise in
            dayType.flatMap { exercise.types.contains($0) ? $0 : nil } ?? exercise.types.first
        }
        let types: [CustomSession.Kind] = if let primary { [primary, primary, primary] }
            else if let dayType { [dayType, dayType, dayType == .strength ? .hiit : .strength] }
            else { [.strength, .cardio, .walk] }
        var result: [CustomSession] = []
        for (seed, type) in types.enumerated() {
            let allowNamed = named.filter { $0.types.contains(type) || ($0.fromClaude && type == primary) }
            guard let option = session(type, focus: wanted, kit: available.union(allowNamed.flatMap(\.kit)),
                                       including: allowNamed, week: week, seed: seed, library: library),
                  !result.contains(option) else { continue }
            result.append(option)
        }
        return result
    }

    /// Exercises from a Claude session that aren't in the library yet, to keep (LARD-94).
    static func newExercises(in session: CustomSession, library: [LibraryExercise]) -> [LibraryExercise] {
        let known = Set(library.map(\.key))
        var seen = Set<String>()
        return session.exercises.compactMap { exercise in
            let key = key(exercise.name)
            guard !known.contains(key), seen.insert(key).inserted else { return nil }
            return LibraryExercise(name: exercise.name, types: [session.type], kit: [.none], muscles: [],
                                   level: 1, sets: exercise.sets, reps: exercise.reps, seconds: exercise.seconds,
                                   eachSide: exercise.eachSide, move: exercise.move, howTo: exercise.howTo, claude: true)
        }
    }
}
