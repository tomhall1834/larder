# Spike: David Lloyd bio age in Larder (LARD-108, 7 Dec 2026)

**Status: findings only. Waiting for Tommy's decision before anything is built.**

## What David Lloyd has
- **BioAge** comes from the **Body Hub** kiosk in each club, not from the phone. It's worked out from measurements taken there (body composition, flexibility, metabolism and others). The David Lloyd Clubs app shows the results and how BioAge changes over time.
- Older clubs used **Boditrax** scanners, with a separate "David Lloyd boditrax" app (metabolic age, body fat, muscle, water and more). Body Hub seems to have replaced it.
- The David Lloyd Clubs App Store listing mentions Apple Health only for tracking exercise at two club brands (Harbour Clubs, Meridian). Nothing public says Body Hub results go to Apple Health. Older boditrax reviews say it had no Apple Health support.

## The three routes, in the order asked for
1. **Apple Health (HealthKit). Possible only for some numbers.**
   - **BioAge itself can't come this way.** HealthKit has no "biological age" type, so no app can write it there.
   - Body composition might: body fat %, lean body mass, weight, BMI. Larder can read those if the David Lloyd app writes them.
   - **Check on your phone:** Health → Browse → Body Measurements → Body Fat Percentage → Data Sources & Access. Is David Lloyd listed?
   - Reading them needs new Health permissions. CLAUDE.md lists the allowed types, so you'd need to OK adding them.
2. **Export or share. None found.** There's no public CSV, PDF or email export. Check the app's Body Hub results screen for a share button.
3. **Screenshot entry. Always works; my recommendation for BioAge.**
   - You take a screenshot of the Body Hub results in the David Lloyd app and pick it in Larder.
   - Apple's on-device text recognition (the Vision framework, no third-party code and no Claude call) reads the numbers into a form. You check and edit them, then save.
   - The results are kept privately, like weight and food logs, with the scan date. They show on Today as "BioAge 38 (scan 2 Dec)" with a small trend.
   - A few minutes of effort after each scan, which is typically monthly. It breaks only if David Lloyd changes the screen's wording, and you can always type the numbers in.

Not considered, as the ticket rules out: signing in to David Lloyd with your details, or using their private API.

## Update, 7 Dec evening: API question
- **Health:** Tommy checked. The David Lloyd app isn't listed as a source in Apple Health.
- **David Lloyd API:** no public API or developer programme found. The member app's own API is private, and the ticket rules it out.
- **Body Hub is EGYM's Fitness Hub.** BioAge is EGYM's measure. EGYM's APIs are for gyms and partner companies, not for apps individuals build.
- **EGYM's app:** EGYM's own member app has had Apple Health integration since late 2025. If Tommy's EGYM account (made at the club) works in it, it may write body numbers to Health. Larder could then read them, but still not BioAge itself, as Health has no such type. Unconfirmed: needs Tommy to try.
- **Your data on request:** UK GDPR gives Tommy the right to a copy of his data (a subject access request, or data portability) from David Lloyd or EGYM. That's a one-off file, not a live feed.
- **Recommendation unchanged:** screenshot entry with on-device text recognition for BioAge and its parts. Tommy can also try EGYM's app, for Health to supply body fat and muscle automatically.

## What I need from Tommy
- What does the Body Hub result screen in the David Lloyd app show? BioAge plus which numbers (body fat, muscle, water, visceral fat, metabolic age, grip, balance, flexibility, blood pressure)? A screenshot would be ideal.
- Does Apple Health show David Lloyd as a source for any body measurements? (See the check in route 1.)
- Which route should we build: screenshot entry for BioAge, HealthKit for any body numbers it writes, or both?

## Link to water logging (LARD-109)
- If Body Hub gives **body water %**, the daily water target could use it.
- Until then, LARD-109 uses a default target you can change.

## Sources
- EGYM, measuring body composition on the Fitness Hub: https://knowledge.egym.com/en/fitness-hub/body-measurements/measure-body-composition
- EGYM, Branded Member App Apple Health integration: https://us.egym.com/en-us/blog/branded-member-app-connected-update
- David Lloyd club gym page naming the EGYM Fitness Hub: https://www.davidlloyd.co.uk/clubs/newbury/club-facilities/gym/
- David Lloyd, "Do you know your biological age?": https://blog.davidlloyd.co.uk/fitness/biological-age/
- David Lloyd, Body Hub: https://davidlloyd.co.uk/bodyhub-at-davidlloyd
- App Store, David Lloyd Clubs: https://apps.apple.com/gb/app/david-lloyd-clubs/id1037992616
- App Store, David Lloyd boditrax: https://apps.apple.com/be/app/david-lloyd-boditrax/id1193983056
