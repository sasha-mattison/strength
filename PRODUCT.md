# Product

<!-- impeccable:product-schema 1 -->

## Platform

ios

## Users
One person (the owner) who lifts on a Push/Pull/Legs split, 2–3 sets of 4–8 reps per exercise, and logs in lb. They use the app about equally in two situations:
- **In the gym:** logging mid-set, with quick glances between sets, sweaty hands, and the phone on a bench.
- **Afterwards:** reviewing history, stats, the heatmap, charts and the muscle map.

## Product Purpose
A personal strength log that is faster and more honest than a notes app. It should make each session quick to record and make progress visible over weeks and months. Success means logging never gets in the way of training, and the progress views make the owner want to come back.

## Positioning
- Built for one lifter's real program. Each exercise has its own double-progression rule; bench press uses 6 reps / +10 lb.
- The workout system is inspired by Bevel's Strength Builder: a set table, set types, supersets, RPE, and muscle freshness. The freshness model is the app's own, not Bevel's.
- Everything stays on the device.

## Operating Context
- Native iPhone app (SwiftUI, iOS 18). It is built on Linux with xtool and sideloaded with a free Apple ID that has to be re-signed every 7 days.
- There is no simulator or Xcode preview, so every visual check happens on the owner's iPhone.

## Capabilities and Constraints
- **Workout:** a day picker that suggests the day done longest ago, and resuming an unfinished workout.
  - Set table: Set | Previous | weight | reps | ✓, pre-filled from the last workout. A set counts only once it is ticked.
  - Set types: Warm-up, Working, Failure, Drop, Cool-down.
  - Supersets and circuits, plus drag-to-reorder mode.
  - Rest timer with a local notification and PR banners.
  - Finish sheet: RPE, strain, PRs, weight per muscle, and template updates.
- **History:** volume heatmap, stats by range, volume per exercise, e1RM charts, PR records, and editing of past workouts.
- **Muscles:** front/back body map with freshness (Recovered/Fatigued/Depleted) and 7-day load.
- **Templates:** days, exercises searchable from an 887-exercise library, supersets, and per-exercise rules.
- **Settings:** lb/kg, themes (Default, OLED Black, Chalk, Iron), 6 accent colors, appearance, text size, CSV export, and auto-update of templates.
- **Data:** GRDB/SQLite on the device. Data survives re-installs but not deleting the app.

## Brand Commitments
- Name: "Strength".
- Must keep:
  - the four themes and the six accent choices
  - native iOS feel: navigation, sheets, the system keyboard, swipe actions
  - SF Pro
- Must not borrow branding from Bevel, Hevy or Strong.

## Evidence on Hand
- The owner's own logged data exists on the device.
- App icon and design assets are in progress under `Design/`, made by a separate Figma pass.
- There are no testimonials or metrics; none should be invented.

## Product Principles
1. Logging speed comes first. No animation may delay ticking a set or typing a number.
2. It should feel native: familiar iOS patterns, with craft added on top rather than replacing them.
3. Effects should be earned rather than gimmicky. Motion marks real moments: ticking a set, a PR, finishing a workout, progress appearing.
4. Progress should be visible: History and the muscle map should reward coming back after training.
5. Personalization is part of the identity: themes and accents are features, not skins to drop.

## Accessibility & Inclusion
- Respect Dynamic Type (the app has its own text-size override) and Reduce Motion.
- Keep tap targets large enough for gym use.
