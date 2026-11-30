# Roadmap

## Milestone 0: setup
- [ ] Generate the project with XcodeGen, then run it in the simulator, including the iPhone Duo simulator (Xcode 27.1)
- [ ] Colour asset catalogue from `docs/design.md`, with light and dark
- [ ] Keychain storage for the Claude API key, and a Settings screen
- [x] Decision: Tommy's wife edits the pantry and plan on her own phone, so shared household data uses iCloud sharing from the start (see CLAUDE.md)
- [ ] Spike: prove two Apple IDs can share and edit one pantry (needs the paid developer account, and installs on both phones via TestFlight or Xcode)
- [ ] Settings: invite a household member, see who's in the household, and leave

## Milestone 1: kitchen loop (v1)
- [ ] Pantry model (item, location, quantity, use-by, source) and Pantry screen
- [ ] Scan: camera → Claude vision → JSON item list → confirm or edit → add. Barcode fallback via Open Food Facts.
- [ ] Meal ideas from the pantry (Claude), servings for 2, using up the oldest items first
- [ ] Week plan, Recipe, "Cooked it" (takes the ingredients off the pantry)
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
