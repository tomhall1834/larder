# Decisions

## 1. Shared household data: Core Data + NSPersistentCloudKitContainer for the shared store, SwiftData for private data

*Decided 30 Nov 2026. Status: chosen, not yet proven. The two-Apple-ID spike (roadmap, Milestone 0) still has to confirm it once the paid developer account is active.*

### The need

Tommy and his wife both edit the **pantry, week plan, recipes and shopping state** from their own phones. **Food logs, goals, weight and Health data** stay private to each person.

So we need a CloudKit **shared zone** (CKShare): the owner's household records live in their private database, and the other person sees and edits them through their shared database.

### What the current SDK supports (checked against Xcode 27.2, iOS 27.2 SDK)

- **SwiftData:** `ModelConfiguration.CloudKitDatabase` only offers `.automatic`, `.none` and `.private(_:)`. There's no shared-database option and no API to create or accept a `CKShare`. SwiftData can't do household sharing by itself.
- **Core Data, `NSPersistentCloudKitContainer`:** full sharing support since iOS 15. A store description can use `databaseScope = .shared`. The container has `share(_:to:)`, `acceptShareInvitations(from:into:)`, `persistUpdatedShare(_:in:)`, `fetchParticipants(matching:into:)` and `fetchShares(matching:)`. It works with `UICloudSharingController` and SwiftUI's `ShareLink` / `CKShare` transfer for invites.
- **CloudKit `CKSyncEngine`** (iOS 17+): handles the sync loop for any database, shared included, but we would write all of the record mapping, zone set-up, conflict handling, and share creation and acceptance ourselves.

### Options

| | Shared store | Private store | Effort | Risk |
|---|---|---|---|---|
| **A. Core Data (NSPersistentCloudKitContainer) for household, SwiftData for private** | Core Data, two store files (private and shared scope) mirrored by the container | SwiftData with `.private` CloudKit | Medium: Apple does the mirroring and sharing, we write `NSManagedObject` models for 4–5 entities | Low: well-trodden, Apple sample code ("Sharing Core Data objects between iCloud users") |
| B. SwiftData everywhere + CKSyncEngine for household | SwiftData local store, synced by our own CKSyncEngine code | SwiftData with `.private` CloudKit | High: record ↔ model mapping, change tracking, conflicts, share lifecycle | Medium: lots of hand-written sync code to get right and test |
| C. Core Data for everything | Core Data | Core Data | Medium | Low, but gives up SwiftData where it works fine |
| D. Wait for SwiftData sharing | — | — | — | Not in the SDK; can't plan around it |

### Decision: A

- **Household data** (pantry items, week plan, recipes, shopping state, and a `Household` root) lives in a Core Data model managed by `NSPersistentCloudKitContainer`, with **two stores**: the private scope (households you own) and the shared scope (households you've joined). The `Household` root object is what we share; everything household-owned hangs off it so it lands in the same share zone.
- **Private data** (food logs, usuals, goals, weight trend, check-ins) stays **SwiftData** with `.private` CloudKit, as CLAUDE.md asks.
- Both follow the CloudKit rules: every attribute optional or defaulted, no unique constraints, relationships optional with inverses.
- Both sit behind the `LARDER_CLOUDKIT` build setting (same pattern as Day Skipper). With `NO`, both use local stores only and signing needs no team.
- Views get household data through a small store layer (`HouseholdStore`), so screens don't talk to Core Data directly and previews can use in-memory data.

### Why not B

CKSyncEngine would keep one persistence framework, but for two people and a few hundred records the hand-written sync, conflict and share code is the riskiest part of the app, and `NSPersistentCloudKitContainer` already does all of it. If SwiftData gains shared-database support later, moving the household entities over is a contained change behind `HouseholdStore`.

### Consequences

- Done in Milestone 1a: `PantryItem` is now a plain value type stored as `PantryItemEntity` in the Core Data household model (`Larder/Models/Household/HouseholdSchema.swift`, built in code). `HouseholdStore` opens both stores (`Household-private.sqlite`, `Household-shared.sqlite`) with history tracking and remote-change notifications always on, so `LARDER_CLOUDKIT = YES` only adds the CloudKit container options. New items are assigned to the store of the current household, which is what sharing needs.
- Swift 6 strict concurrency: `NSManagedObject` isn't `Sendable`. Keep the view context on the main actor and do background work with `perform` on a background context, passing `NSManagedObjectID`s across.
- The app needs `CKSharingSupported = YES` in Info.plist and must handle share acceptance (`windowScene(_:userDidAcceptCloudKitShareWith:)` via a scene delegate adaptor) once CloudKit is on.
- A person can be in one household at a time. Leaving = the participant removes themselves from the share (`purgeObjectsAndRecordsInZone` for their local copy); the owner can stop sharing.

### Spike to run (needs the paid account)

1. Turn on `LARDER_CLOUDKIT`, create the `iCloud.com.tommyhall.Larder` container.
2. Phone A (owner) creates a household and a pantry item, invites phone B (second Apple ID) with `UICloudSharingController`.
3. Phone B accepts, sees the item, edits it; phone A sees the edit. Both add items at the same time.
4. Phone B leaves; check its local copy is removed and phone A keeps the data.
5. Check private food logs on each phone never appear on the other.

## 2. Meal ideas, recipes and "Cooked it" (Milestone 1b)

*Decided 30 Nov 2026.*

- **Short ideas first, the full recipe on open (LARD-72; replaces "one call gives whole recipes").** Whole recipes made the ideas call about 1,850 output tokens and 13 s on a phone. Ideas now come back short: a title, a one-line pitch, the time, kcal, the pantry items used and anything to buy (`Services/Prompts/meal-ideas.*`). Opening an idea, or adding it to the plan, asks for its ingredients and method (`Services/Prompts/recipe-detail.*`, spend kind "Full recipes"). The full recipe replaces the short idea and is saved with the saved ideas, so it's fetched once. Plan entries always hold full recipes. Structured outputs, then every field is checked again in `IdeasParser` and `RecipeDetailParser`.
- **Pantry references.** Claude sees the pantry as `[p1] Chicken thighs, 6, fridge, use within 1 day`, soonest use-by first, and names the item each ingredient comes from. Unknown ids are dropped. If an item has gone since, the app falls back to matching by name and picks the item to use first.
- **"Have" and "Buy" are worked out live** against the current pantry, not stored, so they stay right after a scan or a "Cooked it".
- **Recipes are stored in the household store** (`Recipe` entity, ingredients and method as JSON text) only once they're in the plan, so both phones see the same plan. Unplanned ideas live for the session only. A recipe is deleted when nothing plans it any more.
- **"Cooked it" asks first.** It converts units where they compare (g/kg, ml/l, counts) and suggests what's left; anything it can't compare (20 g from "1 pack" of butter) is left alone and marked "Check this one". Nothing changes until the person taps "Update pantry".
- **Week = today plus six days**, not Monday to Sunday, so the plan always looks forward. Reordering swaps days; "Move to" swaps with whatever is planned there, so nothing is lost.
- **Calorie numbers are Claude's rough estimate**, shown as "~650 kcal each". They aren't used for any target yet (Milestone 2 will decide how, with the health guardrails).

## 3. Shopping list and Reminders (Milestone 1c)

*Decided 30 Nov 2026.*

- **The list lives in the shared household store** (`ShoppingItem`), so both phones see the same list and ticks. Reminders is a convenience on top, not the source of truth.
- **Built from the plan, kept in step by a diff** (`ShoppingPlanner`, `ShoppingDiff`). It covers this week's uncooked meals from today, adds amounts up across meals (6 eggs + 3 eggs), takes off what the pantry has where units compare, and rounds whole things up. Anything in the pantry whose amount can't be compared counts as covered. Plan items still needed are updated, plan items no longer needed go, swiped-away ones stay hidden, and typed-in or ticked items are never touched.
- **Aisles are a keyword list**, checked in a fixed order so "chicken stock" is Cupboard rather than Fresh. No Claude call needed.
- **Ticking = into the pantry.** A ticked item becomes a pantry item (fridge for fresh and chilled, freezer, cupboard), with no use-by date. Unticking takes it back out. "Clear" removes ticked items from the list only.
- **Reminders rules** (`ReminderPlanner`): one reminder per item to buy, marked "Added by Larder" in its notes. Larder only edits or removes reminders it made, and never removes ticked ones, so reminders you type yourself are safe (CLAUDE.md). Ticked in Reminders → bought in Larder; ticked in Larder → ticked in Reminders. A reminder you delete in Reminders isn't made again. Items are linked by the reminder's external identifier, which is the same on every device.
- **The Reminders list is chosen per phone** (list ids differ between devices) and remembered in UserDefaults. After the first "Send to Reminders", the Shop tab syncs whenever it opens.
- **Known risk:** if both phones sync the same tick at the same moment, before CloudKit has passed the "bought" state across, the item could be added to the pantry twice. Worth watching once sharing is on.

## 4. Goal, calorie target and private data (Milestone 2a)

- **Private store:** goals (`GoalRecord`) and food logs (`FoodLogEntry`) are SwiftData models in `Larder/Models/Health/PrivateModels.swift`, every property defaulted, no unique constraints. With `LARDER_CLOUDKIT = YES` they sync to the person's own private database in a **separate container, `iCloud.com.tommyhall.Larder.Private`**. Core Data's household mirroring and SwiftData both use the default `com.apple.coredata.cloudkit.zone`, and neither lets us pick the zone, so sharing one container would put two stores' records in the same zone. The second container is in `CloudKit.entitlements`; it needs creating in the developer portal when the account is active.
- **Calorie target** (`CalorieTarget`, tested in `LarderTests/CalorieTargetTests.swift`):
  - Resting energy: Mifflin–St Jeor from the 7-day average weight, height, age and sex ("Other" uses the midpoint).
  - Maintenance: BMR × 1.1 (digesting food) + average daily active energy from Apple Health over the last 4 weeks, counting only days with data and only if there are at least 7. Without that, BMR × 1.375 (lightly active).
  - Target: maintenance − rate × 7,700 kcal / 7, rounded to 10. Rates 0.25 / 0.5 / 0.75 kg a week, hard cap 1 kg.
  - Floor: `CalorieTarget.minimumDailyKcal` = 1,200 (women) / 1,500 (men, and "Other"), confirmed by Tommy on 30 Nov 2026 (Harvard Health Publishing; NICE treats very low-calorie diets as needing supervision). When the floor applies, Goal setup says so and shows the slower rate it means.
  - Refused: goals under BMI 18.5 for the height (says the lowest goal it will plan), under-18s, and out-of-range numbers.
  - Macros: 27% protein, 42% carbs, 31% fat, matching the Today design.
  - Each save adds a `GoalRecord` with `reviewAt` 14 days later, for the 2-weekly review in Milestone 3.
- **Apple Health** (`HealthService.swift`): asks only for the CLAUDE.md types (read weight, height, date of birth, sex, active and basal energy, workouts; write dietary energy, protein, carbs, fat). HealthKit doesn't reveal read permission, so every read falls back to nil and Goal setup asks for the number instead. "Exercise" on Today is today's workout minutes, since Exercise Time and the Move goal aren't on the permitted list. Activity is shown for information only; it never adds to the day's target.
- Goal setup opens as a sheet, which is compact width even unfolded, so it stays one column there.

## 5. Logging food (Milestone 2b)

- **CoFID:** `Larder/Resources/cofid-2021.json` is trimmed from the 2021 integrated dataset on gov.uk ("1.3 Proximates" sheet): code, name, group, kcal, protein, fat and carbohydrate per 100 g (per 100 ml for alcoholic drinks, groups Q*). "Tr" (trace) is stored as 0, "N" (not measured) as missing. 2,854 foods, 282 KB. Rebuild with `tools/cofid/extract.py` (stdlib only, no openpyxl). Open Government Licence v3.0; credited in Settings and under the search box.
- **Search:** every typed word must start a word in the food name (singular or plural, accents ignored). Names starting with the first word rank first, then "average" entries, then shorter names. Searched foods are logged in grams.
- **Photo estimates:** Claude vision with `Services/Prompts/food-photo.txt` and its schema. The reply is validated and clamped (max 5,000 kcal; negative values become 0), and an unknown confidence counts as **low**. The result always shows its confidence and the components seen, every number can be edited (macros follow an edited kcal in proportion), and portions are ½, 1 or 1½.
- **Barcodes:** Open Food Facts nutriments, per serving if the label has one, otherwise per 100 g (kJ converted to kcal if that's all there is).
- **From the plan:** one serving of anything planned today with `kcalPerServing`. The ideas prompt doesn't give macros, so those are 0 for now.
- **Apple Health:** each entry is saved as dietary energy plus any macros with a sync identifier (`FoodLogEntry.healthID`), so deleting an entry on Today (long press) removes its Health samples too. Logging never waits on Health; if writing is refused the entry is still kept.

## 6. Usuals (Milestone 2c)

- **Private, not household.** Usuals are what *you* eat, so they live in the private SwiftData store (`Usual`) next to food logs, not in the shared Core Data store. "Cooked it" is a household action, but it saves the recipe as a usual only for the person who tapped it.
- **No unique constraints**, as CloudKit needs. Duplicates are avoided in code: saving matches on the name (ignoring case, accents and spaces) and updates the existing usual; cooked recipes match on the recipe ID first.
- **Combos** keep a snapshot of their parts as JSON, not a relationship to other usuals. Editing or deleting a snack later doesn't silently change a combo, and CloudKit doesn't have to keep a many-to-many relationship in step. Logging a combo writes one entry per part, so Today and Apple Health show what was actually eaten.
- **One tap logs straight away** (chips on Log food and the + on Your usuals). A mistaken tap is undone by deleting the entry on Today, which also removes it from Health.
- **"Save as a usual"** is on by default for photo and barcode entries (as the design says) and off for search and the plan. Log food shows the four most-used usuals as chips; the design shows four.
- **Today report:** the design's Today screen *is* the intake report (target, eaten, activity, macros, logged list, note), and it was built in 2a/2b. 2c adds "From your usuals" entries and "Save as a usual" on logged items. There's no separate end-of-day report in the designs, so none was built.

## 7. Fitness+ links and starting workouts on the Watch (1 Dec 2026)

**Question:** can a Larder plan session link to a specific Apple Fitness+ workout, or only open the app? And how does "Start on Watch" work without our own watchOS app?

**What I found**

- **No public link to a specific Fitness+ workout.** Apple documents no URL, universal link or API for opening one. The Developer Forums thread on Fitness+ metadata (thread 775322) got the Apple DTS reply that there's no public way to look a workout up, and to file feedback. SharePlay sharing is in-app only. I didn't find any `fitness.apple.com` workout link format, and I won't guess one.
- **Opening the Fitness app is possible, but undocumented.** The Fitness app (`com.apple.Fitness`) declares the URL schemes `fitnessapp` and `fitnessapp-settings` (read from its Info.plist in the iOS 18.1 and 26.5 simulator runtimes). `fitnessapp://` opened Fitness on my iPhone Duo simulator (iOS 27.2). It's not an Apple-documented API, so it could stop working; App Review allows opening another app's URL scheme.
- **Recognising a finished Fitness+ workout is possible.** HealthKit workouts carry `HKMetadataKeyAppleFitnessPlusSession` (and, from iOS 18.2, `HKMetadataKeyAppleFitnessPlusCatalogIdentifier`). We already read workouts, so no new permission is needed.
- **"Start on Watch" without a watch app: WorkoutKit.** From the iOS 27.2 SDK: `CustomWorkout(activity:location:displayName:warmup:blocks:cooldown:)` with `IntervalBlock`/`IntervalStep`/`WorkoutStep(goal:displayName:)`, wrapped in `WorkoutPlan(.custom(...))`. On iPhone, the SwiftUI modifier `.workoutPreview(_:isPresented:)` shows Apple's sheet that sends it to the Workout app on the Watch; `WorkoutScheduler.shared.schedule(_:at:)` (after `requestAuthorization()`) adds it to the Watch's schedule. `openInWorkoutApp()` is watchOS only. iOS 17+, so fine with our iOS 18 minimum. `HKHealthStore.startWatchApp(with:)` was rejected because it needs our own watchOS app.

**Decision**

- **Fitness+ sessions** in the plan name the type and length (e.g. "HIIT · 20 min"), and **"Open Fitness+"** opens the Fitness app with `fitnessapp://`. If that fails, Larder says "Open the Fitness app and choose a 20-minute HIIT workout" instead of failing silently. No links to specific workouts.
- **"Start on Watch"** builds a WorkoutKit custom workout (one step per exercise, with rest between sets, or a timed walk or cycle) and shows `.workoutPreview`. Larder's own watchOS app is not needed.
- **Done** comes from Apple Health: a workout of the right kind that day ticks the session (Fitness+ ones by the metadata key), or the person taps "Mark as done".
- Revisit if Apple publishes a Fitness+ API.

## 8. Training plan and Progress (Milestone 3)

- **Plan:** fixed weekly templates for 3, 4 or 5 sessions (Monday start), so hard days (strength, HIIT) are never next to each other, Sunday into Monday included. Sessions get a little harder over an 8-week block (2 sets, then 3, then 2 more reps). Not generated by Claude: it's simple, predictable and testable, and needs no API key.
- **Missed sessions** move to a later rest day this week if that keeps hard days apart and leaves a rest day; otherwise they're dropped with no catch-up and no penalty ("Not recorded", never "missed" or "failed").
- **Storage:** `FitnessPlanRecord` (sessions a week, start date) and `SessionMark` ("Mark as done") in the private SwiftData store, CloudKit-compatible. Training is personal, like goals and food logs.
- **Health:** workouts (with the Fitness+ metadata key), active energy and weight over the last 9 weeks. **Step count** was added to the read types, with Tommy's OK on 1 Dec 2026, for the design's "Steps avg" tile (the average of this week's days that have steps). CLAUDE.md's Health list is updated to match. Existing installs get the Health permission sheet again, because a new type was added.
- **Check-in:** every 14 days from the goal's `reviewAt`. Compares the change in weekly average over the last 3 weeks with the plan's rate (±0.2 kg a week counts as on track) and suggests 100 kcal more or less. Never below the floor or past 1 kg a week on paper. "Use" saves a new `GoalRecord`; "Keep" or "OK" moves the review on 2 weeks.

## 9. Larder Watch app, v1 (LA-5, 1 Dec 2026)

Tommy asked for a Watch app; Design approved this plan on 1 Dec 2026. The WorkoutKit sheet in section 7 stays as the iPhone path.

- **Scope:** one glance screen (calories left and today's session), complications (circular, rectangular, inline, corner), **Start** and **Mark as done**. No food logging, no weight trend, nothing from the shared household store.
- **Start:** the Watch builds the same WorkoutKit plan as the iPhone (`Shared/WatchWorkout.swift`) and calls `openInWorkoutApp()`, so Apple's Workout app records it. Larder doesn't run its own workout session. Fitness+ days say to start in the Fitness app on the iPhone.
- **Sync: WatchConnectivity, not CloudKit**, so it works without the paid account.
  - iPhone to Watch: `updateApplicationContext` with a small private `WatchGlance` (day, target, eaten, today's session and status, plan week). It's rebuilt from the private store whenever a goal, a log, the plan or a mark changes, when the app opens, and at midnight.
  - Watch to iPhone: `transferUserInfo` with a `WatchMark`, queued until the phone gets it. The iPhone saves a `SessionMark` and the glance updates.
  - Targets, the calorie floor and the plan are worked out on the iPhone only; the Watch displays them.
- **Stale day:** a glance from an earlier day isn't shown. The Watch and complications say "Open Larder on your iPhone" instead.
- **Complications** read the latest glance from the App Group `group.com.tommyhall.Larder`, and add a timeline entry at midnight so yesterday's numbers drop off.
- **Code:** `Shared/` (glance model, training plan, WorkoutKit builder) is compiled into the iPhone app, `LarderWatch` (watchOS 11) and `LarderWatchWidgets`. Colours come from the same asset catalogue as the iPhone app.
- **Needs a real Watch:** complications on a real face and their refresh, the hand-off to the Workout app, `transferUserInfo` while the phone app is closed, and battery.

## 10. Plan my week (LARD-74)

- **The draft is kept in memory until Accept.** `WeekDraftModel` holds it, and Cancel or closing the sheet drops it, so the shared plan is never half-written. Accept fetches any short ideas' full recipes first, all at once. If one fails, nothing is saved.
- **Fill order:** meals cooked before, then saved ideas for the current pantry, then one streamed Claude call (short ideas) for whatever is left. Within each, meals using the soonest use-by stock go first, on the earliest days (`WeekDrafter`, tested).
- **Ratings (LARD-75, section 11):** thumbs-up meals are drafted first, then unrated meals cooked before. Thumbs-down meals are never drafted or offered in Swap, but can still be picked by hand.
- **No repeats:** a meal isn't drafted twice in the week, or if it was cooked in the last 7 days, unless it's locked or picked by hand. Titles are compared after `RecipeMatching.normalised`, which ignores brackets and plurals.
- **Stock per day:** each day's "Uses" and "Buy" lines take off what earlier days in the draft use, by the same rules as "Cooked it". Short ideas have no amounts yet, so they **claim** every item they use for the rest of the draft (LARD-76): a later day that needs it shows it under "Buy". A saved idea whose stock is all claimed isn't drafted; that day goes to Claude instead.
- **The Claude call for the gaps** (LARD-76) gets only the stock the draft hasn't claimed (the whole pantry if that's nothing), and is told the meals share one kitchen across the week, so it uses each item in one meal unless there's clearly enough for more. The shopping list itself comes from the accepted plan via `ShoppingPlanner`, which adds the whole week up against the pantry.
- **Servings:** a meal cooked before at different servings is planned as a scaled copy with a new id, so the original keeps its amounts.
- **Regenerate** clears unlocked days and asks Claude to avoid what was there. A repeat is only used if nothing new comes back, so no day is left empty because of it.

## 11. Meal ratings and household model versions (LARD-75, 2 Dec 2026)

Tommy chose option (b) on 2 Dec 2026: "optional one-tap rating after Cooked it".

- **Rating:** thumbs up or down, no stars. It shows under "Cooked it" on the recipe once a meal is cooked (today or an earlier day), is optional and skippable, and can be changed or cleared later from the recipe. The Earlier list on Plan shows a small thumbs icon.
- **Stored on the recipe, shared:** an optional `rating` string on `RecipeEntity` in the shared household store, so both phones see it. Setting it updates every copy of the same meal (same id or same normalised title), because planned meals are copies.
- **Effects:** Plan my week drafts thumbs-up meals, then unrated ones, never thumbs-down ones unless picked by hand. Meal ideas send thumbs-down titles to Claude as "never suggest these or close variations", and drop any that come back anyway.
- **Model versions:** the household Core Data model is built in code, so it can't use a bundled `.xcdatamodeld` for lightweight migration. `HouseholdSchema.makeModel(version:)` builds each version; version 2 only adds `Recipe.rating`. Before loading, `migrateIfNeeded` checks each store's metadata, finds which version it is, and migrates it one step at a time with an inferred mapping model, then replaces the store. Existing meals become unrated.
- **CloudKit:** an optional attribute is an additive change, which CloudKit allows. The development schema will pick it up on the next sync; production needs a schema deploy, which needs Tommy's OK.
- **Tests:** `MealRatingTests` builds a real version 1 SQLite store and migrates it, and checks the rating is saved, changed, cleared and shared, and the draft order.

## 12. Screen stays on while cooking (LARD-77, 3 Dec 2026)

- **On** when a recipe opens (`isIdleTimerDisabled`). **Off** when the recipe closes, when the app goes to the background, when the sun button is tapped, or after 2 hours.
- **Coming back to the app** with the recipe still open turns it on again, unless the person turned it off with the sun or the 2 hours ran out. Cooking often means switching to a timer or music and back.
- **One hold per open recipe** (`IdleTimerHold`): the screen stays on while any recipe wants it, because opening a recipe from Swap shows the new one before the old one closes.
- The optional "larger text for the step you're on" from the ticket isn't built yet; the recipe has no step-by-step mode to hang it on.

## 13. Ask for a recipe (LARD-78, 3 Dec 2026)

- **Same fast format as meal ideas** (LARD-72): 3 short options (title, pitch, time, kcal, difficulty, pantry ids used, things to buy), streamed with thinking off and the system prompt cached. Own prompt and schema (`Services/Prompts/recipe-ask.*`) because the job differs: options for the dish asked for, using the pantry where it fits rather than forcing it in. Difficulty is Easy, Medium or Harder; anything else is dropped. Spend shows as "Asked recipes".
- **Opening an option** fetches its full recipe once with the existing recipe-detail call, and the full recipe replaces the option in the saved ask. From there, Add missing and Cooked it work as for any idea; Add to plan is on the card.
- **Saved asks** (`AskCache`, a file on this phone, last 20): keyed by the ask with case, accents, punctuation and filler words ("give me a recipe for") ignored, plus servings. Not keyed by pantry: "what you have" and "what to buy" are worked out live from each option's pantry ids, so a saved ask stays right after shopping. More options asks Claude for 3 not already listed and saves them with the rest.
- **Not food:** the prompt returns no options, and the screen says to ask for a dish. Asks are capped at 120 characters. Disliked meals aren't filtered here, because the person asked for that dish by name.
- **Health guardrails:** calories stay rough estimates shown as "~", as everywhere; asking doesn't change any target.

## 14. Meal types and guiding Plan my week (LARD-79, 3 Dec 2026)

- **Meal types:** every recipe and idea has `mealTypes` (breakfast, lunch, dinner, snack). Claude returns `meal_types` in both idea and ask schemas. Recipes saved before this are back-filled once from the title (`MealTypeRules.guess`): egg dishes fit all three, porridge and the like are breakfast, sandwiches and salads lunch, anything unknown lunch and dinner. Household model version 3 adds the field as an optional comma-separated string (additive, CloudKit-safe).
- **Slots:** Plan my week drafts any mix of breakfast, lunch and dinner, with days or single meals switched off. A slot only takes recipes that fit it, from saved meals and from Claude. Picking by hand still shows everything, fitting meals first, with "not usually a breakfast" on the rest.
- **Guide:** "use" ingredients (the pantry's soonest use-by items offered as chips, or typed), "avoid" ingredients, styles (Thai, Italian, Mexican, Indian, comfort, quick, light, veggie) and a free-text note. Avoids are hard rules: a meal mentioning one is never drafted, swapped in or offered to pick, and Claude is told "never use, not even a little". Use and style matches weight the choice; liked meals still come first.
- **Remembered:** the last guide is kept with the options. "Always start with these" saves standing likes, merged into every new week's guide.
- **Claude gaps:** one request per slot, each with the meal type and the guide's lines.

## 15. Plan tab by day, moving meals, and missed meals (LARD-80, 3 Dec 2026)

- **No meal tabs:** a card per day with breakfast, lunch and dinner rows. Unfolded, the order offered "a 7-column grid, or a day list with a detail panel"; I chose the day list with meal ideas as the right-hand panel, so plan and ideas stay side by side (CLAUDE.md) and nothing gets squeezed into 130 pt columns.
- **Moving** (`PlanMoves.moveTo`): to any day and slot, swapping with what's there. A missed meal from a past day never pushes another meal into the past: that one goes to the next free day for its slot, and if the week is full the move isn't offered.
- **Not cooked?** shows the oldest planned meal from the last 3 days that isn't marked cooked. Move to today, Pick a day, Cooked it (opens the recipe, where Cooked it back-dates as in LARD-70), or Skip it (kept in the history as "Not cooked", off the banner).
- **Stock and shopping:** every move saves and then rebuilds the shopping list from the plan, so what each day claims follows the meals. A move warns first if it makes something fresh go off before the new day (fine on the old day, past its use-by on the new one); things already past their date aren't blamed on the move.

## 16. Recipe step timers (LARD-82, 3 Dec 2026)

- Times are found in the step text on the phone (`StepDurations`), so no prompt change or API cost, and old recipes get timers too. A range counts down the lower figure.
- Timers are stored in UserDefaults on this phone: they're not household data.
- Background finishes use a local notification with the bundled chime. Notification permission is asked on the first timer.
- No Live Activity for now: it needs a new iPhone widget extension and its signing, which isn't a quick add.

## 17. Plan my week plans a real shop (LARD-83, 4 Dec 2026)

Tommy: the draft only suggested meals from what was in, so there was no real shopping list, and lunches were full meals.

- **One call for the whole week** (`Services/Prompts/week-plan.*`), replacing one call per meal type. Claude uses what's in first (soonest use-by earliest), then plans meals worth shopping for, using each bought ingredient in two or three of them (about 12 to 18 things for seven dinners). Streamed, thinking off, effort medium. Spend shows as "Week plans".
- **Favourites:** at most 3 meals cooked before, only 1 of them a breakfast or lunch. Saved ideas are no longer drafted (they were made to avoid shopping); they're still in Swap and Pick a meal.
- **Lunches** are quick (20 minutes asked, over 30 refused), either leftovers or two or three simple ones repeated.
- **Leftovers** are only from the dinner the night before, one lunch per dinner. The lunch is an ordinary recipe with nothing to buy ("Leftovers: …"), and the dinner is saved at double the servings, so no data model change. Swapping or removing the dinner renames or empties the lunch. Leftovers never count as a favourite.
- **Draft screen** shows the week's shop (how many things, which are used more than once) before Accept. It's from Claude's short "buy" names; the shopping list proper is still built from the full recipes.
- This replaces section 10's fill order and gap call.

## 18. Question cards and remembered preferences (LARD-84, 4 Dec 2026)

- **Cards before drafting,** one per screen: lighter meals, cuisines, fish and veggie, weeknight and weekend time, size of shop, use or avoid. "Draft now" is on every card. Pre-filled with last time's answers.
- **Tweaks on the draft** (Lighter, Quicker, More veggie, Smaller shop, More variety) change an answer and redo the unlocked meals, which costs another Claude call.
- **Remembered on this phone** (UserDefaults, with the other draft options). Not shared with the household yet: that needs a household model change.
- "Always start with these" is gone, because everything is remembered; what was saved with it is merged in once.
- **Lighter** is about the meals (about 400 to 550 kcal a dinner serving, "never skimpy"). It changes nobody's calorie target.

## 19. Calories, logging what you eat, and more choice (LARD-86, 4 Dec 2026)

- **Calories a serving** ("~650 kcal") show on recipes, ideas, plan rows, the draft, Swap, Pick a meal and Tonight. Prompts now always ask for an estimate.
- **Cooked it adds to your calories by default.** The switch is remembered if turned off, and you choose how many servings you had (half steps, up to 4). It's only your own food log, on the day it was eaten, and Undo removes it. Recipes carry no protein, carbs or fat, so only calories count from a cooked meal.
- **More choice:** 16 cuisines and 11 kinds of meal. Meat, fish and other proteins cycle through either, wanted and left out; left out is a hard rule like Avoid.
- **The Plan my week sheet keeps its bar:** iOS 27 was tucking Cancel away after a scroll, so minimising is switched off there.

## 20. Protein, carbs and fat on recipes (LARD-87, 4 Dec 2026)

- **Claude estimates them** with the full recipe (`recipe-detail`): grams a serving, alongside the calories. Short ideas don't carry them, so the ideas calls cost no more. Values outside 0 to 300 g are dropped.
- **Household model version 4** adds `proteinG`, `carbsG` and `fatG` to Recipe: doubles defaulted to 0 (meaning not known), like `kcalPerServing`. Additive and lightweight-migrated; existing recipes keep calories only. CloudKit's development schema picks the fields up on sync; production needs a schema deploy, which needs Tommy's OK.
- **Shown** under the calories on the recipe. **Logged** with Cooked it (times servings eaten), saved to Health with the calories, and copied to usuals, leftovers and "planned today" in Log food.

## 21. Four tabs, and swapping a meal in one tap (LARD-88, 89, 90, 5 Dec 2026)
- **Tabs.** Today (home), Week, Larder, Shop. Today holds the private tracking (calories, macros, Apple Health, logged food) plus today's meals and session, and Settings. Week holds each day's breakfast, lunch, dinner and exercise, Plan my week, training settings and Progress. Larder is the pantry, with a "Use soon" filter (next 3 days, or past the date), scan and ideas. Shop is unchanged. The Kitchen and Train tabs are gone; their parts moved to these. Tab names saved by older builds open their new home.
- **Training on the Week tab.** The meal week runs from today for seven days; the training plan runs Monday to Sunday. `TrainingSchedule` lays each training week over the meal days, so a session shows under the right day either side of a Monday. Training records stay private to the phone.
- **Swap straight away.** Every planned meal has a swap button on Week and Today, not only on the recipe. The sheet shows your meals (liked, cooked before, saved ideas, none cooked in the last week or planned this week) and Claude's ideas; tapping one replaces the meal at once. A short idea from Claude goes into the plan immediately and its full recipe is written in the background and filled in place (the plan entry keeps its id); the row says "Writing the recipe…" meanwhile. If that fails, the recipe screen writes it when opened.
- **Type what you fancy.** Both swap sheets (the plan and Plan my week) have a text box. What's typed goes to Claude as "They asked for", which beats the pantry-first rule and the week's preferences, and isn't filtered by them. It's capped at 120 characters, like recipe asks.

## 22. Changing the exercise plan, and a Fitness tab (LARD-91, 92, 7 Dec 2026)
- **Log food** moved from Today's header to a full-width bar pinned above the tab bar, like the main action on Week and Larder.
- **Preferences.** Sessions a week (3 to 5), the days you can train, and HIIT with Fitness+ on or off (off swaps it for a brisk walk). Saved on the private `FitnessPlanRecord` (two new defaulted fields, so a lightweight, CloudKit-compatible change). The week is built by searching every way of placing the sessions on the allowed days: hard days never back to back (next Monday included), at least one rest day, as close to the usual week as possible, strength days furthest apart. If the days can't hold everything, a walk goes first, then the long session, then HIIT; strength stays. The usual settings give exactly the old week. No Claude call: it's deterministic and tested.
- **Rebuild applies from today.** Each plan record's settings apply from the day it was saved, so rebuilding changes today onwards and leaves past days, done sessions and Progress as they were. Where the settings change mid-week, a hard day straight after an old hard day becomes a walk.
- **One day by hand.** Any day from today on has a swap button (Today, Week and Fitness, and "Change" on the workout screen). The sheet offers every session or rest, and says when a choice sits next to another hard day; it's allowed, as the person knows how they feel. Saved as a private `SessionChange` (new model, defaulted, no unique constraints); "Back to the plan" removes it. Missed sessions don't move onto a rest day the person chose. Rebuilding clears changes from today on (the dialog says how many).
- **Fitness tab** is back, last of five, for viewing the week and next week and the settings. Exercise still shows on Today and Week. Unfolded, the settings sit beside the weeks. The old "train" tab name opens it.

## 23. Your own exercises, and Claude picking exercises for a goal (LARD-93, 7 Dec 2026)
- **No catalogue access.** iOS has no way for other apps to browse Fitness+ workouts, and the David Lloyd app has no public interface for other apps, so Larder can't search either. Instead you type the exercise, class or app workout by name, and Claude builds the session around it.
- **Ask Claude for one day.** The change-session sheet has a "What do you fancy?" box: three sessions come back for that day, any type, including anything named. If the next or previous day is hard, Claude is asked to prefer something easier unless you asked otherwise; the sheet still flags hard days together.
- **Goal and kit.** The Fitness tab keeps "What do you want to work on?" and "What can you use?" (saved on the plan record; they don't change the week's shape). "Pick my exercises" asks Claude for one session for each training day from today to the end of next week that isn't done, keeping each day's type, so hard days stay apart. Nothing changes until "Use these".
- **Guardrails in the prompt** (`training-ideas.txt`): fat can't be lost from one chosen spot, said kindly when a goal targets one area; beginner-friendly amounts by plan week with easier options; only the kit they have; check with a GP or physiotherapist if pain, injury, a condition or pregnancy is mentioned; never talk about calories burned or making up for food. Replies use structured output and are validated: only the days asked, the type asked, numbers clamped, at most 10 exercises.
- **Storage.** A custom session is JSON on the private `SessionChange` (`customJSON`, defaulted), so it's a lightweight, CloudKit-compatible change. Its type maps to the plan's session types for spacing, Apple Health matching (a 45-minute ride counts a cardio day) and icons. The Watch gets it in the glance and starts the same exercises; HIIT and cardio sessions run on the Watch only where WorkoutKit supports the activity.

## 24. A bundled recipe book and exercise library, so Claude is used less (LARD-94, 7 Dec 2026)
- **Why.** Tommy asked (07/12) for recipes and exercises packaged with the app, so it isn't calling Claude for everything, with a Refresh that adds more and drops rejected ones.
- **Recipe book.** 37 starter recipes for two (breakfasts, lunches, dinners), written once by Claude for Larder and bundled as `recipe-book.json` (source table in `tools/make_recipe_book.py`; no recipe sites). Calories and macros a serving are estimates, shown with "~" like Claude's.
- **Shared.** The household's additions and removals live on the `Household` record (model v5: `bookAddedJSON`, `bookRemoved`), so both phones see the same book. The bundled recipes aren't stored. At most 150 additions are kept.
- **Refresh** asks Claude for 4 dinner and 2 lunch ideas (two calls at once), avoiding everything already in the book and anything taken out or thumbed down. Ideas arrive short; the full recipe is written the first time one is planned and kept in the book.
- **Taken out.** "Not for us" (swipe) takes a recipe out for both of you, with "Put back". A thumbs down after cooking keeps it out too.
- **Used first.** Plan my week fills open meals from favourites, then the book, then asks Claude only for what's left (often nothing). Swap sheets show your meals and the book before "New ideas from Claude".
- **Exercise library.** 108 exercises with how-to, easier options, kit, muscles and level (`exercise-library.json`, from `tools/make_exercise_library.py`). The change-session sheet searches it as you type and builds three sessions on the phone; "Pick my exercises" fills the coming days from it; Claude is a button away for anything else. Sessions use only the kit you said (read from "What can you use?", e.g. "David Lloyd" means gym, machines and pool), harder moves only from plan week 3, and a balanced spread (legs, push, pull, hinge, core) led by your goal. A goal aimed at one spot gets the same kind note as the Claude prompt.
- **Claude's exercises are kept** (private `SavedExercise`), so naming one again finds it without Claude. Their kit isn't known, so they're only used when named, never picked automatically.

## 25. Cook from what's in, and several photos in one scan (LARD-95, 96, 7 Dec 2026)
- Plan my week has a "Plan from" choice: a full week (as before) or what's in. The Larder tab's "Plan meals" button opens it set to what's in.
- What's in counts amounts. Each meal takes its ingredients (scaled to the servings) off a running stock, so 6 eggs make one omelette, not an omelette and a frittata. Amounts that don't compare (cloves of a pack of garlic) take one ordinary use. Claude's short ideas have no amounts yet, so each takes half of what it uses, or all of it when three uses or fewer are left.
- A meal counts as "from what's in" if it uses at least two kitchen items (fewer for very short recipes) and needs at most 3 things bought (`StockPlanner.maxBuy`); not having enough of something counts as buying it.
- Known meals (cooked before, saved ideas, the recipe book) go first, dinners then lunches then breakfasts, scored by soonest use-by. Claude fills what's left, told the same rules and that fewer meals is the right answer when the food runs out. Meals nothing fits are left free with "Add back", not filled with meals needing a big shop.
- Scan takes any number of photos (camera one at a time, or up to 10 from Photos). Each is read separately and at the same time; the same thing in two photos is added up when the units compare (6 + 4 eggs, 500 g + 1 kg rice), otherwise listed twice. The location picker sets where the next photo is, so the fridge and freezer can go in one scan; "Move all to…" fixes a scan started on the wrong place. Overlapping photos would double count, so the screen says to take each shelf once.

## 26. "I've got this" on things to buy (LARD-97, 7 Dec 2026)
- Anything a recipe or a Plan my week card says to buy has an "I've got this" option, for food bought and never scanned. It adds the item to the larder at the amount the recipe needs (one of it for Claude's short ideas, which have no amounts), placed by aisle like a ticked-off shopping item.
- Because it's a real larder item, the meal, the rest of the draft, Cook from what's in and the shopping list all count it as in. A short idea's buy list drops it and uses the new item instead. The plan's shopping list is updated straight away; anything added by hand to the shopping list stays.
- It's a menu rather than a single tap, so a stray tap doesn't add food. Taking it back out is done on the Larder tab as usual.

## 27. Tommy's notes of 7 Dec: drafting speed, larder picks, clearing the week, extra sessions (LARD-98 to 101)
- LARD-98: drafting from a big larder took about 4 s on the main thread, so the screen froze and taps queued up. Ingredient matching normalised every larder name again for every ingredient; the normalised names are now cached (a `Mutex`-guarded dictionary, cleared past 5,000 names), and the draft takes about 0.2 s. Tapping Draft shows a spinner first and ignores a second tap.
- LARD-99: "Clear" beside Plan my week takes this week's uncooked meals out of the plan (cooked meals stay), after a confirmation, with Undo for 10 seconds. The shopping list follows the plan as before.
- LARD-100: Plan my week's first page shows the larder, soonest use-by first, to pick what must be used (it feeds the existing "use these" guide, so meals using them rank first and Claude is told). Both swap sheets have the same picker and "Meals with these": known meals that use everything picked, then Claude's. A recipe's Buy menu offers similar larder items ("Use chicken breast" for chicken thighs), matched on a shared main word; choosing one changes that recipe (in the plan if planned).
- LARD-101: several sessions in a day. A new private SwiftData model, `ExtraSession` (all properties defaulted, CloudKit-safe, lightweight migration), holds added sessions; the plan's own session is unchanged. "Add another session" on Today and Week day cards, and in every session's context menu; added sessions show as "ALSO" rows (Fitness too) with their own swap, remove and done. Done is a hand tick, or an Apple Health workout of the right kind that day not already used by the plan's session.
- The freeze Tommy saw opening exercise from the Week tab didn't reproduce in the simulator; the phone's report shows the main thread busy in SwiftUI layout. The drafting fix removes the one heavy main-thread job found; if it happens again we need the exact steps.

## 28. From what's in, Claude goes first (LARD-102, LARD-103, 7 Dec 2026)
- LARD-102: the app froze opening Progress from the Week tab. The `navigationDestination(isPresented:)` link was bound to a flag in scene storage and restored at launch, which looped. Ideas, Progress and the recipe book now use value-based `navigationDestination(item:)` backed by view state.
- LARD-103: planning from what's in, Claude now plans every open meal from the current larder first. Cooked-before meals, saved ideas and the recipe book fill only meals Claude leaves, and still work offline. Tommy wanted the first draft to match Regenerate, which already did this. A full-week plan still uses known meals first, to save on Claude (LARD-94).

## 29. Today's target from today's burn, and the day moving on at midnight (LARD-110, 7 Dec 2026)
- Tommy reported eaten against remaining looked wrong. With his phone's data, the arithmetic was right: the gap was a planned meal not yet marked as cooked (planned meals only count once cooked or logged). He also expected exercise to count.
- Found while checking: the Today tab fixed its day when it was first made, so with the app open past midnight yesterday's food still counted as eaten. Today now moves on at midnight, when the app comes back to the front, and on a clock or time zone change.
- Tommy chose (07/12) to use today's exact burn: target = BMR × 1.1 + active energy the Watch has recorded today − the rate of loss, never below the floor and never faster than 1 kg a week. With no Watch data that day, the saved target (4-week average) is used. This replaces guardrail 7 ("don't earn food from workouts"); `docs/health-guardrails.md` is updated. Trade-offs, told to Tommy: the target starts low each morning and rises through the day, and Watch estimates can run high.

## 30. Duplicate workouts and water (LARD-111, LARD-109, 7 Dec 2026)
- **Duplicates (LARD-111):** a Health workout that doesn't count automatically towards an open planned session, but looks like it, is offered as a replacement: "You had a planned easy run today. Replace it with this run?" with Replace, Keep both and Not now.
  - "Similar" is defined once, in `WorkoutMatch.isSimilar`: the same kind of activity, the same day, and a length within 30% of the planned one.
  - The choice is kept on the phone (`WorkoutDecisions`, next to the Health data it's about). Replace ticks the planned session off and shows the workout's own minutes and calories under it. Keep both shows it separately.
  - Calorie totals aren't affected: today's target uses the day's total active energy from Health, never per workout, so nothing is counted twice.
- **Water (LARD-109):** private `WaterEntry` records (a new private model, defaulted fields), written to Apple Health as dietary water. Tommy's ticket adds dietary water to the Health write types, so existing installs see the Health permission sheet once more.
  - The default target is 2,000 ml (the NHS suggests 6 to 8 glasses), changeable from 1,000 to 5,000 ml.
  - Pace is spread evenly from 07:00 to 21:00. A nudge shows when you're 250 ml or more behind, at most 3 times a day and at least 2 hours apart.
  - The background reminder is off by default.
  - Using bio age figures for the target waits on the LARD-108 decision.

## 31. Resting burn: keep the formula (7 Dec 2026)
- On Tommy's phone, the Watch's Resting Energy averaged about 2,720 a day over 4 weeks (median 2,800). The Mifflin–St Jeor formula gives 2,270 (120 kg, 198 cm, 34, male), or 2,500 with 10% for digestion.
- Tommy chose to keep the formula, as the Watch may overestimate. The Body Hub data (LARD-108, on hold) may measure resting metabolism; if it does, use it to set this figure.
- Health had no weigh-ins in the last 9 weeks, so the two-weekly Progress review has nothing to compare against until Tommy logs some.

## 32. Workout breakdown and quick add (LARD-113, LARD-114, 7 Dec 2026)
- Tapping a workout from Apple Health (the Watch, Fitness+ or another app) opens its breakdown: time, active and total energy, distance and pace, average and highest heart rate, climb, a minute-by-minute heart-rate chart and time in five zones. The training day screen lists the day's Health workouts that counted for the plan under "Recorded in Apple Health"; the Today Exercise tile opens that screen.
- This needs four more Health read types: heart rate, and walking/running, cycling and swimming distance. CLAUDE.md's list predates Tommy's request. Health asks for them once, on Today's Connect button; if refused, the breakdown shows what the workout list already had and says where to allow them.
- Zones use an estimated maximum of 208 − 0.7 × age (Tanaka, Monahan & Seals 2001), split at 50/60/70/80/90%.
- Quick add: a one-screen quiz (how you take tea and coffee, then tick drinks and snacks you have most weeks) saves each as a snack usual. Calories come from the bundled CoFID table for an approximate everyday portion, so nothing new is bundled. There's no oat drink in CoFID, so the quiz points to brand search for it.
- Today has a Snacks & drinks card: one-tap buttons for the 8 most-used snack usuals (long press logs to another meal), Undo for 8 seconds, and search, barcode or photo for anything else.

## 33. Ask Claude in food search, and Prep & bake (LARD-115, LARD-116, 7 Dec 2026)
- Food search: when CoFID and Open Food Facts don't have it (sourdough, say), "Can't find it? Ask Claude" returns up to 3 likely foods per 100 g or ml, starting at a typical portion. They're estimates, so like photo estimates they show their confidence and the amount can be changed (guardrails, rule 5). Prompt and schema in `Services/Prompts/food-lookup.*`; Sonnet, low effort; spend shows as "Food lookups".
- Prep & bake is a section on the Week tab (Tommy chose it over a sixth tab). A batch is a shared household record (schema 6, a `Batch` entity linked to Household and Recipe, all optional with inverses, lightweight migration from 5). Tommy chose the full flow:
  - Plan a batch: what, the day, how many portions, fridge/freezer/cupboard. Claude suggests 3 ways (the existing recipe-ask prompt) and writes the one picked for that many portions (recipe-detail).
  - Its missing ingredients go on the shopping list like a planned meal's.
  - Made it: portions, where, use-by (fridge 2 days, FSA leftovers advice; freezer "best by" 3 months; cupboard 4 days for bread), and what it used from the larder. It becomes a larder item (unit portions, source `batch`, which older app versions read as manual). Undo for 10 seconds.
  - Made batches show under "Made and ready"; Plan it puts "From the freezer: …" into a meal slot with nothing to buy, and Cooked it takes the portions out of the larder.

## 34. Haiku for light Claude calls (LARD-121, 07/12/2026)
- Food lookups, meal idea outlines and asked-for recipe outlines use Claude Haiku 5.5 (`claude-haiku-5-5`). Full recipes, week plans, fridge scans, meal photos and exercise sessions stay on Sonnet 5.5. The split lives in `ClaudeConfig.model(for:)`.
- Price: Haiku 5.5 is $0.10 in / $0.50 out per million tokens for prompts up to 100,000 tokens, against Sonnet's $2 / $10 (platform.claude.com pricing page, checked 07/12). Those three kinds were about 40% of calls on Tommy's phone, so the monthly bill should drop by roughly a quarter to a third. Measure on the phone after a week.
- Differences handled: Haiku turns thinking off with `{"type": "disabled"}` (Sonnet's `between_tools` is a 400 on Haiku), and Haiku has no server-side refusal fallback, so the `fallbacks` field and beta header go only with Sonnet requests.
- If idea quality drops noticeably, move `.mealIdeas` and `.recipeAsk` back to Sonnet in one line.

## 35. First run (LARD-127, from the UX audit, 07/12/2026)
- Four skippable screens before Today: what Larder does (with the Claude key note and an optional key field until the proxy, LARD-122, exists), Apple Health, goal (opens the existing goal sheet), and fill the larder (fridge scan, or the quick-add quiz). "Skip all" at any point; the last step lands on Today.
- Shown only on a phone with no larder items and no goal, so Tommy's and existing phones skip it; `welcome.done` in UserDefaults marks it seen. `-LarderWelcome` (DEBUG) forces it.
- The step is SceneStorage, so it survives fold and unfold. Unfolded, the picture sits beside the words.

## 36. 0.75 kg a week stays open to everyone (Tommy, 08/12/2026)
- The UX audit asked whether the fastest pace should be offered only above a BMI threshold, with a health note, for a public release. Tommy chose to keep 0.25, 0.5 (default) and 0.75 kg a week for everyone. The existing guardrails still apply: nothing faster than about 1 kg a week, and the daily target never goes below the safe minimum floor.

## 37. Style C and the new tab bar (LARD-135, 08/12/2026)
- Tommy chose direction C ("Pantry Label") on Design's canvas. Colours: ground F4EEDD, card FBF8EE, ink 1B2A41, accent A82B25, muted 4A586C, tint E9DFC4, with 8 pt corners and 1.5 pt ink borders on cards and secondary buttons. They replace the old tokens in place, so every screen changed at once.
- Dark mode isn't in the canvas, so I derived it from the same family: ground 121A28, card 1B2638, cream ink F4EEDD, accent E46A62 with navy text on it. Every text pair is at least 4.5:1. Design to confirm.
- Type: DM Serif Display for titles, DM Sans for everything else, bundled from Google's fonts repository under the SIL Open Font License (Tommy OK'd the download, 08/12). Every size is relative to a text style, so Dynamic Type still works. `Font.dm(_:)` and `Font.serif(_:)` live in `Design/Typography.swift`.
- Tabs: Week, Larder, Today (centre, biggest), Fitness, Settings, drawn by the app (`StyleCTabBar`) at the bottom, folded and unfolded. Above the tab bar sits a row of quick actions for each tab (`QuickActionBar`), and each screen handles its own actions with `onQuickAction`. Shop is now a Larder | Shopping list switch inside Larder (LARD-136 refines it). Settings is a tab and holds the goal. Progress opens from a card at the top of Fitness. The round header buttons are gone: the recipe book and Clear the week sit below the Week list.

## 38. The spice rack (LARD-140, 08/12/2026)
- Staples are pantry items with a `staple` status (Have, Low, Out) in the shared household store, schema version 7, so both phones see the same rack. Nil means an ordinary item. Staples never show in the fridge, freezer or cupboard lists and are never deducted by Cooked it.
- Out puts the staple on the shopping list under a new Staples aisle, as a plan item, so it comes off again when marked Have. Ticking it off sets the staple back to Have instead of adding a new item; unticking sets it back to Out. Older app versions read the Staples aisle as Other.
- Recipes show staples (Claude's staple flag, or anything in the rack) in a "Check you have" group with Have it or Need it. One marked Have isn't asked about again until it's marked Low. Cooked it asks "Anything running low?" with the recipe's rack items as chips.
- "Which of these do you keep?" is asked the first time the Spice rack chip opens with nothing in it, rather than in Welcome, because the household is already past onboarding.
- Staples aren't sent to Claude in the pantry list: it assumes salt, oil and spices anyway.

## 39. Notifications (LARD-139, 08/12/2026)
- Five kinds, each switchable in Settings, Notifications: water behind pace (+250 ml, +500 ml), a planned meal not logged (Log it, Not today; dinner adds Cooked it), food to use up the morning before (Plan it), plan next week on Sunday at 17:00 (Plan my week), and the morning of a training session (Start). Water stays off until turned on, as before; the others are on once iOS permission is given.
- All local notifications, planned by a pure `NotificationPlanner` for today and tomorrow, and planned again each time the app comes to the front or goes to the back. Nothing between 21:00 and 07:00; at most 5 a day, meals first, water last.
- +250 ml, +500 ml and Log it run without opening the app. Cooked it, Plan it, Plan my week and Start open the app on the right tab. Plan it opens Plan my week, because planning needs the screen.
- If Health refuses a write while the phone is locked, the entry is saved in the app and its Health write is retried once on the next open (`HealthSync`). Logging never depends on Health.

## 40. The app is called Stockfit (LARD-134, 08/12/2026)
- The name people see is Stockfit, on the phone, Watch and widgets and in every sentence that names the app. "Larder" stays as the tab and the word for the food you keep, so "the Larder tab" and "Nothing in the larder" are unchanged.
- The repo, targets, bundle ids, App Group, logs and stored keys keep "Larder" until the paid account, so nothing on the phones moves or resets.
- Reminders made earlier are marked "Added by Larder", and the app finds its own reminders by that marker. The marker stays, so it never mistakes those reminders for ones the person made.
- The icon (option A, a serif S on navy with a red bar) waits for Design's art.

## 41. Stockfit Plus screens, behind a flag (LARD-142, 08/12/2026)
- Built: the paywall (£39.99 a year, £4.99 a month, 2-week trial), Trial started, Settings › Subscription, Invite friends, what a friend sees when they open the link, and the Plus allowance (300 AI actions a month). These are the canvas page "Subscribe and share", in style C.
- Stub data only (`PlusStub`). Nothing charges anyone or talks to a server. StoreKit 2 with Family Sharing and the Claude proxy wait for the paid account. In debug builds the screens are switched on in Settings › About ("Show Plus screens (preview)") or with `-LarderPlusPreview`.
- The rules are pure and tested (`Plus`): a friend counts after logging on 3 days, +1 week each, at most +4; the trial is 14 days plus earned weeks.
- Before the reward logic goes live, check it against Apple's App Review Guidelines on referrals and incentives. That review hasn't been done.

## 42. Lists clear the tab bar (08/12/2026)
- The quick actions and tab bar are drawn over each tab, and each tab gets a bottom inset of their measured height. A List or Form inside a NavigationStack (Settings, Larder, Week, Shopping list) ignored that inset, so `clearOfTabBars()` adds the same height as a bottom content margin. Before this, the last rows of Settings sat under the tab bar.

## 43. Always "Log it"; unplanned food comes out of the larder (Tommy, 08/12/2026)
- Every meal action says "Log it", never "Cooked it". A planned meal with a recipe opens the recipe's sheet (now titled "Log it"), which logs the calories and updates the larder; that applies to lunch and breakfast too, not only dinner. A meal already taken out of the larder logs in one tap. Meal notifications follow the same rule: "Log it" opens that meal's sheet.
- Logging food that wasn't planned (search, barcode, Claude by name) shows "From your larder" in Log food when it matches something there: the same barcode first, otherwise the name. Each row can be changed before logging, as in the sheet. Photo estimates are plated meals, so they're left out. Staples are never taken off.
- One-tap usuals take off only what compares (grams against grams, a portion of something counted). Snacks' Undo puts it back. Usuals saved from a cooked recipe take nothing, because cooking already did.

## 44. Snacks are a card with the meals; logged cards add more (Tommy, 08/12/2026)
- Today has four cards: breakfast, lunch, dinner, and snacks and drinks. The separate snacks section with its one-tap chips has gone. One-tap usuals live in Log food, which now shows all of them, most used first. The quick-add quiz is still in Welcome and Usuals.
- Tapping a card with something logged, or its "Logged" tick, opens Log food for that meal. It lists what's logged for that meal today first (delete with Undo, save as a usual), then the usuals and the ways to add more. The Logged list at the bottom of Today has gone.
- Today and Fitness scroll clear of the tab bar, like the lists (§42).
- In Log food, tapping a usual asks how many (1 to 10, kcal shown) and stays open, so it appears under Logged today. Each one is its own entry. The same thing logged more than once is one line with − and +: + logs another now, − takes the latest back. Photo estimates aren't grouped. + and − (and Delete, and its Undo) change the larder too, but only for things from the cupboard (usuals, search, barcode) that are in the larder, and only where the amounts compare. Snacks are often bought out, so nothing found means nothing changes. Meals, photos and estimates never touch it here.

## 45. Past days on Today; the last 7 days on Week (Tommy, 09/12/2026)
- Today has ‹ and › in the title band, a calendar to pick a day (up to a year back), and a sideways swipe. The title reads Today, Yesterday or the weekday. The shown day lives in `TodayNavigation` at the app's root, so it survives fold and unfold, and goes back to today after 30 minutes away.
- A past day shows that day's meals, logs and target (the saved target: past Watch burn isn't used). Today's balance sheet is only for today.
- Anything logged from a past day goes in on that day, at the meal's usual time (breakfast 08:00, lunch 13:00, snack 15:00, dinner 19:00), and goes to Health with that date. + on a logged row copies it a minute after the last one.
- 0 kcal food (black coffee, tea, water) can be logged.
- Week opens with LAST 7 DAYS: a bar per whole day before today, the target as a line. Blue up to the target and ink stripes above it, so the two differ by pattern as well as colour, never red (guardrails, rule 4). Wording: "within target", "above", "not logged"; no streaks. The target is the goal in force that day. Tapping a day opens it on Today.

## 46. Side rail unfolded; one press state for every button (LARD-145, LARD-144, Design 09/12/2026)
- Unfolded (regular width), the five tabs sit in a side rail on the left: Week, Larder, Today (the red circle) and Fitness from the top, Settings at the bottom. Folded keeps the bottom bar. This replaces the LARD-81 rule that the bar stayed at the bottom in both. Size classes only. The TabView keeps its place in the view tree and the tab is in SceneStorage, so the tab and each screen's state survive fold and unfold. Quick actions stay at the bottom of the content.
- `PressableButtonStyle` (`.pressable`) is the one press state: 0.97 scale and 0.7 opacity over 0.12 s, and a light tap on press (tabs use their own selection tick). Reduce Motion keeps the dim and drops the scale. `.styleCFilled` and `.styleCOutline` use the same `PressEffect`.
- `.plain` and `.borderless` button styles are banned, and tap gestures may only focus a field. `ButtonStyleLintTests` reads the source and fails if either comes back. Buttons in Lists, Forms, toolbars and alerts keep the system highlight.

## 47. Brand search uses Open Food Facts' search service (Tommy, 09/12/2026)
- The old `cgi/search.pl` page now answers busy times with a "users with an account" page (503), so brand search failed about one time in three. Brand search asks `search.openfoodfacts.org/search` first (answers in `hits`, brands as tags like `xx:Bundaberg`) and only falls back to the old page. If both fail, the message says search is busy and suggests asking Claude. Barcode lookups are unchanged.

## 48. Light status bar on the navy band; Return searches; Log food leads with search (Design LARD-145, Tommy, 09/12/2026)
- The status bar is always light (`UIStatusBarStyleLightContent`), and the navy band fills the top inset and, when unfolded, the camera column's trailing inset. Full-screen views without a band (Scan, Welcome) use `navyStatusArea()`. Content stays clear of the camera column: that gap is the safe area, not padding.
- The quick action bar fades content above it, and spans the full width when unfolded.
- Return in Log food searches CoFID at once; if nothing matches and none of your usuals do, it searches brands too.
- Log food puts the search, scan and photo methods first; logged items and usual chips come last. Unfolded, methods sit on the left and the basket and results on the right.

## 49. The rail goes in the Duo's vertical bar column, on the system's edge (LARD-145 correction, Design and Tommy, 09/12/2026)
- Apple's HIG for iPhone Duo puts the vertical bar (status bar, camera, tabs, toolbar) on the trailing edge. The rail now fills that column, below the camera: it reads `UITraitCollection.verticalBarEdge` (iOS 27.1, bridged to SwiftUI as `\.verticalBarEdge`) and goes trailing unless the system says leading. `UIView.reservedRegions(kind: .occlusion)` tells it how far down the camera reaches.
- The rail is navy (`band`/`onband`), so the light status bar above it stays readable and it joins the title band.
- We keep our own rail, not the system TabView: the system bar can't carry Style C's red Today circle, and the custom bar already keeps state across fold and unfold.
- The quick-action bar stays at the bottom of the content column with its labels, not in the vertical bar. Apple says not to mix icon-only and labelled items there, and "Plan week" or "Log food" as bare icons would be harder to read.
- Sheets' Done, Save and Log buttons use `topBarPinnedTrailing` on iOS 27 (`.pinnedConfirm`). Task screens are sheets, which already cover the rail, so there's nothing to minimise.

## 50. Notification buttons open the app; build number bumped for the icon (Tommy, 09/12/2026)
- Every button but "Not today" now opens the app (`.foreground`): +250 ml, +500 ml and a quick Log it save first, then Today opens, so you can see what happened. This replaces §39's "run without opening the app".
- iOS shows notification buttons only when you press and hold the notification (or swipe left and tap View). Apps can't show them on the collapsed banner.
- Notifications showed the old placeholder icon because iOS caches it per build number, and that had stayed at 1 since LA-9. It's now 2. Bump it whenever the icon changes.

## 51. Live Activities and the weekly shopping reminder (LARD-146 to LARD-151, Tommy, 09/12/2026)
- One `StockfitActivity` type (kind: timer, workout, meal, water, shopping) in `LiveActivities/`, shared by the app and the new `LarderLiveActivities` widget extension. The Lock Screen uses the navy band; the island uses accent icons. Fonts are the system's for now (DM Sans isn't in the extension).
- No server. `LiveActivityCenter` starts them from the app: cook timers follow `CookTimers`; water runs 07:00 to 21:00 while water reminders are on (and replaces the water notification then); a shopping trip runs from "I'm shopping" on the list until it's empty. Meals (08:00, 13:00, 19:00, for an hour) and the day's workout (18:00, since sessions have no time) are scheduled with iOS 26's start date each time the app comes and goes. Before iOS 26 they only start once it's time and the app is open.
- Buttons that need no app run as `LiveActivityIntent`s in the app's process: +250/+500/+750 ml, Got it, and workout Done. Log it and Start open the app through `stockfit://` links.
- Weekly shopping reminder: Saturday 09:00 when the list has anything on it, with Open list and Send to Reminders. It can be switched off in Settings, Notifications.

## 52. Planning a meal searches without Claude, and lists meals had before (Tommy, 09/12/2026)
- The box in the plan/swap sheet searches as you type: meals had before, saved ideas and the recipe book, one per dish, by title, description and ingredients (`MealSwap.library`, `MealSwap.search`). Small typos still match, and partial matches show below full ones. Return only closes the keyboard; Claude is asked only with the "Ask Claude" button.
- "Had before" lists past planned meals, most recent first, five with Show more (up to 30). Leftovers and thumbs-down meals are left out. Claude ideas only load by themselves when there are no past meals.

## 53. Recipe book to 127; lunch for one; Remove from plan in view (Tommy, 09/12/2026)
- The bundled recipe book goes from 37 to 127 recipes (21 breakfasts, 49 lunches, 62 dinners; some fit two meals), written into `tools/make_recipe_book.py` as before. The script now fails if a recipe's kcal is more than 12% off 4/4/9 of its macros.
- Lunch is planned for one by default (`MealServings`): Plan my week, swaps and Add to plan scale a lunch to 1 serving as a new copy. Breakfast, dinner and leftovers keep the household's servings.
- Remove from plan is in the swap sheet and in a recipe's Change menu, not only Week's touch-and-hold menu.

## 54. Your day times; Live Activity switches; notification taps (Tommy, 09/12/2026)
- Tapping a notification crashed the app: the async `didReceive` delegate finished off the main thread and UIKit asserted. It now uses the completion-handler form and calls it on the main actor.
- Settings, Notifications has "Your day": breakfast, lunch, dinner and training times (`DayTimes`, kept on this phone; defaults 08:00, 13:00, 19:00, 18:00). A meal's Live Activity starts at its time and its "not logged" reminder comes an hour later; training's reminder comes an hour before (not before 07:00) and its Live Activity starts at the time. Breakfast and lunch reminders move from 10:00 and 14:30 to 09:00 and 14:00 by default; dinner stays at 20:00.
- The water Live Activity ends once the day's target is reached. Each Live Activity (planned meals, training, water, cook timers) has its own switch, all on to start with. They no longer depend on the notification switches. A shopping trip only starts from I'm shopping.
- The shopping trip's Lock Screen view lists up to six items left, in two columns, each ticked off with a tap, in place of the progress bar.

## 55. Foods in plan search; recipe book to 149 (Tommy, 09/12/2026)
- Planning a meal also searches plain foods: UK CoFID (bundled) as you type, ten at a time with Show more, and Open Food Facts brands on request. A food is planned as a one-line recipe for one person with "Nothing to cook." as its method, so it isn't sent to Claude, logs from the plan, goes on the shopping list and is sized for the household like any meal. Picking one doesn't open a recipe page.
- 22 more recipes in the book (149), mostly simple breakfasts and lunches; banana is now in 11.

## 56. Recipe weights, Keep screen on, video in the larder scan (Tommy, 09/12)
- Recipe and batch ingredients show weights, in grams or pounds and ounces, chosen with a g | lb switch above the ingredients (kept on each phone). Liquids are always ml or l, whichever is chosen. Packs and tins show their usual UK weight (`PackWeights`, a tin of beans 400 g); a pack with no known size stays "1 pack" rather than a guess. Display only: shopping list and Reminders text are unchanged, so reminders aren't retitled. The recipe prompt now asks Claude for g/ml instead of "pack" or "tin".
- Whole fruit and veg (onions, peppers, carrots, lemons...) show as how many, never a weight: a weight from Claude is turned back into a count to the nearest half (`WholeItems`), and the prompt asks for counts. Jarred, frozen, sliced or cherry ones keep their weight.
- Every recipe and batch has a labelled "Keep screen on" switch (it was an unlabelled sun on recipes, and missing on batches). Same rules as LARD-77: on by default, off after 2 hours or in the background.
- The larder scan takes a video from the camera or Photos as well as several photos. Up to 8 frames from the first minute go to Claude in one request, so a jar seen in three frames counts once. The scan prompt now reads label weights first (3 × 400 g tins is 1,200 g), then known UK sizes, and falls back to packs only when it can't tell. Recording video needs the microphone string; the sound isn't used.

## 57. Log food stays open until Done (Tommy, 10/12)
- Logging never closes Log food: it logs, clears the search and basket, and the new line shows under what's logged for the meal, so a breakfast can be added a thing at a time. With nothing ready to log the bottom button reads Done and closes the sheet (it used to read a disabled "Log food"). Cancel stays in the corner. Opened from a plan swap, Done also closes the plan sheet, but only if something was logged.

## 58. iPhone widgets (Tommy, 10/12)
- In the LiveActivities widget extension: **Next meal** (small, Lock Screen line and inline), **Today's plan** (medium: the three meals and calories left, each row opens Log food for that meal; large: adds a ring, **Ate as planned** and **Log** on each meal, and Log snack), **Calories left** (Lock Screen ring, small) and **Log food** (small, Lock Screen).
- The app writes a small `TodaySnapshot` (today's planned meals, which are logged, target and eaten kcal) to the App Group `group.com.tommyhall.Larder` when it opens or closes, when the log, goal or plan changes, and after Ate as planned; widgets reload only when it changed. Neutral calorie wording, as on the Watch.
- **Ate as planned** is a `LiveActivityIntent`, so it runs in the app's process and logs the planned recipe exactly as a notification's "Log it" does. Log buttons are `stockfit://log/<meal>` links.
- **Signing:** the free Personal Team can't sign App Groups (checked 10/12: the provisioning profile lacked the capability). The App Group entitlement for the app and the widget extension is only on when `LARDER_CLOUDKIT = YES`. Until then the widgets show buttons only: Log breakfast, lunch, dinner or a snack, and Log food. The food log stays on the person's own phone either way.

## 59. Leaving out and adding ingredients (Tommy, 10/12)
- A planned meal's ingredients can be changed: Change on the ingredients card, then Leave out on any line, or Add an ingredient. Recipes not in the plan can't, since there's nowhere to keep the change.
- Claude estimates the calories and macros of just that ingredient, for its amount (`ingredient-nutrition.txt`). The meal's figures a serving move by that estimate divided by the servings, never below zero. If there's no estimate (no connection), nothing changes, so the calories never go out of step.
- Left-out ingredients are kept with the meal, flagged in the same ingredients JSON, under Left out with Put back, which restores the stored estimate with no new call. Ones added by hand are just removed.
- The shopping list is updated after each change, so left-out things drop off it.

## 60. Logged meals show in the week plan (Tommy, 11/12)
- The Week tab reads this person's food log (the last 14 days) as well as the plan. A planned meal with food logged for its slot that day gets the tick and "Logged · N kcal", and loses Swap. An empty slot with food logged shows what was logged instead of Add. Snacks aren't plan meals, so they don't show.
- Not cooked? leaves out meals whose slot was logged. The log is private, so each person sees their own.

## 61. "What are you after this week?" (Tommy, 11/12)
- Plan my week opens with a free-text card: as much as you like, up to 1,000 characters, remembered like the other answers, with Clear. It replaces the small "Anything else?" line on the last card.
- Claude gets it quoted, told to follow it closely, with only the never-use lists ranking above it.

## 62. Plan my week, redesigned (Tommy, 11/12)
- Five steps: **when** (start day, 1 to 14 days, which meals, servings), **how you cook** each meal (Individual meals, Meal prep, or Mix; for a mix, Claude decides the balance or you set how many batches), **what you're after** (your own words, with the old question cards under "More preferences"), **pick your ideas**, then **put them on days**.
- Ideas come from one Claude call (`plan-ideas.txt`), not tied to a day: about 1.5 times the different meals needed (`PlanIdeaCount`), at most 12 per meal. Meal prep needs about one idea per 3 meals. Tap to drop, hold to switch to meal prep (2 to 6 portions) or cook fresh, "More ideas" with an optional "anything in particular?", "Add your own" from cooked before, the recipe book and saved ideas. The reply is checked: meals not asked for, repeats, things to avoid and disliked meals are dropped; individual meals are never prep and prep always is.
- The board: drag an idea onto a meal, or tap it then tap a meal (also the accessible way). A meal-prep idea on later meals is eaten from the batch. A dinner's menu has "Leftovers for tomorrow's lunch", and any meal can switch between "Eat from the earlier cook" and "Cook it fresh here". "Plan for me" is a second Claude call (`plan-arrange.txt`) that fills only empty meals from the kept ideas; its answer is checked (right kind of meal, empty only, batch no bigger than its portions, leftovers only for the next day's lunch). If it fails, a simple arranger (`PlanArranger`) fills in order and says so. Meals already planned stay unless something is put on them.
- Saving: each cook is the full recipe at the servings of every meal eaten from it (lunch is for one), and those later meals are "Leftovers:" entries with nothing to buy, as before. Anything eaten more than 2 days after cooking says to freeze it on the day (FSA: eat leftovers within 2 days).
- Retired: the old draft-a-week screen (`PlanWeekView`). `WeekDraftModel` and its drafter stay for now because their tests cover helpers the new flow uses; delete them once nothing needs them. "Cook from what's in" isn't a separate mode any more: the ideas use what's in first anyway. The separate "Plan a batch" screen is unchanged.

## 63. Meal prep portions, batches in Prep & bake, and Move to (Tommy, 11/12)
- A meal-prep idea's portions are single portions now (4 to 12), not meals: a dinner takes one per person and a lunch one, so a batch of 5 for two people is two dinners and a spare lunch. The board shows spare portions on the idea and on the meal where it's made; a placed batch's menu has "Put the spare portions on lunches" (or another meal), and an empty meal's menu lists batches with portions to spare. Claude's "Plan for me" and the simple arranger put spare portions on the next few days' lunches.
- Saving a meal-prep idea adds a batch to Prep & bake on the day it's first eaten (fridge, or freezer if any portion is eaten more than 2 days later), and every meal from it, the first included, is "From the fridge: …" with nothing more to buy. The batch's ingredients go on the shopping list, and once it's made its portions are in the larder and come off as the meals are cooked.
- Planned meals on the Week tab have a ··· button with Move to each other day (same meal, swapping with what's there), Swap, Move to another meal, Eating out and Remove. The board has Move to on each placed meal too.

## 64. Paid team and CloudKit on, Development environment (Design order, 14/12)
- Tommy's free Personal Team was upgraded in place to a paid Individual team, keeping Team ID `U4N588NNG4`. It is set in `project.yml`; `DevicePersonal.xcconfig` is no longer needed for phone builds.
- `LARDER_CLOUDKIT` is `YES`. Automatic signing (`xcodebuild -allowProvisioningUpdates`) registered the App IDs, the App Group `group.com.tommyhall.Larder` and both iCloud containers. Debug builds use the CloudKit Development environment (`aps-environment` development).
- The store files stay where they were, so data already on the phone is kept and uploads on first launch.
- Still to ask Tommy before doing: the App Store Connect record, uploads, TestFlight testers, deploying the schema to Production, StoreKit, and any bundle id rename.

## 65. TestFlight and the Production schema (Tommy's OK in chat, 14/12)
- Tommy said yes to the App Store Connect record, TestFlight uploads with himself as an internal tester, and deploying the CloudKit schema to Production. The record "Stockfit" (bundle id com.tommyhall.Larder, SKU larder, English (U.K.)) was created on 14/12.
- The Development schema fills in only as records sync, so on 14/12 `CD_Household` lacked `bookAddedJSON` and `bookRemoved`, and the private container may lack types nobody has used. Deploying that would leave those fields unable to sync in Production, where types and fields can't be created on the fly.
- So before deploying: a Debug build on a phone signed in to iCloud is launched with `-InitCloudKitSchema` (`CloudKitSchemaSetup`). It runs `initializeCloudKitSchema` for the household model and for the SwiftData private model (via `NSManagedObjectModel.makeManagedObjectModel(for:)`) on throwaway store files, never the real stores. Then Deploy Schema Changes in the CloudKit Console, for both containers.
- TestFlight builds use Production, so sync in them only works after that deploy. Uploading needs Xcode's App Store Connect sign-in, which Tommy does himself.
- 18/12: uploads now use the shared App Store Connect API team key and `~/.appstoreconnect/upload-testflight.sh` (Design order). The Organizer is only a fallback. Tommy's OK in chat is still needed before each upload.

## 66. The rail goes in the vertical bar folded too; one Done while typing (Tommy, 15/12/2026)
- On the iPhone Duo the system puts its vertical bar (clock, camera) in a trailing column when it's closed as well as open. The tabs now go in our rail in that column whenever the system reports a vertical bar edge, or the width is regular. The bottom tab bar is only for a compact screen without one. Still traits, not device checks, and the tab survives folding.
- Keyboard toolbar Done buttons are gone: in a sheet on the folded Duo the system drew them past the sheet's edge, cut off. While a field is focused, Log food's bottom Done hides the keyboard, and so does Goal's bottom bar, which reads Done in place of Save goal.
- Known: system lists, forms and search bars add no margin beside the bar column, as beside a landscape notch, so they sit right against the rail. Not changed yet.

## 67. The Claude key syncs through iCloud Keychain; Copy and Paste; Settings joins the rail group (Tommy, 15/12/2026)
- The key is a synced Keychain item (kSecAttrSynchronizable, available after first unlock), so it reaches Tommy's other devices signed in to his Apple ID. It doesn't reach anyone else's. A key saved before this (this device only) is saved again as a synced one at launch and when Settings opens. Remove takes it off all his devices, and the dialog says so.
- **Copy key** asks for Face ID or the passcode first, then puts the key on the clipboard for 2 minutes. That's long enough for Universal Clipboard or a paste into the Passwords app. **Paste** is the system PasteButton, so there's no paste prompt and the key isn't shown.
- To share it with Jess, use a shared group in Apple's Passwords app, or better, a second key from the same Anthropic account. It isn't put in the household CloudKit data: the spending limit is counted per phone, and it couldn't be revoked per person.
- The side rail lists all five tabs in one group, Settings last, replacing the rule in §46 that put Settings at the bottom.

## 68. Adding one recipe from BBC Good Food, on Tommy's tap (Tommy, 21/12/2026)
- Tommy wanted Good Food recipes in the combined shopping list. Good Food has no API or export, so Recipes has **Add from BBC Good Food**: the site opens full screen in a web view inside the app (`RecipeBrowserView`). Tommy browses, and signs in on BBC's own pages if he wants his saved recipes. The web view's default store keeps the sign-in. Larder never reads, fills or stores anything on those pages.
- **Add to Larder** is enabled only on an https `bbcgoodfood.com/recipes/…` page. It reads that one page, only when tapped. It reads the page's schema.org Recipe block first, which is exact and free. Claude's light model reads the page text only when there's no block (`recipe-import` prompt), and its JSON is checked. No bulk import, nothing in the background, no fetching pages ourselves.
- Only the name, servings, time, nutrition and ingredients are kept. The method isn't copied: the recipe keeps one step, "Follow the method on BBC Good Food: <link>", and the recipe screen shows it as a link. Storing the link in the method means no schema change, and older builds just show the line.
- Tommy checks and edits it, then saves it under Saved in the recipe book (shared). He can also put it straight into the plan, which adds what's missing to the shopping list. A title that clashes with a built-in recipe gets " (Good Food)" added, because the book shows the built-in one first.
- CLAUDE.md's "don't scrape recipe websites" still stands for everything else. This exception is one page at a time, at Tommy's request.

## 69. Recipes go into the week from the recipe; larder changes re-check the plan (Tommy, 21/12/2026)
- A recipe that isn't planned (from the book, an idea, an import) has **Add to week**. It opens a sheet listing the next seven days and Breakfast, Lunch or Dinner, and says which planned meal it replaces. Adding it runs the plan-based shopping update, so what the larder lacks goes on the list. **Add missing** and **Log it** stay.
- Editing, using up or removing a larder item (`HouseholdStore.update`, `delete`, `restore`) now re-runs `updateShoppingFromPlan`. Whatever a planned meal this week still needs goes back on the list, and the larder's undo bar says so ("… · Leeks on the shopping list for your plan"). Undo takes it off again. Items you swiped off the list stay hidden, as before.

## 70. One scrolling list per screen on the unfolded Duo (Tommy, 21/12/2026)
- Two lists scrolling side by side were awkward to use. Each screen now has one scrolling list. Beside it on Larder and Shopping there's a fixed panel (`SidePanel`) that doesn't scroll. When the window is short, the panel shows less (`ViewThatFits`) rather than scrolling.
- Larder: one list, with the panel showing what to use soon (tap to edit, "All N" filters to Use soon). Shopping: one list, with the panel holding the count, I'm shopping, Add something, the aisles (tap to jump to one) and what's left off. Recipes: one list, with the suggestions as a row of cards across the top.
- Week (plan and Ideas) and the Plan board keep two columns: the two sides do different jobs, and you drag ideas from one onto the other.
- The panel sits in an overlay on the list rather than in an HStack, because the HStack broke where the search bar and the chips above the list sat.
