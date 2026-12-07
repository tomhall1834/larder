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
- [x] Plan my week (LARD-74): one tap drafts the week from meals cooked before, saved ideas, then one Claude call for the gaps. Review each day (lock, swap, pick, remove, regenerate), and nothing is planned until Accept, which builds the shopping list and offers Reminders. *Checked in the simulator with fixtures; timing on a phone still to do.*
- [x] Meal ratings (LARD-75): optional thumbs up or down after "Cooked it", changeable later. Plan my week drafts liked meals first and never disliked ones; meal ideas avoid disliked meals. The household model is now versioned, and old stores migrate with existing meals unrated. *Checked in the simulator folded and open, light and dark.*
- [x] Screen stays on while a recipe is open (LARD-77). A sun button in the toolbar turns it off; it also goes off on leaving the recipe, in the background, or after 2 hours. *Checked in the simulator folded and open, light and dark; the real screen-lock behaviour needs the phone.*
- [x] Ask for a recipe (LARD-78): type or dictate a dish ("sourdough bread") on the Ideas screen and get 3 short options (time, difficulty, kcal, what you have and what to buy). Opening one fetches the full recipe once; asks are saved, so asking again costs nothing; More options adds 3 different ones. Add to plan, Add missing and Cooked it work as for ideas. *Checked in the simulator with canned options; the real Claude reply and its speed (target under 5 s) need the phone.*
- [x] Plan my week by meal (LARD-79): choose breakfast, lunch and dinner per day; recipes and ideas have meal types (old ones back-filled); guide the draft with use and avoid ingredients, styles and a note, with avoids as hard rules and standing likes. *Checked in the simulator with canned ideas; live Claude needs the phone.*
- [x] Plan tab by day (LARD-80): day cards with breakfast, lunch and dinner, today first; drag or Move to (swaps if taken); a Not cooked? banner for missed meals; moves update the shopping list and warn about use-by dates. *Checked in the simulator folded and open, light and dark.*
- [x] Feel pass (LARD-81): haptics, soft sounds with a Settings switch, animations, tabs never at the top.
- [x] Recipe step timers (LARD-82): tap-to-start chips, a timer tray, notifications with the chime.
- [x] Week plan, Recipe, "Cooked it" (takes the ingredients off the pantry). *Rolling week from today, dinners and lunches, move meals by drag or "Move to", skip a day. Recipe scales servings; "Cooked it" shows what will change and asks before touching the pantry. "Add missing" and "Build shopping list" come with the shopping list.*
- [x] Shopping list diff, then write it to Reminders (EventKit). Ticked items go back into the pantry. *Built from this week's uncooked meals minus the pantry (amounts added up across meals, only the shortfall bought), grouped by aisle, plus typed-in items and a recipe's "Add missing". "Send to Reminders" writes to the list you pick (default "Shopping", made if missing) and keeps it in step: ticked in either place → into the pantry. Checked in the simulator's Reminders app; sharing the list between two phones isn't tested.*
- [x] Kitchen home screen. *Tonight, Use soon (next 7 days), This week, shopping count. Two columns unfolded.*

### Still to do for Milestone 1
- Household sharing (the Milestone 0 spike and the invite/leave wiring). Until then the pantry, plan and list live on one phone.
- On a real phone: a real Claude scan and real meal ideas with your key, the camera, the VisionKit barcode scanner, dragging plan rows, and a Reminders list shared between two Apple IDs.

## Milestone 2: food tracking (v2)
- [x] HealthKit permissions: read profile and energy, write dietary energy (2a; writing comes with logging in 2b)
- [x] Goal setup and the calorie target (see the health guardrails) (2a)
- [x] Log food: photo estimate, barcode, from the plan, search (CoFID), usuals
- [x] Usuals: meals, snacks and combos, with auto-save from cooked recipes
- [x] Today report: target, activity, macros, logged list (delete, save as a usual). No separate end-of-day report in the designs

## Milestone 3: fitness (v3)
- [x] Find out what Fitness+ links are possible (a specific workout, or just open the app). *Only the app: `fitnessapp://`, undocumented. See `docs/decisions.md`, section 7.*
- [x] Plan generator: strength, cardio and rest, never two hard days in a row. *3, 4 or 5 sessions a week over an 8-week block; done comes from Apple Health workouts (Fitness+ ones by metadata) or "Mark as done"; missed sessions move to a later rest day only if that keeps hard days apart, otherwise they're dropped.*
- [x] Workout screen with animated exercise diagrams, and start a workout on the Watch. *Stick-figure diagrams drawn in code (still with Reduce Motion). "Start on Watch" sends a WorkoutKit plan through Apple's preview sheet; no Larder watch app.*
- [x] Progress: weekly averages and a two-weekly check-in. *Weight, calories and activity over 8 weeks; the check-in suggests ±100 kcal, never below the floor or past 1 kg a week, and the person chooses. The card was checked on the Duo for the on-track case (folded and open, light and dark); the "Use / Keep" case is covered by unit tests only.*

### Still to do for Milestone 3
- On a real phone with a paired Watch: sending a workout with "Start on Watch", and Fitness+ workouts being recognised from Health.
- Step count: added to the Health read types with Tommy's OK (1 Dec 2026), for the design's "Steps avg" tile. Existing installs see the Health permission sheet again for it.

## Polish from the design gap pass (1 Dec 2026)
Small gaps (confidence colour, Pantry's "What can I cook?", tap targets, portion style) are fixed. Decided by Design:
- [x] LA-1: a "Progress" link on Today, under the logged list (right column unfolded).
- [x] LA-2: plan rows remind you to defrost freezer ingredients (e.g. "Defrost Tuesday night"), as well as the buy line.
- [x] LA-3: a photo thumbnail on the Log food result card, kept with the private log entry (never the shared store). 800 px JPEG, cleared after 90 days. Once CloudKit is on it syncs with the entry to the person's private iCloud (Design OK, 1 Dec).
- [ ] LA-4 (later, not started): boxes drawn on the scan photo around found and unsure items. Needs Claude to return bounding boxes.
- [x] LA-5: Larder Watch app v1. Glance and complications for calories left and today's session, Start via the Workout app, and Mark done, synced over WatchConnectivity (docs/decisions.md section 9). Checked on the paired simulators: glance, circular and inline complications, mark-done round trip. Not yet checked: the rectangular complication on a face, Start in the Workout app, and a real Watch.
- [x] LA-6: the meal photo as a small thumbnail on Today's logged rows.
- [x] LA-7: release prep: version 1.0 and `tools/set-build-number.sh`, `RELEASE_NOTES.md`, `docs/testflight.md`, privacy manifests (iPhone, Watch, complications), clearer permission texts, and Settings → About. LA-9 added a placeholder app icon.
- [x] LA-8: accessibility pass. At accessibility text sizes, headers put their buttons under the title and rows, tiles and chips stack (`Larder/Design/ScreenHeader.swift`). Bars pinned at the bottom are capped at AX1. VoiceOver labels on the calorie ring, macro bars, check-in card and exercise diagrams. Checked at AX5 on the folded Duo: Kitchen, Today, Log food, Plan and Train. The Watch was checked at its largest size.
- [x] LA-9: placeholder app icons, a storage jar in Larder colours, drawn by `tools/draw-placeholder-icon.swift`: iPhone light and dark, and the Watch. Design may replace them.
- Later, after household sync: "Running low" items added to the shopping list.
- Not for now: several photos in one scan.

## Milestone 4: finish and sell (plan agreed with Tommy, 7 Dec 2026)
Larder was built for personal use; Tommy now wants to finish it with a view to selling it. The market scan and pricing are at https://claude.ai/artifact/WTtbRyv27siQXvxLu1PWCp (private until Tommy shares it).

### Phase A: now (no paid developer account needed)
- [ ] UX audit (Design lane): every screen, folded and open, light and dark, plus the first-run journey. Design returns findings and decisions; this lane builds them.
- [ ] Build the UX tweaks Design decides.
- [ ] First run: a short onboarding (Apple Health, goal, quick-add quiz, the larder's first scan), probably shaped by the audit.
- [ ] Tommy tries the Testing tickets (LARD-79 to 116) with real Claude; fix what comes back.
- [ ] Cheaper AI: try Haiku for food lookups and simple ideas; keep Sonnet where quality drops. Measure with the spend log.

### Phase B: paid developer account
- [ ] Switch CloudKit on, the two-phone sharing spike, and invite/leave wiring (Opus).
- [ ] Internal TestFlight on both phones (`docs/testflight.md`).

### Phase C: to sell
- [ ] Claude proxy: a small server holds the key, checks the subscription (App Attest plus the App Store transaction) and the household's monthly allowance. The in-app key stays for development only.
- [ ] StoreKit 2: free tier and Larder Plus (about £4.99 a month or £39.99 a year per household, 2-week trial), Family Sharing on, and a way for a partner outside the Apple family to be covered through the household share (Opus).
- [ ] Privacy policy, terms, a health disclaimer, support page; App Privacy answers updated for the proxy.
- [ ] External TestFlight with a few couples: measure AI cost per household and whether they keep using it, then set the price.
- [ ] App Store listing and screenshots (Duo folded and open), then launch, UK first (CoFID is UK-only).

Parked: LARD-108 (Body Hub, until Tommy gets the EGYM code), LA-4 (boxes on scan photos).
