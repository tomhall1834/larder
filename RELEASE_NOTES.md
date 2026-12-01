# Release notes

Newest first. Each TestFlight build gets an entry with the version, the build number (from
`tools/set-build-number.sh`) and what to try. Keep entries short and plain. The
"What to Test" box in TestFlight is copied from here.

## 1.0 (build number set at first upload)

The first build, for Tommy and his wife only, through internal TestFlight testing.

**What's in it**
- **Kitchen:** scan the fridge or freezer with a photo, or scan barcodes. The pantry is sorted by use-by date, soonest first.
- **Meal ideas:** Claude suggests dinners from what's in the pantry, using up what's oldest first. Add them to the week plan.
- **Shopping:** the list is built from the plan, minus what you already have. Send it to the Reminders list you choose.
- **Shared household:** the pantry, plan, recipes and shopping list are shared between your two phones through iCloud sharing. Food logs, goals, weight and Health data stay private to each person.
- **Today:**
  - Log food from your usuals, a meal photo (with Claude's estimate and how confident it is), a barcode, the plan, or a search of UK foods (CoFID).
  - See calories left against a safe daily target.
  - Logged food is saved to Apple Health.
- **Goal and Progress:** choose to lose 0.25, 0.5 or 0.75 kg a week. The daily target never goes below the safe minimum. Weight is shown as weekly averages.
- **Train:**
  - A weekly plan, with workouts shown as animated diagrams.
  - Fitness+ links.
  - Sessions recorded by the Watch count as done.
- **Apple Watch:**
  - See calories left and today's session in the app and on complications.
  - Start the session in the Workout app, or mark it as done.
- **Display:** light and dark mode, and iPhone Duo folded and open.

**What to test**
- **Sharing:** on phone A, create the household and invite phone B. Add a pantry item on one phone and check it appears on the other. Sync can take a minute.
- **Privacy:** log food on phone A and check it does **not** appear on phone B.
- **Fridge scan:** scan the fridge, accept the items, ask for ideas, plan one, then send the shopping list to Reminders.
- **Meal photo:** log a meal from a photo and check the estimate shows its confidence and can be edited.
- **Apple Health:** check the logged calories and macros appear there.
- **Watch:**
  - Tap Start and check the Workout app opens with today's session.
  - Tap "Mark as done" while the iPhone app is closed, then open it and check Train shows Done.
- **Duo:** fold and unfold during a recipe and during logging.

**Known gaps**
- The app icon is not designed yet.
- Fridge scans, meal photos and ideas need a Claude API key on each phone (Settings → Claude).
