# Design

Canvas: https://claude.ai/artifact/6jc54QebbACG4Khk6WfjiR. Each artboard's Tweaks has a "theme" setting (auto, light or dark) for previewing.

## Semantic colour tokens

Put these in the asset catalogue as colour sets with Any and Dark appearances.

| Token | Light | Dark | Use |
|---|---|---|---|
| bg | #F6F5F3 | #121212 | Screen background |
| surface | #FFFFFF | #1D1C1B | Cards, lists |
| ink | #1F1D1B | #EDEBE8 | Main text |
| ink2 | #3A3734 | #D2CEC9 | Secondary body text |
| muted | #6B6762 | #A29D97 | Labels, metadata |
| line | #E4E1DC | #33312F | Borders |
| linesoft | #EFEDEA | #282725 | Row dividers |
| linestrong | #B9B4AD | #57534F | Dashed outlines, inactive dots |
| accent | #2B59C3 | #3B6BDB | Primary buttons, active tab |
| accenttext | #234BA6 | #A9C2FF | Accent-coloured text |
| accenttint | #EAF0FC | #1B2640 | Selected and positive backgrounds |
| accentline | #A9C0EE | #3A4F80 | Accent borders |
| hero | #1F1D1B | #2A2826 | "Tonight" card, active chips |
| seg | #ECEAE6 | #252423 | Segmented controls, placeholders |
| warntext / warntint | #8A5A00 / #FFF4DE | #F2B544 / #3A2E12 | "Use soon" |
| dangertext / dangertint / danger | #B42318 / #FDE7E4 / #D92D20 | #FF8A7A / #3D1C18 / #F04438 | "Use by tomorrow", missing items |
| info / infotint | #0E7C86 / #E3F4F5 | #5CC8D0 / #10302F | Fitness+, check-ins |
| onaccent | #FFFFFF | #FFFFFF | Text on accent and hero |

## Type
- Headings: **Manrope** ExtraBold. The system rounded font is an acceptable fallback.
- Body: **Inter**, or the system font (SF Pro).

## Patterns
- Bottom tabs (LARD-90): Today (home), Week, Larder, Shop. The Kitchen and Train tabs were folded into these on 5 Dec 2026.
- Fitness tab (LARD-92, 7 Dec 2026): this week and next week, and the plan settings (sessions a week, days you can train, HIIT on or off) with Rebuild my plan. Exercise still shows on Today and Week. Each tab's main action is a full-width bar pinned above the tab bar (Today: Log food, LARD-91).
- Use-by labels: red for urgent, amber for soon, blue tint for fine.
- Touch targets are at least 44 pt.

## Plan tab (LARD-80)
- **Day cards**, today first with an accent border and a "Today" tag. Each card has breakfast, lunch and dinner rows: a slot icon (accent tint when planned), slot label, title, time and what to buy, and a tick once cooked. Empty slots are a quiet "+ Add".
- **Moving:** drag a meal onto any slot, or touch and hold for "Move to…" (pick a meal and day). A taken slot swaps. VoiceOver gets "Move to…" and "Remove" as actions on each meal.
- **Not cooked?** A warm (`warntint`) banner for the oldest uncooked meal from the last 3 days: Move to today (primary), Pick a day, Cooked it, Skip it. Folded, a 2×2 grid.
- **Use-by warning** before a move that makes something fresh go off first, one line per meal.
- **Unfolded:** the day list on the left, meal ideas on the right.

## Apple Watch
- watchOS ignores the dark (luminosity) variants in the asset catalogue, and the Watch is always dark. So the Watch app and complications use the system's semantic styles (`.primary`, `.secondary`, `.quaternary` for card backgrounds and ring tracks) plus the `accent` colour. They don't use the iPhone's `surface` or `ink` tokens. Approved by Design, 1 Dec 2026.
- Complications use `.widgetAccentable()` and `Color.accent`, so tinted watch faces recolour them.

## Feel (LARD-81)

- Haptics: light tap, medium on Use 1, selection on ticks, moves and tab changes, success on Cooked it, Add to plan and Accept, error on failed saves. All go through `Feedback` (Services/Feedback.swift).
- Sounds: soft tap, tick-off, Cooked it ding, timer chime (recipe step timers). `.ambient` session, so the silent switch mutes them. Settings > Sounds (default on). Sources in `docs/credits.md`.
- Animation: snappy 0.3 s spring (`Animation.larder`), off with Reduce Motion. Pantry counts roll, shopping ticks pop, plan meals slide between day cards (matchedGeometryEffect), the Plan my week draft fills in a day at a time, ideas fade up as they arrive, and Cooked it bounces with a small burst of dots before its alert.
- Tabs: the tab view always gets compact width, so it never moves to the top; each tab gets the real size class back. On the Duo unfolded, iOS shows it as a rail at the bottom-right edge.

## Step timers (LARD-82)

- A step that mentions a time gets a tap-to-start chip under it. A range ("25–30 min") shows the range and counts down the lower figure.
- Running timers sit in a tray above "Cooked it": time left, step and recipe, +1 min, pause, cancel. Two rows show; more scroll.
- Timers are app-wide and survive leaving the recipe or relaunching. In the app they chime and buzz; with the app away or the phone locked, a local notification plays the chime. If notifications are off, the tray says so.
- No Live Activity yet: it needs a new iPhone widget extension target.
