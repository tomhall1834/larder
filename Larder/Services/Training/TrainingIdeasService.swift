import Foundation

/// What to ask Claude for (LARD-93): sessions for some days, fitting their goal, kit and anything
/// they typed. Pure, so the message is tested.
struct TrainingRequest: Equatable, Sendable {
    struct Day: Equatable, Sendable {
        var date: Date
        /// nil lets Claude pick the type (one day, where they asked for something).
        var type: CustomSession.Kind?
        var before: SessionKind?
        var after: SessionKind?
    }

    var days: [Day]
    var optionsPerDay = 1
    var ask: String?
    var goal = ""
    var kit = ""
    var week = 1

    static let maxAskLength = 200
    static let maxGoalLength = 120

    static func dateKey(_ date: Date, calendar: Calendar = TrainingPlanner.calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    func userMessage(now: Date = .now, calendar: Calendar = TrainingPlanner.calendar) -> String {
        let english = Locale(identifier: "en_GB")
        func clip(_ text: String, _ length: Int) -> String {
            String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(length))
        }
        let goal = clip(self.goal, Self.maxGoalLength), kit = clip(self.kit, Self.maxGoalLength)
        var lines = [
            "Today is \(now.formatted(.dateTime.weekday(.wide).day().month(.wide).year().locale(english))).",
            "Their goal: \(goal.isEmpty ? "none given" : goal)",
            "What they can use: \(kit.isEmpty ? "not given" : kit)",
            "Plan week: \(week)",
        ]
        if let ask = ask.map({ clip($0, Self.maxAskLength) }), !ask.isEmpty { lines.append("They asked for: \(ask)") }
        lines.append("Write \(optionsPerDay) different session\(optionsPerDay == 1 ? "" : "s") for each day:")
        for day in days {
            var line = "- \(Self.dateKey(day.date, calendar: calendar)) (\(day.date.formatted(.dateTime.weekday(.wide).locale(english)))): "
            line += day.type.map { "type \($0.rawValue)" } ?? "any type"
            let hard = [day.before.map { ("day before", $0) }, day.after.map { ("day after", $0) }]
                .compactMap { $0 }.filter { $0.1.isHard }.map(\.0)
            if day.type == nil, !hard.isEmpty {
                line += ". The \(hard.joined(separator: " and ")) is a hard session, so prefer something easier unless they asked otherwise"
            }
            lines.append(line + ".")
        }
        return lines.joined(separator: "\n")
    }
}

/// Claude's sessions, validated: only requested days, the requested type, sane numbers.
struct TrainingIdeas: Equatable, Sendable {
    var note: String?
    var sessions: [(date: Date, session: CustomSession)]

    static func == (lhs: TrainingIdeas, rhs: TrainingIdeas) -> Bool {
        lhs.note == rhs.note && lhs.sessions.map(\.date) == rhs.sessions.map(\.date)
            && lhs.sessions.map(\.session) == rhs.sessions.map(\.session)
    }

    func sessions(on date: Date, calendar: Calendar = TrainingPlanner.calendar) -> [CustomSession] {
        sessions.filter { calendar.isDate($0.date, inSameDayAs: date) }.map(\.session)
    }
}

enum TrainingIdeasError: Error, Equatable {
    case claude(ClaudeError)
    case unreadable
    case nothing

    var message: String {
        switch self {
        case .claude(let error): error.message
        case .unreadable: "Claude's reply couldn't be read, so nothing changed. Try again."
        case .nothing: "Claude didn't come back with anything that fits. Try different words."
        }
    }
}

/// Validates Claude's reply. Pure, so it's tested.
enum TrainingIdeasParser {
    static func parse(_ text: String, for request: TrainingRequest,
                      calendar: Calendar = TrainingPlanner.calendar) throws(TrainingIdeasError) -> TrainingIdeas {
        guard let data = JSONText.stripCodeFence(text).data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let raw = object["sessions"] as? [[String: Any]]
        else { throw .unreadable }

        let days = Dictionary(request.days.map { (TrainingRequest.dateKey($0.date, calendar: calendar), $0) },
                              uniquingKeysWith: { first, _ in first })
        var counts: [String: Int] = [:]
        var sessions: [(Date, CustomSession)] = []
        for item in raw {
            guard let key = item["date"] as? String, let day = days[key],
                  counts[key, default: 0] < request.optionsPerDay,
                  let session = session(item, wanted: day.type)
            else { continue }
            counts[key, default: 0] += 1
            sessions.append((calendar.startOfDay(for: day.date), session))
        }
        guard !sessions.isEmpty else { throw .nothing }
        return TrainingIdeas(note: clean(object["note"], 240), sessions: sessions)
    }

    static func session(_ item: [String: Any], wanted: CustomSession.Kind?) -> CustomSession? {
        guard let title = clean(item["title"], 40),
              let type = (item["type"] as? String).flatMap(CustomSession.Kind.init(rawValue:)),
              wanted == nil || wanted == type
        else { return nil }
        let exercises = ((item["exercises"] as? [[String: Any]]) ?? []).prefix(10).compactMap(exercise)
        guard !exercises.isEmpty else { return nil }
        let range: ClosedRange<Int> = switch type {
        case .strength: 15...60
        case .hiit: 10...40
        case .cardio: 20...90
        case .walk: 15...90
        }
        let minutes = min(max(int(item["minutes"]) ?? range.lowerBound, range.lowerBound), range.upperBound)
        return CustomSession(title: title, type: type, minutes: minutes, focus: clean(item["focus"], 60) ?? "",
                             exercises: Array(exercises), note: clean(item["note"], 200))
    }

    static func exercise(_ item: [String: Any]) -> CustomExercise? {
        guard let name = clean(item["name"], 50) else { return nil }
        let reps = int(item["reps"]).map { min(max($0, 1), 100) }
        let seconds = reps == nil ? int(item["seconds"]).map { min(max($0, 5), 90 * 60) } : nil
        let move = (item["move"] as? String).flatMap(Exercise.Move.init(rawValue:)) ?? .other
        return CustomExercise(name: name, sets: min(max(int(item["sets"]) ?? 1, 1), 8), reps: reps, seconds: seconds,
                              eachSide: item["each_side"] as? Bool ?? false,
                              howTo: clean(item["how_to"], 280) ?? "", move: move.rawValue)
    }

    private static func clean(_ value: Any?, _ length: Int) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return String(text.prefix(length))
    }

    private static func int(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let double = number.doubleValue
        return double.isFinite ? Int(double.rounded()) : nil
    }
}

protocol TrainingIdeasService: Sendable {
    func sessions(for request: TrainingRequest) async throws(TrainingIdeasError) -> TrainingIdeas
}

enum TrainingIdeasServices {
    /// Canned sessions in the simulator with `-LarderFixtures` or `-LarderTrainingIdeasFixture`.
    static func make() -> any TrainingIdeasService {
        ClaudeFixtures.enabled("-LarderTrainingIdeasFixture") ? FixtureTrainingIdeasService() : ClaudeTrainingIdeasService()
    }
}

/// Claude with the prompt and schema in Services/Prompts.
struct ClaudeTrainingIdeasService: TrainingIdeasService {
    var client = ClaudeClient()

    func sessions(for request: TrainingRequest) async throws(TrainingIdeasError) -> TrainingIdeas {
        guard let prompt = Prompts.text("training-ideas"),
              let schema = Prompts.data("training-ideas.schema", ext: "json") else { throw .claude(.badResponse) }
        let reply: String
        do {
            reply = try await client.jsonReply(.training, system: prompt, text: request.userMessage(), schemaJSON: schema,
                                               effort: request.days.count > 1 ? "medium" : "low", maxTokens: 24_000)
        } catch {
            throw .claude(error)
        }
        return try TrainingIdeasParser.parse(reply, for: request)
    }
}

/// Canned sessions for previews, tests and the simulator. Builds a reply for whatever was asked,
/// so it goes through the same parser.
struct FixtureTrainingIdeasService: TrainingIdeasService {
    var delay: Duration = .milliseconds(600)

    func sessions(for request: TrainingRequest) async throws(TrainingIdeasError) -> TrainingIdeas {
        try? await Task.sleep(for: delay)
        return try TrainingIdeasParser.parse(Self.reply(for: request), for: request)
    }

    static func reply(for request: TrainingRequest) -> String {
        let ask = request.ask?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var sessions: [[String: Any]] = []
        for day in request.days {
            for option in 0..<request.optionsPerDay {
                let type = day.type ?? [.strength, .cardio, .walk][option % 3]
                let named: [String: Any] = ["name": ask.isEmpty ? "Kettlebell swing" : String(ask.prefix(40)), "sets": 3,
                                            "reps": 12, "seconds": NSNull(), "each_side": false,
                                            "how_to": "Hinge at the hips and let the weight swing up to chest height. Use a lighter bell to start.",
                                            "move": "other"]
                let exercises: [[String: Any]] = switch type {
                case .strength, .hiit: [
                    named,
                    ["name": "Goblet squat", "sets": 3, "reps": 10, "seconds": NSNull(), "each_side": false,
                     "how_to": "Hold one dumbbell at your chest and sit back and down. Use a chair behind you to start.", "move": "squat"],
                    ["name": "Dead bug", "sets": 3, "reps": 8, "seconds": NSNull(), "each_side": true,
                     "how_to": "On your back, lower the opposite arm and leg slowly, keeping your lower back down.", "move": "other"],
                    ["name": "Plank", "sets": 3, "reps": NSNull(), "seconds": 30, "each_side": false,
                     "how_to": "Forearms under shoulders, body straight. Knees down is fine.", "move": "plank"],
                ]
                case .cardio: [["name": ask.isEmpty ? "Spin class" : String(ask.prefix(40)), "sets": 1, "reps": NSNull(),
                                "seconds": 2700, "each_side": false,
                                "how_to": "Go at a pace where you can still speak in short sentences.", "move": "cycle"]]
                case .walk: [["name": "Brisk walk", "sets": 1, "reps": NSNull(), "seconds": 2400, "each_side": false,
                              "how_to": "Walk fast enough to feel warm, but still able to talk.", "move": "walk"]]
                }
                let titles: [CustomSession.Kind: String] = [.strength: "Kettlebell and core", .hiit: "Core intervals",
                                                            .cardio: "Spin class", .walk: "Brisk walk"]
                sessions.append(["date": TrainingRequest.dateKey(day.date), "title": titles[type] ?? "Session",
                                 "type": type.rawValue, "minutes": type == .strength ? 35 : 40,
                                 "focus": type == .strength || type == .hiit ? "full body and core" : "raises your heart rate",
                                 "exercises": exercises, "note": NSNull()])
            }
        }
        let note: Any = request.goal.lowercased().contains("belly")
            ? "Fat can't be lost from one spot, but strength work and cardio help across your whole body, and core work makes those muscles stronger."
            : NSNull()
        let data = (try? JSONSerialization.data(withJSONObject: ["note": note, "sessions": sessions])) ?? Data()
        return String(data: data, encoding: .utf8) ?? ""
    }
}
