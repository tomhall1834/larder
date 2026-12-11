import Foundation
import Testing
@testable import Larder

/// LARD-93: sessions Claude writes, for one day or for the coming training days.
@Suite struct TrainingIdeasTests {
    private let calendar = TrainingPlanner.calendar
    private var monday: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 7))! }
    private func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: monday)! }

    private func session(_ date: String, type: String = "strength", minutes: Int = 30, exercises: String? = nil) -> String {
        let list = exercises ?? """
        [{"name":"Kettlebell swing","sets":3,"reps":12,"seconds":null,"each_side":false,"how_to":"Hinge.","move":"other"}]
        """
        return """
        {"date":"\(date)","title":"Bells","type":"\(type)","minutes":\(minutes),"focus":"full body","exercises":\(list),"note":null}
        """
    }

    // MARK: Message

    @Test func theMessageCarriesGoalKitAskAndDays() {
        let request = TrainingRequest(days: [.init(date: day(3), type: nil, before: .hiit, after: .strengthB),
                                             .init(date: day(4), type: .strength)],
                                      optionsPerDay: 3, ask: "kettlebell swings", goal: "burn belly fat",
                                      kit: "David Lloyd gym", week: 4)
        let text = request.userMessage(now: monday)
        #expect(text.contains("Their goal: burn belly fat"))
        #expect(text.contains("What they can use: David Lloyd gym"))
        #expect(text.contains("They asked for: kettlebell swings"))
        #expect(text.contains("Plan week: 4"))
        #expect(text.contains("- 2026-12-10 (Thursday): any type. The day before and day after is a hard session"))
        #expect(text.contains("- 2026-12-11 (Friday): type strength."))
        #expect(TrainingRequest(days: [], goal: "").userMessage(now: monday).contains("Their goal: none given"))
    }

    @Test func longTextIsCapped() {
        let request = TrainingRequest(days: [], ask: String(repeating: "a", count: 900), goal: String(repeating: "g", count: 900))
        let lines = request.userMessage(now: monday).split(separator: "\n")
        #expect(lines.first { $0.hasPrefix("They asked for") }?.count == "They asked for: ".count + TrainingRequest.maxAskLength)
        #expect(lines.first { $0.hasPrefix("Their goal") }?.count == "Their goal: ".count + TrainingRequest.maxGoalLength)
    }

    @Test func thePromptKeepsTheGuardrails() throws {
        let prompt = try #require(Prompts.text("training-ideas"))
        #expect(prompt.contains("Fat can't be lost from one chosen spot"))
        #expect(prompt.contains("GP or physiotherapist"))
        #expect(prompt.contains("You can't see inside the Fitness app or the David Lloyd app"))
        #expect(Prompts.data("training-ideas.schema", ext: "json") != nil)
    }

    // MARK: Parser

    @Test func onlyRequestedDaysAndTypesAreKept() throws {
        let request = TrainingRequest(days: [.init(date: day(1), type: .cardio), .init(date: day(4), type: .strength)])
        let reply = """
        {"note":"Fat can't be lost from one spot.","sessions":[
        \(session("2026-12-08", type: "strength")),
        \(session("2026-12-11")),
        \(session("2026-12-11")),
        \(session("2026-12-25"))]}
        """
        let ideas = try TrainingIdeasParser.parse(reply, for: request)
        #expect(ideas.sessions.count == 1)   // wrong type, extra option and unasked day dropped
        #expect(ideas.sessions[0].date == day(4))
        #expect(ideas.note == "Fat can't be lost from one spot.")
    }

    @Test func numbersAreKeptSensible() throws {
        let request = TrainingRequest(days: [.init(date: day(0), type: nil)], optionsPerDay: 3)
        let exercises = """
        [{"name":"  Plank ","sets":40,"reps":null,"seconds":99999,"each_side":false,"how_to":"Hold.","move":"plank"},
         {"name":"Burpee","sets":0,"reps":500,"seconds":30,"each_side":true,"how_to":"","move":"jumping"},
         {"name":"","sets":3,"reps":10,"seconds":null,"each_side":false,"how_to":"x","move":"squat"}]
        """
        let ideas = try TrainingIdeasParser.parse("{\"note\":null,\"sessions\":[\(session("2026-12-07", minutes: 500, exercises: exercises))]}",
                                                  for: request)
        let custom = ideas.sessions[0].session
        #expect(custom.minutes == 60)
        #expect(custom.exercises.count == 2)                 // the unnamed one is dropped
        #expect(custom.exercises[0].name == "Plank")
        #expect(custom.exercises[0].sets == 8)
        #expect(custom.exercises[0].seconds == 90 * 60)
        #expect(custom.exercises[1].sets == 1)
        #expect(custom.exercises[1].reps == 100)
        #expect(custom.exercises[1].seconds == nil)          // reps win
        #expect(custom.exercises[1].exercise.move == .other) // unknown move
    }

    @Test func nothingUsableIsAnError() {
        let request = TrainingRequest(days: [.init(date: day(0), type: .walk)])
        #expect(throws: TrainingIdeasError.nothing) {
            try TrainingIdeasParser.parse("{\"note\":null,\"sessions\":[\(session("2026-12-07"))]}", for: request)
        }
        #expect(throws: TrainingIdeasError.unreadable) { try TrainingIdeasParser.parse("not json", for: request) }
    }

    @Test func theFixtureIncludesWhatWasAskedFor() async throws {
        let request = TrainingRequest(days: [.init(date: day(2), type: nil)], optionsPerDay: 3, ask: "Kettlebell swings",
                                      goal: "burn belly fat")
        let ideas = try await FixtureTrainingIdeasService(delay: .zero).sessions(for: request)
        #expect(ideas.sessions(on: day(2)).count == 3)
        #expect(ideas.sessions(on: day(2))[0].exercises.contains { $0.name == "Kettlebell swings" })
        #expect(ideas.note?.contains("one spot") == true)
    }

    // MARK: In the plan

    @Test func aCustomSessionReplacesTheDayEverywhere() throws {
        let custom = CustomSession(title: "Spin class", type: .cardio, minutes: 45, focus: "raises your heart rate",
                                   exercises: [CustomExercise(name: "Spin class", sets: 1, seconds: 2700, howTo: "Steady.", move: "cycle")])
        #expect(CustomSession.from(json: custom.json) == custom)
        #expect(CustomSession.from(json: "") == nil)
        // A week well ahead, so the day isn't in the past ("Not recorded") whenever the tests run.
        let later = calendar.date(byAdding: .weekOfYear, value: 520, to: monday)!
        let laterThursday = calendar.date(byAdding: .day, value: 3, to: later)!
        let setup = TrainingSetup(changes: [laterThursday: .longCardio], customs: [laterThursday: custom])
        let thursday = setup.week(containing: later)[3]
        #expect(thursday.custom == custom)
        #expect(thursday.title == "Spin class")
        #expect(thursday.minutes == 45)
        #expect(thursday.tag == .watch)
        #expect(thursday.exercises(week: 1).map(\.name) == ["Spin class"])
        #expect(DayState(thursday, week: [], workouts: [], marked: []).subtitle == "45 min · raises your heart rate")
        // Cycling for 45 minutes counts it as done.
        #expect(TrainingPlanner.isDone(thursday, workouts: [WorkoutRecord(start: laterThursday, minutes: 45, activity: .cycle)], marked: []))
    }

    @Test func customStrengthRunsOnTheWatch() {
        let custom = CustomSession(title: "Bells", type: .strength, minutes: 30, focus: "full body",
                                   exercises: [CustomExercise(name: "Swing", sets: 3, reps: 12, howTo: "", move: "other")])
        let day = PlannedDay(date: day(0), kind: .strengthA, isChanged: true, custom: custom)
        #expect(WatchWorkout.plan(for: day, week: 1) != nil)
        let glance = WatchGlance.make(now: day.date, targetKcal: nil, eatenKcal: 0, planStart: monday,
                                      setup: TrainingSetup(changes: [day.date: .strengthA], customs: [day.date: custom]),
                                      marked: [], workouts: [])
        #expect(glance.custom == custom)
        #expect(glance.canStartOnWatch)
    }

    @Test func picksFillTrainingDaysFromTodayThatArentDone() {
        let dates = (0..<14).map(day)
        let schedule = TrainingSchedule(dates: dates, setup: TrainingSetup(sessions: 5), planStart: monday,
                                        workouts: [WorkoutRecord(start: day(2), minutes: 20, activity: .hiit)],
                                        marked: [], today: day(1), calendar: calendar)
        let picked = TrainingPicks.days(in: schedule, now: day(1), calendar: calendar)
        #expect(picked.first?.date == day(1))               // Monday is past
        #expect(!picked.contains { $0.date == day(2) })     // Wednesday's HIIT is done
        #expect(picked.allSatisfy { !$0.kind.isRest })
        let request = TrainingPicks.request(schedule, now: day(1))
        #expect(request?.days.first?.type == .walk)
        #expect(request?.optionsPerDay == 1)
    }
}
