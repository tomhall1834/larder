# TestFlight checklist

The paid account exists (14/12): the team (`U4N588NNG4`) and `LARDER_CLOUDKIT: "YES"` are set in `project.yml`, and signing registered the bundle IDs, the App Group and both iCloud containers (decisions §64). App Store Connect, TestFlight and the Production schema deploy were done on 15/12: build 135, internal group "Household", both containers deployed. Work through it from top to bottom.

Larder is for personal use (see `README.md`), so use **internal testing only**. No external testers, no public link and no App Store release.

## Uploading a build (Tommy, in Xcode's Organizer)

The command line can't upload: it has no App Store Connect sign-in (decision 65). Xcode's Organizer uses Tommy's own sign-in. With Tommy's OK in chat the agent can click through the Organizer itself (computer use, Xcode at click tier), as for build 135 on 15/12.

If the upload says "No orientations were specified… iPad multitasking", the app was built for iPad too: the Larder target must set `TARGETED_DEVICE_FAMILY: "1"` itself, because XcodeGen's target default (1,2) beats the project setting.

1. **Archive** (the agent does this): `xcodebuild -scheme Larder -configuration Release -destination 'generic/platform=iOS' -archivePath build/Archive/Larder.xcarchive -allowProvisioningUpdates archive`, then `open build/Archive/Larder.xcarchive`, which adds it to the Organizer. Bump `CURRENT_PROJECT_VERSION` in `project.yml` first: every upload needs a higher build number.
2. In Xcode: **Window → Organizer → Archives**, pick **Larder**, the newest archive (Stockfit 1.0, the build number in the Version column).
3. **Distribute App** → **TestFlight Internal Only** → **Distribute**.
4. If Xcode asks you to sign in to App Store Connect, sign in with your Apple Account.
5. Signing is automatic. If it asks to create a distribution certificate or profiles, let it.
6. Export compliance: there's no question, because `ITSAppUsesNonExemptEncryption` is NO (HTTPS only).
7. Done: Xcode says "App uploaded". In App Store Connect → Stockfit → TestFlight the build shows **Processing** for 5 to 20 minutes, then it's ready. Internal testers in a group get it automatically; the TestFlight app on the phone installs it, and the Watch app comes with it.

## Before the first upload (once)

- [ ] **Developer account:** join the Apple Developer Program (paid), and note the Team ID (10 characters) under developer.apple.com → Account → Membership details.
- [ ] **Bundle IDs:** register these four under Certificates, Identifiers & Profiles → Identifiers. Xcode's automatic signing can also register them when you first build with the team set.

| Bundle ID | Capabilities |
|---|---|
| `com.tommyhall.Larder` | iCloud (CloudKit), Push Notifications, HealthKit, App Groups (`group.com.tommyhall.Larder`) |
| `com.tommyhall.Larder.LiveActivities` | App Groups (`group.com.tommyhall.Larder`), for the iPhone widgets |
| `com.tommyhall.Larder.watchkitapp` | App Groups (`group.com.tommyhall.Larder`) |
| `com.tommyhall.Larder.watchkitapp.widgets` | App Groups (`group.com.tommyhall.Larder`) |
| App Group `group.com.tommyhall.Larder` | – |

- [ ] **Create the app in App Store Connect:**
  - Name: **Larder**.
  - Primary language: English (UK).
  - Bundle ID: `com.tommyhall.Larder`.
  - SKU: `larder`.
  - The Watch app ships inside the iPhone app, so it needs no separate record.
- [ ] **App Privacy** in App Store Connect, matching `Larder/Resources/PrivacyInfo.xcprivacy`:
  - No tracking.
  - **Photos** (fridge, freezer and meal photos) and **Other User Content** (pantry contents) are sent to Anthropic's Claude API for app functionality. They are not linked to you.
  - Health data, food logs, goals and weight stay on the phone, in Apple Health and in your own iCloud. They aren't collected.
- [ ] **Export compliance:** `ITSAppUsesNonExemptEncryption = NO` is set (HTTPS only), so uploads skip the encryption question.
- [ ] **Targets:** iPhone (including iPhone Duo) and the Apple Watch app. iPad isn't a supported destination; leave it that way.
- [x] **App icon:** a placeholder is in place (see below).

### Turning on iCloud sync and household sharing

1. **Set up the project:**
   - In `project.yml`, set `DEVELOPMENT_TEAM: "<your Team ID>"` and `LARDER_CLOUDKIT: "YES"`.
   - Run `xcodegen generate`, then open `Larder.xcodeproj`.
   - Put the team in `project.yml`, not only in Xcode, or the next regenerate loses it.
2. **Check signing** (Xcode → Larder target → Signing & Capabilities):
   - "Automatically manage signing" is on, and your team is selected.
   - Under **iCloud**, CloudKit is ticked, with **both** containers ticked (create them if they're red, then click refresh):
     - `iCloud.com.tommyhall.Larder`: the shared household store (pantry, plan, recipes, shopping), with CKShare.
     - `iCloud.com.tommyhall.Larder.Private`: each person's own goals, food logs, usuals, training plan and session marks. It's a separate container so the two stores never share a zone (`docs/decisions.md`, section 4).
   - **Push Notifications** and **Background Modes → Remote notifications** are listed.
   - **HealthKit** is listed.
   - On the Larder, LarderLiveActivities, LarderWatch and LarderWatchWidgets targets, **App Groups** shows `group.com.tommyhall.Larder`.
   - **iPhone widgets:** add Next meal, Today's plan (medium and large), Calories left and Log food. Today's plan shows the day's meals; Ate as planned logs one and ticks it; Log opens Log food for that meal.
3. **Check sync and sharing on two real iPhones**, each signed in to a different Apple ID:
   - Phone A creates the household and invites phone B from Settings → Household.
   - B accepts the invitation.
   - Add a pantry item on each phone and check it appears on the other.
   - Log food on A and check it does **not** appear on B.
4. **Check the record types in CloudKit Console** (icloud.developer.apple.com), in the Development environment:
   - `iCloud.com.tommyhall.Larder` should have `CD_Household`, `CD_PantryItem`, `CD_Recipe`, `CD_PlanEntry` and `CD_ShoppingItem`.
   - `iCloud.com.tommyhall.Larder.Private` should have `CD_GoalRecord`, `CD_FoodLogEntry`, `CD_Usual`, `CD_FitnessPlanRecord` and `CD_SessionMark`.
5. **Before the first TestFlight build:** in CloudKit Console, Deploy Schema Changes to **Production** for **both containers**.
   - TestFlight builds use the Production environment.
   - Without this step, sync and sharing silently do nothing.
   - Repeat the deploy whenever a model gains a field.

## App icon
- [x] 1024 px icons with no alpha channel: iPhone (light and dark) in `AppIcon.appiconset`, and the Watch in `WatchIcon.appiconset` (with the artwork kept inside the circle watchOS crops to).
- [ ] They're placeholders: a storage jar in Larder's colours, drawn by `tools/draw-placeholder-icon.swift`. Replace them if Design supplies artwork.

## Every build
- [ ] Update `RELEASE_NOTES.md`: what's new, what to test and any known gaps.
- [ ] Set the version and build number:
  - **Version** (`MARKETING_VERSION` in `project.yml`, shown as "1.0"). Change it only for a release you'd notice:
    - 1.0 first;
    - 1.1, 1.2 for new features;
    - 1.0.1 for fixes only.
  - **Build** (`CURRENT_PROJECT_VERSION`): a whole number that only ever goes up. Run `tools/set-build-number.sh`:
    - It uses the commit count, so each build maps to a commit, and it regenerates the project. Commit the change.
    - The Watch app and its complications use the same two settings, so they always match the iPhone app, which App Store Connect requires.
- [ ] Run the tests on the iPhone Duo simulator. All must pass.
- [ ] Check on the real iPhone:
  - a fridge scan;
  - a meal photo;
  - logging food, and that it appears in Apple Health;
  - sending the shopping list to Reminders.
- [ ] Check on the real Watch:
  - the glance and a complication show today's numbers;
  - Start opens the Workout app;
  - "Mark as done" shows up on the iPhone, including when the iPhone app was closed.
- [ ] Archive and upload: Xcode → Product → Archive (scheme Larder, "Any iOS Device"), then Distribute App → App Store Connect → Upload. The Watch app is included automatically.
- [ ] Wait for processing (an email arrives), then add the build to the internal group.
- [ ] Tag the commit: `git tag v1.0-build42 && git push --tags`.
- [ ] Settings → About shows "1.0 (build N)", so you can tell which build is installed.

## Testers
- [ ] Internal testing only: add Tommy and his wife as App Store Connect users. Builds are available straight away, with no Beta App Review.
- [ ] Builds expire after 90 days. Upload a new one before then.

## Things to watch for
- **Claude key:** each phone needs its own Claude API key in Settings. It's stored in that phone's Keychain. Without a key, scans, meal photos and ideas explain how to add one.
- **Debug-only options:** the fixture flags (`-LarderFixtures` and the others in `README.md`) are compiled out of Release builds, so TestFlight builds start with real, empty data.
- **Health permissions:** if someone declines Health access, the app should still work. Check Today and setting a goal without it on a real phone.
- **Calorie floor:** 1,200 kcal a day for women and 1,500 for men, confirmed with Tommy on 30 Nov 2026 (`CalorieTarget.minimumDailyKcal`). Don't change it without asking again.
