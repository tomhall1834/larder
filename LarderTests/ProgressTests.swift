import Foundation
import HealthKit
import Testing
@testable import Larder

@Suite("Progress and the two-week check-in")
struct ProgressTests {
    let calendar = TrainingPlanner.calendar
    var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 12))! }

    func weeks(_ kgs: [Double?]) -> [WeekAverage] {
        kgs.enumerated().map { index, kg in
            WeekAverage(weekStart: calendar.date(byAdding: .weekOfYear, value: index - kgs.count + 1,
                                                 to: TrainingPlanner.weekStart(for: now))!, kg: kg)
        }
    }

    @Test func weeklyAveragesGroupMondayToSunday() {
        let samples = [(0, 84.0), (1, 84.4), (7, 85.0), (8, 85.2), (30, 86.0)].map { back, kg in
            WeightSample(date: calendar.date(byAdding: .day, value: -back, to: now)!, kg: kg)
        }
        let averages = WeightTrend.weeklyAverages(samples, weeks: 8, now: now, calendar: calendar)
        #expect(averages.count == 8)
        #expect(averages.last?.kg == 84.2)
        #expect(averages[6].kg == 85.1)
        #expect(averages[5].kg == nil)
        #expect(averages.first?.weekStart == calendar.date(byAdding: .weekOfYear, value: -7, to: TrainingPlanner.weekStart(for: now)))
    }

    @Test func lossPerWeekNeedsTwoWeeksBetweenWeighIns() {
        #expect(WeightTrend.lossPerWeek(weeks([86, 85.5, 85])) == 0.5)
        #expect(WeightTrend.lossPerWeek(weeks([nil, 85.5, 85])) == nil)
        #expect(WeightTrend.lossPerWeek(weeks([84, nil, 84.4])) == -0.2)
    }

    // 2,350 maintenance, 1,800 target: plan is 0.5 kg a week.
    func review(_ kgs: [Double?], target: Int = 1_800, sex: BiologicalSex = .male) -> Recalibration.CheckIn {
        Recalibration.review(targetKcal: target, maintenanceKcal: 2_350, sex: sex, weeks: weeks(kgs))
    }

    @Test func onTrackKeepsTheTarget() {
        let checkIn = review([86, 85.5, 85])
        #expect(checkIn.outcome == .keep && checkIn.suggestedKcal == 1_800)
        #expect(checkIn.message == "Two-week check-in: your target stays the same. Progress matches the plan.")
    }

    @Test func slowerThanPlannedSuggests100Less() {
        let checkIn = review([86, 85.9, 85.8])
        #expect(checkIn.outcome == .lower && checkIn.suggestedKcal == 1_700)
        #expect(checkIn.actualKgPerWeek == 0.1)
    }

    @Test func fasterThanPlannedOrOver1kgSuggests100More() {
        #expect(review([86, 85.2, 84.4]).outcome == .raise)
        #expect(review([86, 85.2, 84.4]).suggestedKcal == 1_900)
        // Over 1 kg a week is always too fast, whatever the plan.
        let fast = Recalibration.review(targetKcal: 1_500, maintenanceKcal: 3_000, sex: .male,
                                        weeks: weeks([90, 88.9, 87.8]))
        #expect(fast.outcome == .raise)
    }

    @Test func neverSuggestsBelowTheFloor() {
        let atFloor = Recalibration.review(targetKcal: 1_200, maintenanceKcal: 1_700, sex: .female,
                                           weeks: weeks([70, 70, 69.9]))
        #expect(atFloor.outcome == .keep && atFloor.suggestedKcal == 1_200)
    }

    @Test func neverSuggestsMoreThan1kgAWeek() {
        // 2,700 maintenance, 1,650 target is 0.95 kg a week on paper; 100 less would be over 1 kg.
        let checkIn = Recalibration.review(targetKcal: 1_650, maintenanceKcal: 2_700, sex: .male,
                                           weeks: weeks([86, 86, 86]))
        #expect(checkIn.outcome == .keep && checkIn.suggestedKcal == 1_650)
    }

    @Test func noWeighInsMeansNoChange() {
        let checkIn = review([nil, nil, 85])
        #expect(checkIn.outcome == .notEnoughData && checkIn.suggestedKcal == 1_800)
    }

    @Test func checkInWordingIsNeutral() {
        for kgs: [Double?] in [[86, 85.5, 85], [86, 85.9, 85.8], [86, 85, 84], [nil, nil, 85]] {
            #expect(GuardrailWording.avoidedWords(in: review(kgs).message).isEmpty)
        }
        #expect(GuardrailWording.avoidedWords(in: review([70, 70, 69.9], target: 1_200, sex: .female).message).isEmpty)
    }

    @Test func recalibratedGoalKeepsTheGoalAndSchedulesTheNextReview() {
        let plan = CaloriePlan(maintenanceKcal: 2_350, targetKcal: 1_800, floorApplied: false, expectedKgPerWeek: 0.5,
                               weeksToGoal: 14, isMaintaining: false)
        let goal = GoalRecord(profile: BodyProfile(weightKg: 86, heightCm: 180, age: 35, sex: .male),
                              goalWeightKg: 79, rate: .balanced, plan: plan, now: now)
        let next = goal.recalibrated(to: 1_700, now: now)
        #expect(next.targetKcal == 1_700 && next.goalWeightKg == 79 && next.rate == .balanced)
        #expect(next.reviewAt == Calendar.current.date(byAdding: .day, value: 14, to: now))
        #expect(goal.recalibrated(to: 900, now: now).dailyTargetKcal == 1_500)
    }

    @Test func statsCountLoggedDaysWithoutStreaks() {
        let start = calendar.date(byAdding: .day, value: -9, to: now)!
        let dates = [0, 0, 1, 3, 9, 20].map { calendar.date(byAdding: .day, value: -$0, to: now)! }
        let days = ProgressStats.daysLogged(dates, from: start, to: now, calendar: calendar)
        #expect(days.logged == 4 && days.of == 10)
    }

    @Test func intakeVsTargetUsesLoggedDaysOnly() {
        let entries = [(now, 1_000), (now, 800), (calendar.date(byAdding: .day, value: -2, to: now)!, 1_700)]
            .map { (date: $0.0, kcal: $0.1) }
        #expect(ProgressStats.intakeVsTarget(entries, targetKcal: 1_800, calendar: calendar) == -3)
        #expect(ProgressStats.intakeVsTarget([], targetKcal: 1_800) == nil)
    }

    @Test func workoutsDoneCountsOnlyDaysSoFar() {
        let planStart = calendar.date(byAdding: .weekOfYear, value: -1, to: TrainingPlanner.weekStart(for: now))!
        let workouts = [WorkoutRecord(start: planStart.addingTimeInterval(8 * 3600), minutes: 30, activity: .strength)]
        // Last week: 5 sessions. This week Mon–Thu: strength, walk, HIIT (rest Thu).
        let result = ProgressStats.workoutsDone(planStart: planStart, setup: TrainingSetup(sessions: 5), workouts: workouts, marked: [], now: now, calendar: calendar)
        #expect(result.done == 1 && result.of == 8)
    }
}

@Suite("Steps tile")
struct StepsTextTests {
    @Test func shortFormMatchesTheDesign() {
        #expect(StepsText.short(8_412) == "8.4k")
        #expect(StepsText.short(12_000) == "12k")
        #expect(StepsText.short(640) == "640")
        #expect(StepsText.short(0) == "–")
    }

    @Test func averagesOnlyDaysWithSteps() {
        let start = Date(timeIntervalSince1970: 0)
        let days = [DayValue(date: start, value: 8_000), DayValue(date: start.addingTimeInterval(86_400), value: 0),
                    DayValue(date: start.addingTimeInterval(2 * 86_400), value: 9_000),
                    DayValue(date: start.addingTimeInterval(8 * 86_400), value: 20_000)]
        #expect(StepsText.dailyAverage(days, from: start, to: start.addingTimeInterval(7 * 86_400)) == 8_500)
        #expect(StepsText.dailyAverage([], from: start, to: start) == nil)
    }

    @Test func stepsAreRequestedFromHealth() {
        #expect(AppleHealth.readTypes.contains(HKQuantityType(.stepCount)))
        #expect(AppleHealth.readTypes.count == 12)
    }
}
