# Health guardrails

Larder helps with gradual, sustainable weight loss. These rules are not optional.

1. **Rate of loss:** the choices are 0.25, 0.5 (default) and 0.75 kg a week. Never allow a target faster than about 1 kg a week (NHS guidance is 0.5–1 kg a week).
2. **Calorie floor:** the daily target can never go below a minimum floor. Keep it in one constant, `CalorieTarget.minimumDailyKcal`, with a comment citing its source, and confirm it with the user before release.
3. **Recalibration:** every 2 weeks, compare the actual weekly-average trend with the plan. Adjust the target by small steps only, with the same guardrails.
4. **Language:** no shaming, no "bad foods", and no punishing streaks. Missed days are simply not logged.
5. **Estimates are estimates:** photo calorie estimates show their confidence level and can be edited. Barcode and recipe values are preferred.
6. **Medical caveat:** Goal setup tells users with a health condition to check with their GP first.
7. **Activity:** changed by Tommy on 7 Dec 2026 (LARD-110). Today's target is resting energy (BMR × 1.1) plus the active energy the Watch has recorded today, less the chosen rate of loss, never below the floor or faster than 1 kg a week. Until there's Watch data that day, the saved target (built on the 4-week average) is used. The screen shows how the target is made up and says Watch estimates can run high.

## Milestone 2 audit (1 Dec 2026)

Checked item by item against the code. Tests in `LarderTests/GuardrailsTests.swift` and `CalorieTargetTests.swift`.

| Rule | Status | Where |
|---|---|---|
| 1. Rate of loss | Pass. Only 0.25, 0.5 (default), 0.75 offered; `maximumKgPerWeek = 1` caps the maths. | `WeightLossRate`, `CalorieTarget.plan` |
| 2. Calorie floor | Pass after fix. One constant with source; the plan never goes below it. **Fixed:** a stored target (older version, or changed in iCloud) is now raised to the floor when read (`GoalRecord.dailyTargetKcal`), and Today and the macros use that. | `CalorieTarget.minimumDailyKcal`, `safeTarget` |
| 3. Recalibration | Not built in Milestone 2. **Built in Milestone 3:** Progress compares the last three weekly averages with the plan every 2 weeks and suggests 100 kcal more or less, never below the floor or past 1 kg a week. Nothing changes until the person taps it. | `Recalibration`, `ProgressScreen` |
| 4. Language | Pass after fix. **Fixed:** "kcal over" on the Today ring now reads "above target", in the same colour as under. Fixed wording lives in `GoalText` and is checked against an avoided-word list (`GuardrailWording`). No streaks anywhere; missed days just have nothing logged. | `DayBalance`, `GoalText` |
| 5. Estimates | Pass after fix. Photo results show confidence and every value is editable. **Fixed:** a usual saved from a photo lost its confidence, so entries logged from it didn't show one. Usuals and combo parts now keep it, and the usual's row and edit form show it. | `Usual.confidence`, `UsualBook.entries` |
| 6. Medical caveat | Pass. Goal setup says to check with a GP; under-18s and goals below BMI 18.5 are refused. | `GoalText.caveat`, `.problem` |
| 7. Activity | Changed 7 Dec 2026 (Tommy): today's actual Watch burn is added to resting energy, less the rate of loss; floor and 1 kg cap still hold. The ring shows "Resting N + M burned today". | `CalorieTarget.today`, `TodayView` |
| Weight as weekly averages | Pass. Goal setup uses the 7-day average; no daily weigh-ins are shown anywhere. | `WeightTrend` |
| What's hidden | No daily weight, no streaks, no red or warning colours on calories or macros (bars stop at full). | `TodayView` |
