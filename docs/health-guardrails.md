# Health guardrails

Larder helps with gradual, sustainable weight loss. These rules are not optional.

1. **Rate of loss:** the choices are 0.25, 0.5 (default) and 0.75 kg a week. Never allow a target faster than about 1 kg a week (NHS guidance is 0.5–1 kg a week).
2. **Calorie floor:** the daily target can never go below a minimum floor. Keep it in one constant, `CalorieTarget.minimumDailyKcal`, with a comment citing its source, and confirm it with the user before release.
3. **Recalibration:** every 2 weeks, compare the actual weekly-average trend with the plan. Adjust the target by small steps only, with the same guardrails.
4. **Language:** no shaming, no "bad foods", and no punishing streaks. Missed days are simply not logged.
5. **Estimates are estimates:** photo calorie estimates show their confidence level and can be edited. Barcode and recipe values are preferred.
6. **Medical caveat:** Goal setup tells users with a health condition to check with their GP first.
7. **Activity:** the target includes typical activity. Don't "earn" extra food from each workout.
