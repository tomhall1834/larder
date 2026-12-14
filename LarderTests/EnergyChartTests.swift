import Foundation
import Testing
@testable import Larder

/// The day and week energy charts (Tommy, 14/12).
struct EnergyChartTests {
    private let goal = TodayGoal(profile: BodyProfile(weightKg: 92, heightCm: 183, age: 38, sex: .male),
                                 kgPerWeek: 0.5, isMaintaining: false, savedTargetKcal: 2_000, maintenanceKcal: 2_700)

    private func day(eaten: Int, active: Double?, logged: Bool = true, isToday: Bool = false, offset: Int = 0) -> EnergyDay {
        let target = CalorieTarget.today(goal, activeKcal: active)
        let date = Calendar.current.date(byAdding: .day, value: -offset, to: Calendar.current.startOfDay(for: .now))!
        return EnergyDay(date: date, balance: EnergyBalance(goal: goal, target: target, eaten: eaten),
                         logged: logged, isToday: isToday)
    }

    @Test func targetIsMaintainLessTheAimAndExerciseShowsAsAStrip() {
        let today = day(eaten: 419, active: 350, isToday: true)
        #expect(today.target == today.maintain - today.aim)
        #expect(today.noExerciseTarget != nil)
        #expect(today.exerciseAdded == 350)
        #expect(today.headline == "\((today.target - 419).formatted()) left to eat to hit your target")
        #expect(today.subline.contains("exercise has added 350"))
    }

    @Test func withoutWatchDataThereIsNoStrip() {
        let past = day(eaten: 1_500, active: nil)
        #expect(past.noExerciseTarget == nil)
        #expect(past.exerciseAdded == 0)
        #expect(past.maintain == 2_700)
    }

    @Test func aboveTargetButUnderMaintainSaysSoPlainly() {
        let past = day(eaten: 2_300, active: nil)   // target 2,150, maintain 2,700
        #expect(past.headline == "150 above target, still under maintain")
        let over = day(eaten: 2_900, active: nil)
        #expect(over.headline == "200 above maintain")
    }

    @Test func theTargetNeverGoesBelowTheSafeMinimum() {
        let small = TodayGoal(profile: BodyProfile(weightKg: 50, heightCm: 150, age: 60, sex: .female),
                              kgPerWeek: 0.75, isMaintaining: false, savedTargetKcal: 1_200)
        let target = CalorieTarget.today(small, activeKcal: 10)
        let chart = EnergyDay(date: .now, balance: EnergyBalance(goal: small, target: target, eaten: 0),
                              logged: false, isToday: true)
        #expect(chart.target >= CalorieTarget.floor(for: .female))
        #expect((chart.noExerciseTarget ?? 0) >= CalorieTarget.floor(for: .female))
    }

    @Test func theWeekAveragesWholeLoggedDaysOnly() {
        let week = EnergyWeek(days: [
            day(eaten: 2_000, active: nil, offset: 2),            // 700 under
            day(eaten: 2_400, active: nil, offset: 1),            // 300 under
            day(eaten: 0, active: nil, logged: false, offset: 3),
            day(eaten: 300, active: 200, isToday: true),
        ])
        #expect(week.counted.count == 2)
        #expect(week.averageUnder == 500)
        #expect(week.headline == "Average 500 under maintain a day")
        #expect(week.subline == "About 0.5 kg a week")
        #expect(week.maintain == 2_700)
        #expect(week.noExerciseTarget == nil)
    }

    @Test func aWeekWithNothingLoggedSaysSo() {
        let week = EnergyWeek(days: [day(eaten: 0, active: nil, logged: false, offset: 1)])
        #expect(week.headline == "Nothing logged yet")
        #expect(week.subline == nil)
    }
}
