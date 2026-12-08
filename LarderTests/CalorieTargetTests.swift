import Foundation
import Testing
@testable import Larder

struct CalorieTargetTests {
    let man = BodyProfile(weightKg: 85, heightCm: 180, age: 35, sex: .male)
    let woman = BodyProfile(weightKg: 60, heightCm: 165, age: 40, sex: .female)

    private func plan(_ profile: BodyProfile, goal: Double, rate: WeightLossRate = .balanced,
                      active: Double? = nil) throws -> CaloriePlan {
        try CalorieTarget.plan(profile: profile, goalWeightKg: goal, rate: rate, averageActiveKcal: active).get()
    }

    @Test func bmrUsesMifflinStJeor() {
        #expect(CalorieTarget.bmr(man) == 1_805)
        #expect(CalorieTarget.bmr(woman) == 1_270.25)
    }

    @Test func maintenanceUsesHealthActivityWhenThere() {
        #expect(CalorieTarget.maintenance(man, averageActiveKcal: nil) == 1_805 * 1.375)
        #expect(CalorieTarget.maintenance(man, averageActiveKcal: 450) == 1_805 * 1.1 + 450)
        #expect(CalorieTarget.maintenance(man, averageActiveKcal: 0) == 1_805 * 1.375)
    }

    @Test func eachRateTakesOffTheRightAmount() throws {
        #expect(try plan(man, goal: 80, rate: .steady).targetKcal == 2_210)
        #expect(try plan(man, goal: 80, rate: .balanced).targetKcal == 1_930)
        #expect(try plan(man, goal: 80, rate: .faster).targetKcal == 1_660)
        #expect(try plan(man, goal: 80).maintenanceKcal == 2_480)
    }

    @Test func weeksToGoalAtTheChosenRate() throws {
        let result = try plan(man, goal: 80)
        #expect(result.expectedKgPerWeek == 0.5)
        #expect(result.weeksToGoal == 10)
        #expect(!result.floorApplied)
    }

    @Test func neverBelowTheFloor() throws {
        let result = try plan(woman, goal: 55, rate: .faster)
        #expect(result.targetKcal == 1_200)
        #expect(result.floorApplied)
        #expect(result.expectedKgPerWeek == 0.5) // slower than the 0.75 chosen
    }

    @Test func floorIsSexSpecificAndSaferWhenUnknown() {
        #expect(CalorieTarget.floor(for: .female) == 1_200)
        #expect(CalorieTarget.floor(for: .male) == 1_500)
        #expect(CalorieTarget.floor(for: .other) == 1_500)
    }

    @Test func noProfileEverGetsATargetUnderTheFloorOrFasterThan1kg() throws {
        for sex in BiologicalSex.allCases {
            for weight in stride(from: 50.0, through: 200, by: 15) {
                for age in [18, 30, 50, 80] {
                    for rate in WeightLossRate.allCases {
                        let profile = BodyProfile(weightKg: weight, heightCm: 160, age: age, sex: sex)
                        guard case .success(let result) = CalorieTarget.plan(
                            profile: profile, goalWeightKg: 48, rate: rate, averageActiveKcal: nil) else { continue }
                        #expect(result.targetKcal >= CalorieTarget.floor(for: sex))
                        #expect(result.expectedKgPerWeek <= CalorieTarget.maximumKgPerWeek)
                    }
                }
            }
        }
    }

    @Test func goalAtOrAboveCurrentWeightMaintains() throws {
        let result = try plan(man, goal: 85)
        #expect(result.isMaintaining)
        #expect(result.targetKcal == result.maintenanceKcal)
        #expect(result.weeksToGoal == nil)
    }

    @Test func refusesAGoalBelowAHealthyWeight() {
        #expect(CalorieTarget.minimumHealthyWeight(heightCm: 165) == 50.4)
        let result = CalorieTarget.plan(profile: woman, goalWeightKg: 50, rate: .balanced, averageActiveKcal: nil)
        #expect(result == .failure(.goalBelowHealthyWeight(minimumKg: 50.4)))
    }

    @Test func refusesUnder18sAndNonsense() {
        var teen = man
        teen.age = 16
        #expect(CalorieTarget.plan(profile: teen, goalWeightKg: 80, rate: .balanced, averageActiveKcal: nil) == .failure(.under18))
        var tall = man
        tall.heightCm = 18 // metres typed as cm
        #expect(CalorieTarget.plan(profile: tall, goalWeightKg: 80, rate: .balanced, averageActiveKcal: nil) == .failure(.outOfRange))
    }

    @Test func macrosMatchTheDesignSplit() {
        #expect(CalorieTarget.macros(targetKcal: 2_050) == MacroGrams(protein: 138, carbs: 215, fat: 71))
    }

    @Test func ageFromBirthday() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 30))!
        #expect(CalorieTarget.age(birth: DateComponents(year: 1990, month: 12, day: 1), on: now, calendar: calendar) == 35)
        #expect(CalorieTarget.age(birth: DateComponents(year: 1990, month: 11, day: 30), on: now, calendar: calendar) == 36)
    }
}

struct WeightTrendTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func day(_ offset: Double, _ kg: Double) -> WeightSample {
        WeightSample(date: now.addingTimeInterval(-offset * 86_400), kg: kg)
    }

    @Test func averagesTheLastSevenDaysOnly() {
        let samples = [day(0, 84), day(2, 85), day(6, 86), day(8, 90), day(12, 91)]
        #expect(WeightTrend.currentAverage(samples, now: now) == 85)
    }

    @Test func usesTheMostRecentWeekWhenThereAreNoNewWeighIns() {
        let samples = [day(20, 80), day(22, 81), day(30, 95)]
        #expect(WeightTrend.currentAverage(samples, now: now) == 80.5)
    }

    @Test func nothingWithoutWeighIns() {
        #expect(WeightTrend.currentAverage([], now: now) == nil)
    }
}

struct GoalDraftTests {
    /// The weight typed last time comes back when Health has no recent weigh-ins (Tommy, 08/12).
    @Test func savedWeightComesBackWithoutHealth() {
        let profile = BodyProfile(weightKg: 118.4, heightCm: 198, age: 34, sex: .male)
        guard case .success(let plan) = CalorieTarget.plan(profile: profile, goalWeightKg: 100, rate: .recommended,
                                                           averageActiveKcal: nil) else { Issue.record("no plan"); return }
        let goal = GoalRecord(profile: profile, goalWeightKg: 100, rate: .recommended, plan: plan)
        var draft = GoalDraft()
        draft.fill(from: HealthSnapshot())
        draft.fill(from: goal)
        #expect(draft.weight == "118.4")
        // Health's 7-day average still wins when there is one.
        var fresh = GoalDraft()
        var health = HealthSnapshot()
        health.weights = [WeightSample(date: .now, kg: 117.0)]
        fresh.fill(from: health)
        fresh.fill(from: goal)
        #expect(fresh.weight == "117")
    }

    @Test func fillsBlanksFromHealthButKeepsWhatsTyped() {
        var draft = GoalDraft(weight: "90")
        draft.fill(from: .sample)
        #expect(draft.weight == "90")
        #expect(draft.height == "180")
        #expect(draft.sex == .male)
        #expect(!draft.age.isEmpty)
    }

    @Test func parsesCommaDecimals() {
        let draft = GoalDraft(weight: "84,5", goal: "78", height: "180", age: "35", sex: .male)
        #expect(draft.profile?.weightKg == 84.5)
        #expect(draft.goalKg == 78)
    }

    @Test func noProfileUntilEverythingIsThere() {
        #expect(GoalDraft(weight: "84", goal: "78", height: "180", age: "35", sex: nil).profile == nil)
        #expect(GoalDraft(weight: "84", goal: "78", height: "", age: "35", sex: .male).profile == nil)
    }

    @Test func floorWordingSaysTheSlowerRate() throws {
        let result = try CalorieTarget.plan(profile: BodyProfile(weightKg: 60, heightCm: 165, age: 40, sex: .female),
                                            goalWeightKg: 55, rate: .faster, averageActiveKcal: nil).get()
        #expect(GoalText.summary(result, goalKg: 55).hasPrefix("Raised to the safe minimum, so you'd lose about 0.5 kg a week"))
    }
}
