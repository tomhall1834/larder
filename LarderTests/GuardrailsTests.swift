import Foundation
import Testing
@testable import Larder

/// The Milestone 2 audit against docs/health-guardrails.md, one suite per rule.
@Suite("Guardrails")
struct GuardrailsTests {
    // Rule 1: rate of loss.
    @Test func onlyTheThreeRatesAreOfferedAndNoneFasterThan1kg() {
        #expect(WeightLossRate.allCases.map(\.rawValue) == [0.25, 0.5, 0.75])
        #expect(WeightLossRate.recommended == .balanced)
        #expect(WeightLossRate.allCases.allSatisfy { $0.rawValue <= CalorieTarget.maximumKgPerWeek })
    }

    // Rule 2: the floor holds even for a stored target that's below it.
    @Test func storedTargetBelowTheFloorIsRaised() throws {
        let plan = CaloriePlan(maintenanceKcal: 1_900, targetKcal: 900, floorApplied: false,
                               expectedKgPerWeek: 0.5, weeksToGoal: 10, isMaintaining: false)
        let female = GoalRecord(profile: BodyProfile(weightKg: 70, heightCm: 165, age: 40, sex: .female),
                                goalWeightKg: 65, rate: .balanced, plan: plan)
        #expect(female.dailyTargetKcal == 1_200)
        #expect(female.macros == CalorieTarget.macros(targetKcal: 1_200))
        let other = GoalRecord(profile: BodyProfile(weightKg: 70, heightCm: 165, age: 40, sex: .other),
                               goalWeightKg: 65, rate: .balanced, plan: plan)
        #expect(other.dailyTargetKcal == 1_500)
    }

    @Test func storedTargetAboveTheFloorIsKept() {
        #expect(CalorieTarget.safeTarget(1_850, sex: .male) == 1_850)
        #expect(CalorieTarget.safeTarget(1_499, sex: .male) == 1_500)
    }

    // Rule 4: language.
    @Test func goingOverIsNeutral() {
        let over = DayBalance(target: 1_800, eaten: 2_050)
        #expect(over.isOver && over.amount == 250)
        #expect(over.label == "above target")
        #expect(over.ringFraction == 1)
        let under = DayBalance(target: 1_800, eaten: 600)
        #expect(under.label == "kcal left" && under.amount == 1_200)
        #expect(abs(under.ringFraction - 1.0 / 3) < 0.001)
        #expect(DayBalance(target: 0, eaten: 100).ringFraction == 0)
    }

    @Test func fixedWordingAvoidsJudgement() throws {
        var texts = WeightLossRate.allCases.flatMap { [$0.title, $0.subtitle] }
        texts += [GoalText.caveat, GoalText.todayNote, GoalText.activeTileDetail(nil), UsualBook.logSource]
        for balance in [DayBalance(target: 1_800, eaten: 2_000), DayBalance(target: 1_800, eaten: 100)] {
            texts += [balance.label, balance.spokenLabel]
        }
        texts += [CaloriePlan.Problem.under18, .outOfRange, .goalBelowHealthyWeight(minimumKg: 55)].map(GoalText.problem)
        let plan = try CalorieTarget.plan(profile: BodyProfile(weightKg: 60, heightCm: 165, age: 40, sex: .female),
                                          goalWeightKg: 55, rate: .faster, averageActiveKcal: nil).get()
        texts.append(GoalText.summary(plan, goalKg: 55))
        for text in texts {
            #expect(GuardrailWording.avoidedWords(in: text).isEmpty, "\(text)")
        }
    }

    @Test func wordCheckCatchesTheObviousOnes() {
        #expect(GuardrailWording.avoidedWords(in: "A cheat day") == ["cheat"])
        #expect(GuardrailWording.avoidedWords(in: "You've earned it") == ["earned"])
        #expect(GuardrailWording.avoidedWords(in: "Earn it back") == ["earn"])
        #expect(GuardrailWording.avoidedWords(in: "Badge") == [])
    }

    // Rule 5: estimates keep their confidence, even through usuals.
    @Test func photoConfidenceSurvivesSavingAndLoggingAUsual() throws {
        let candidate = FoodCandidate(name: "Chicken wrap", nutrition: Nutrition(kcal: 540, protein: 38, carbs: 48, fat: 20),
                                      source: .photo(.low))
        var draft = LogDraft(candidate)
        draft.kcalOverride = 500
        let usual = try #require(UsualBook.save(draft, meal: .lunch, into: []))
        #expect(usual.confidence == "low")
        #expect(usual.fullDetail.hasSuffix("low confidence"))
        let entries = UsualBook.entries(for: usual, meal: .lunch)
        #expect(entries.map(\.confidence) == ["low"])
        #expect(entries[0].detail.contains("low confidence"))
        #expect(UsualDraft(usual).confidence == "low")
    }

    @Test func barcodeUpdateClearsAnOldPhotoConfidence() throws {
        let photo = LogDraft(FoodCandidate(name: "Flapjack", nutrition: Nutrition(kcal: 300), source: .photo(.medium)))
        let usual = try #require(UsualBook.save(photo, meal: .snack, into: []))
        let barcode = LogDraft(FoodCandidate(name: "Flapjack", nutrition: Nutrition(kcal: 280), source: .barcode))
        #expect(UsualBook.save(barcode, meal: .snack, into: [usual]) == nil)
        #expect(usual.confidence == nil)
    }

    @Test func comboPartsKeepTheirConfidence() {
        let wrap = Usual(name: "Wrap", kind: .meal, nutrition: Nutrition(kcal: 500))
        wrap.confidence = "medium"
        let tea = Usual(name: "Tea", kind: .snack, nutrition: Nutrition(kcal: 30))
        var combo = UsualDraft()
        combo.name = "Lunch"
        combo.kind = .combo
        combo.parts = [wrap.asPart, tea.asPart]
        let entries = UsualBook.entries(for: combo.makeUsual(), meal: .lunch)
        #expect(entries.map(\.confidence) == ["medium", nil])
    }

    // Rule 7: activity is information only.
    @Test func workoutsDontChangeTheTarget() throws {
        let profile = BodyProfile(weightKg: 84, heightCm: 180, age: 35, sex: .male)
        let plan = try CalorieTarget.plan(profile: profile, goalWeightKg: 78, rate: .balanced, averageActiveKcal: 400).get()
        // Today's balance is target minus eaten: there's no term for today's workout.
        let balance = DayBalance(target: plan.targetKcal, eaten: 1_000)
        #expect(balance.remaining == plan.targetKcal - 1_000)
    }
}
