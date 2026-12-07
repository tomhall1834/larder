import Foundation
import Testing
@testable import Larder

/// LARD-110: Today's eaten and remaining calories, and which day's food counts.
@Suite struct TodayBalanceTests {
    private var london: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        return calendar
    }

    private func time(_ text: String) -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(identifier: "Europe/London")
        formatter.formatOptions = [.withFullDate, .withTime, .withColonSeparatorInTime, .withDashSeparatorInDate]
        return formatter.date(from: text)!
    }

    private func entry(_ name: String, _ kcal: Int, at text: String) -> FoodLogEntry {
        FoodLogEntry(name: name, kcal: kcal, loggedAt: time(text))
    }

    /// The failing case: the app left open past midnight kept counting yesterday's dinner.
    @Test func onlyTodaysFoodCountsAcrossMidnight() {
        let all = [entry("Carbonara", 780, at: "2026-12-06T23:59:00"),
                   entry("Weetabix", 125, at: "2026-12-07T00:01:00"),
                   entry("Toast", 200, at: "2026-12-07T23:59:59"),
                   entry("Porridge", 300, at: "2026-12-08T00:00:00")]
        let today = FoodLogDay.entries(all, on: time("2026-12-07T09:00:00"), calendar: london)
        #expect(today.map(\.name) == ["Weetabix", "Toast"])
        #expect(FoodLogDay.start(of: time("2026-12-07T23:30:00"), calendar: london)
                != FoodLogDay.start(of: time("2026-12-08T00:30:00"), calendar: london))
    }

    /// The clocks going back (25 hours) and forward (23 hours) still give one whole UK day.
    @Test func clockChangeDaysAreWholeDays() {
        let autumn = FoodLogDay.range(for: time("2026-10-25T12:00:00"), calendar: london)
        #expect(autumn.upperBound.timeIntervalSince(autumn.lowerBound) == 25 * 3600)
        let spring = FoodLogDay.range(for: time("2026-03-29T12:00:00"), calendar: london)
        #expect(spring.upperBound.timeIntervalSince(spring.lowerBound) == 23 * 3600)
    }

    @Test func remainingIsTargetMinusEaten() {
        let balance = DayBalance(target: 2720, eaten: 332 + 332)
        #expect(balance.remaining == 2056)
        #expect(balance.amount == 2056 && balance.label == "kcal left")
        let over = DayBalance(target: 1800, eaten: 2000)
        #expect(over.isOver && over.amount == 200 && over.label == "above target")
        #expect(over.ringFraction == 1)
        #expect(DayBalance(target: 0, eaten: 100).ringFraction == 0)
    }
}

/// LARD-110: today's target from today's actual Watch burn (Tommy's choice, 07/12).
@Suite struct TodayTargetTests {
    private let tommy = BodyProfile(weightKg: 120, heightCm: 198, age: 34, sex: .male)
    private var goal: TodayGoal { TodayGoal(profile: tommy, kgPerWeek: 0.5, isMaintaining: false, savedTargetKcal: 2720) }

    @Test func restingPlusTodaysBurnLessTheWeeklyLoss() {
        // BMR = 1200 + 1237.5 - 170 + 5 = 2272.5; resting = 2499.75; 0.5 kg a week = 550 a day.
        let target = CalorieTarget.today(goal, activeKcal: 640)
        #expect(target.restingKcal == 2500)
        #expect(target.activeKcal == 640)
        #expect(target.kcal == 2590)
        #expect(target.usesToday && !target.floorApplied)
        #expect(GoalText.targetLine(target) == "Resting 2,500 + 640 burned today")
        #expect(GoalText.activeTileDetail(target) == "Added to today's target")
    }

    @Test func noWatchDataUsesTheSavedTarget() {
        for active in [nil, 0.0] {
            let target = CalorieTarget.today(goal, activeKcal: active)
            #expect(target.kcal == 2720 && !target.usesToday)
        }
        #expect(GoalText.targetLine(CalorieTarget.today(goal, activeKcal: nil))
                == "From your usual activity, until your Watch records some today")
    }

    @Test func neverBelowTheFloorOrFasterThanAKiloAWeek() {
        let small = BodyProfile(weightKg: 60, heightCm: 160, age: 60, sex: .female)
        let low = CalorieTarget.today(TodayGoal(profile: small, kgPerWeek: 0.75, isMaintaining: false, savedTargetKcal: 1200),
                                      activeKcal: 20)
        #expect(low.kcal == 1200 && low.floorApplied)
        // A rate above the cap is held to 1 kg a week (1,100 a day).
        let fast = CalorieTarget.today(TodayGoal(profile: tommy, kgPerWeek: 2, isMaintaining: false, savedTargetKcal: 2720),
                                       activeKcal: 600)
        #expect(fast.kcal == 2000)
        let steady = CalorieTarget.today(TodayGoal(profile: tommy, kgPerWeek: 0.5, isMaintaining: true, savedTargetKcal: 3270),
                                         activeKcal: 600)
        #expect(steady.kcal == 3100)
    }

    @Test func todaysWordingAvoidsJudgement() {
        let texts = [GoalText.todayNote, GoalText.activeTileDetail(nil),
                     GoalText.targetLine(CalorieTarget.today(goal, activeKcal: 500))]
        for text in texts { #expect(GuardrailWording.avoidedWords(in: text).isEmpty, "\(text)") }
    }
}

/// Today's balance: in, out, the aim, and "if I eat X, burn Y" (Tommy, 07/12).
@Suite struct EnergyBalanceTests {
    private let tommy = BodyProfile(weightKg: 120, heightCm: 198, age: 34, sex: .male)

    private func balance(rate: Double = 0.75, active: Double?, eaten: Int, steady: Bool = false) -> EnergyBalance {
        let goal = TodayGoal(profile: tommy, kgPerWeek: rate, isMaintaining: steady, savedTargetKcal: 2440, maintenanceKcal: 3270)
        return EnergyBalance(goal: goal, target: CalorieTarget.today(goal, activeKcal: active), eaten: eaten)
    }

    @Test func tommysDayAtTheFasterRate() {
        let day = balance(active: 900, eaten: 1530)
        #expect(day.restingKcal == 2500 && day.activeKcal == 900 && day.burnedKcal == 3400)
        #expect(day.aimKcal == 825)
        #expect(day.balanceKcal == 1870 && day.isOnTrack)
        #expect(day.balanceText == "1,870 under · on track (aim: 825 under)")
    }

    @Test func ifIEatThisMuchBurnThat() {
        let day = balance(active: 900, eaten: 1530)
        // 2,500 + 825 − 2,500 resting = 825 active.
        #expect(day.activeNeeded(toEat: 2500) == 825)
        #expect(day.burnText(toEat: 2500) == "Burn 825 active to stay on track. You've done 900 so far ✓")
        #expect(day.burnText(toEat: 3000) == "Burn 1,325 active to stay on track. 425 more to go")
        #expect(day.activeNeeded(toEat: 1600) == 0)
        #expect(day.burnText(toEat: 1600) == "Your resting burn covers it: no exercise needed to stay on track")
        // The stepper starts at what keeps you on track, never below the safe minimum.
        #expect(day.suggestedEat == 2600)
        #expect(day.eatRange.lowerBound == 1500)
    }

    @Test func overAndSteadyAreSaidPlainly() {
        let over = balance(active: 200, eaten: 3000)
        #expect(over.balanceKcal == -300)
        #expect(over.balanceText == "300 over · aim: 825 under")
        let steady = balance(active: 500, eaten: 2000, steady: true)
        #expect(steady.aimKcal == 0)
        #expect(steady.balanceText == "1,000 under · keeping steady")
        for text in [over.balanceText, steady.balanceText, over.burnText(toEat: 2500), EnergyBalance.tradeText] {
            #expect(GuardrailWording.avoidedWords(in: text).isEmpty, "\(text)")
        }
    }

    @Test func noWatchDataUsesAUsualDay() {
        let day = balance(active: nil, eaten: 1000)
        #expect(day.activeKcal == nil && day.restingKcal == 3270 && day.burnedKcal == 3270)
    }
}
