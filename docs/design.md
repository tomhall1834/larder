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
- Bottom tabs: Kitchen, Plan, Shop, Today, Train.
- Use-by labels: red for urgent, amber for soon, blue tint for fine.
- Touch targets are at least 44 pt.

## Apple Watch
- watchOS ignores the dark (luminosity) variants in the asset catalogue, and the Watch is always dark. So the Watch app and complications use the system's semantic styles (`.primary`, `.secondary`, `.quaternary` for card backgrounds and ring tracks) plus the `accent` colour. They don't use the iPhone's `surface` or `ink` tokens. Approved by Design, 1 Dec 2026.
- Complications use `.widgetAccentable()` and `Color.accent`, so tinted watch faces recolour them.
