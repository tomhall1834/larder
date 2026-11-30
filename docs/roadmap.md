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
- [x] Shopping list diff, then write it to Reminders (EventKit). Ticked items go back into the pantry. *Built from this week's uncooked meals minus the pantry (amounts added up across meals, only the shortfall bought), grouped by aisle, plus typed-in items and a recipe's "Add missing". "Send to Reminders" writes to the list you pick (default "Shopping", made if missing) and keeps it in step: ticked in either place → into the pantry. Checked in the simulator's Reminders app; sharing the list between two phones isn't tested.*
- [x] Kitchen home screen. *Tonight, Use soon (next 7 days), This week, shopping count. Two columns unfolded.*

### Still to do for Milestone 1
- Household sharing (the Milestone 0 spike and the invite/leave wiring). Until then the pantry, plan and list live on one phone.
- On a real phone: a real Claude scan and real meal ideas with your key, the camera, the VisionKit barcode scanner, dragging plan rows, and a Reminders list shared between two Apple IDs.

## Milestone 2: food tracking (v2)
- [x] HealthKit permissions: read profile and energy, write dietary energy (2a; writing comes with logging in 2b)
- [x] Goal setup and the calorie target (see the health guardrails) (2a)
- [x] Log food: photo estimate, barcode, from the plan, search (CoFID) (2b; usuals come with 2c)
- [ ] Usuals: meals, snacks and combos, with auto-save from cooked recipes
- [ ] Today report (2a/2b: target, activity, macros, logged list with delete; the end-of-day report comes with 2c)

## Milestone 3: fitness (v3)
- [ ] Find out what Fitness+ links are possible (a specific workout, or just open the app)
- [ ] Plan generator: strength, cardio and rest, never two hard days in a row
- [ ] Workout screen with animated exercise diagrams, and start a workout on the Watch
- [ ] Progress: weekly averages and a two-weekly check-in
