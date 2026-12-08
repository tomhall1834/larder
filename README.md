# Stockfit (repo: larder)

A personal iPhone app for the kitchen and your health: scan the fridge and freezer, plan meals for two, build the shopping list, track what you eat against Apple Health, and follow a fitness plan.

Personal use only, not for the App Store.

Designs: [Larder – Lifestyle App Designs](https://claude.ai/artifact/6jc54QebbACG4Khk6WfjiR) (light and dark)

## Versions

| Version | What | Screens |
|---|---|---|
| **v1: Kitchen loop** | Scan → pantry → meal ideas → week plan → shopping list (to Reminders) | Kitchen, Scan, Pantry, Ideas, Plan, Recipe, Shopping |
| **v2: Food tracking** | Log meals (usuals, photo, barcode, plan, search), daily intake vs target, Apple Health | Today, Log food, Usuals, Goal |
| **v3: Fitness** | Weekly plan, workouts with animated diagrams, Fitness+ links, progress | Fitness, Workout, Progress |

## Stack

- SwiftUI, iOS 18+. iPhone first, and it must work on iPhone Duo (folded and unfolded). A Watch app may come later.
- Core Data (NSPersistentCloudKitContainer) for shared household data (pantry, plan, recipes, shopping), SwiftData for private data (logs, usuals, goals). See `docs/decisions.md`. CloudKit sync can be switched on when the developer account is active.
- **Claude API** (vision) for fridge scans, meal photos and recipe ideas. The key is stored in Keychain.
- **HealthKit** for weight, active and resting energy, workouts, and writing dietary energy.
- **EventKit** to write the shopping list to a shared Reminders list.
- **Open Food Facts** for barcode lookups. **UK CoFID** (McCance & Widdowson) for generic food nutrition.
- Project generated with XcodeGen from `project.yml`.

## Getting started

```sh
xcodegen generate
open Larder.xcodeproj
```

See `docs/roadmap.md` for milestones.

### Without an API key

In Debug builds, launch with `-LarderFixtures` (Edit Scheme → Arguments) to get canned Claude replies for fridge scans and meal ideas, so every screen can be checked in the simulator. `-LarderScanFixture` and `-LarderIdeasFixture` turn on just one. `-LarderPhotoFixture` gives a canned food-photo estimate. `-LarderUsualsFixture` adds the design's sample usuals if there are none. `-LarderHealthFixture` gives Today and Goal setup a sample Apple Health profile (84.6 kg, 180 cm, 35, male, 420 kcal average activity), plus 8 weeks of weigh-ins, workouts and activity. `-LarderTrainingFixture` starts a 5-session plan in week 3 with 8 weeks of logged days, for the Today, Week and Fitness tabs and Progress. Reminders works in the simulator; grant access with `xcrun simctl privacy booted grant reminders com.tommyhall.Larder`.
