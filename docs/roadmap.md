# Roadmap

## Milestone 0: setup
- [x] Generate the project with XcodeGen, then run it in the simulator, including the iPhone Duo simulator (checked on Xcode 27.2: folded, half open and unfolded, light and dark)
- [x] Colour asset catalogue from `docs/design.md`, with light and dark
- [x] Keychain storage for the Claude API key, and a Settings screen
- [x] Decision: Tommy's wife edits the pantry and plan on her own phone, so shared household data uses iCloud sharing from the start (see CLAUDE.md)
- [x] Research the sharing options and choose one: Core Data + NSPersistentCloudKitContainer for the shared household store (see `docs/decisions.md`)
- [ ] Spike: prove two Apple IDs can share and edit one pantry (needs the paid developer account, and installs on both phones via TestFlight or Xcode). Steps in `docs/decisions.md`.
- [ ] Settings: invite a household member, see who's in the household, and leave. *UI is in (members list, Invite, Leave); wiring to CKShare waits for the spike.*

## Milestone 1: kitchen loop (v1)
- [x] Pantry model (item, location, quantity, use-by, source) and Pantry screen. *Core Data household store (local-only until the sharing spike); grouped by location, use-by first, swipe to edit/delete, manual add.*
- [x] Scan: camera → Claude vision → JSON item list → confirm or edit → add. Barcode fallback via Open Food Facts. *Checked in the simulator with a canned reply (`-LarderScanFixture`) and the live Open Food Facts API; a real Claude scan still needs a valid API key on a device.*
- [x] Meal ideas from the pantry (Claude), servings for 2, using up the oldest items first. *Filters (use it up, under 30 min, nothing to buy) and "More ideas". Checked in the simulator with canned ideas (`-LarderFixtures`); a real Claude request still needs a valid API key.*
- [x] Week plan, Recipe, "Cooked it" (takes the ingredients off the pantry). *Rolling week from today, dinners and lunches, move meals by drag or "Move to", skip a day. Recipe scales servings; "Cooked it" shows what will change and asks before touching the pantry. "Add missing" and "Build shopping list" come with the shopping list.*
- [ ] Shopping list diff, then write it to Reminders (EventKit). Ticked items go back into the pantry.
- [ ] Kitchen home screen

## Milestone 2: food tracking (v2)
- [ ] HealthKit permissions: read profile and energy, write dietary energy
- [ ] Goal setup and the calorie target (see the health guardrails)
- [ ] Log food: usuals, photo estimate, barcode, from the plan, search (CoFID)
- [ ] Usuals: meals, snacks and combos, with auto-save from cooked recipes
- [ ] Today report

## Milestone 3: fitness (v3)
- [ ] Find out what Fitness+ links are possible (a specific workout, or just open the app)
- [ ] Plan generator: strength, cardio and rest, never two hard days in a row
- [ ] Workout screen with animated exercise diagrams, and start a workout on the Watch
- [ ] Progress: weekly averages and a two-weekly check-in
