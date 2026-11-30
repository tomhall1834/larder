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

- **One Claude call gives whole recipes.** Each idea comes back with ingredients and method, so opening a recipe or planning it needs no second call. Prompt and schema: `Services/Prompts/meal-ideas.*`. Structured outputs, then every field is checked again in `IdeasParser`.
- **Pantry references.** Claude sees the pantry as `[p1] Chicken thighs, 6, fridge, use within 1 day`, soonest use-by first, and names the item each ingredient comes from. Unknown ids are dropped. If an item has gone since, the app falls back to matching by name and picks the item to use first.
- **"Have" and "Buy" are worked out live** against the current pantry, not stored, so they stay right after a scan or a "Cooked it".
- **Recipes are stored in the household store** (`Recipe` entity, ingredients and method as JSON text) only once they're in the plan, so both phones see the same plan. Unplanned ideas live for the session only. A recipe is deleted when nothing plans it any more.
- **"Cooked it" asks first.** It converts units where they compare (g/kg, ml/l, counts) and suggests what's left; anything it can't compare (20 g from "1 pack" of butter) is left alone and marked "Check this one". Nothing changes until the person taps "Update pantry".
- **Week = today plus six days**, not Monday to Sunday, so the plan always looks forward. Reordering swaps days; "Move to" swaps with whatever is planned there, so nothing is lost.
- **Calorie numbers are Claude's rough estimate**, shown as "~650 kcal each". They aren't used for any target yet (Milestone 2 will decide how, with the health guardrails).
