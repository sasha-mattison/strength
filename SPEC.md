# Strength — Spec (v1)

Personal strength-training tracker for one user (an iPhone, lifting in lb, running Push/Pull/Legs, 2–3 sets of 4–8 reps per exercise).

## Platform & build
- Native SwiftUI iPhone app, minimum iOS 18.
- Built on Linux with [xtool](https://github.com/xtool-org/xtool) (SwiftPM `Package.swift` + `xtool.yml`).
- Signed with a free Apple ID (xtool password mode); expect periodic re-install. Data must survive re-installs.
- Name: **Strength**, bundle ID `com.sasha.strength` (xtool prefixes it for free accounts).
- **Step 0 — spike:** a tiny test app run on the device first, to check GRDB, Swift Charts, local notifications, and `@Observable` macros under xtool.

## Storage
- SQLite via GRDB, with explicit migrations. Device only; sync is a later feature.
- Every set saves the moment it is logged. An unfinished session survives the app being killed, and reopening offers "Resume workout".

## Navigation
Three tabs: **Workout**, **History & Stats**, **Templates**. Settings sit behind a gear icon.

## Workout system (v2, inspired by Bevel's Strength Builder)
- **Starting a workout:** the user picks a day (Push / Pull / Legs / custom) or an empty workout. Each day shows "last done N days ago", and the day done longest ago is highlighted as a hint. The Workout tab also shows a muscle-freshness body map.
- **Set table:** each exercise shows every planned set as a row: Set | Previous | weight | reps | ✓.
  - Sets are created when the workout starts, pre-filled from the last time the exercise was done (warm-ups first, then main sets matched by position). With no history the rows start blank.
  - Typing saves straight away. A set counts only once it is **ticked**. Ticking fills the blank sets of the same type after it, starts the rest timer, and flags PRs.
  - **Unticked sets are discarded when the workout is saved.**
  - Tap "Previous" to copy last time's numbers. Swipe a row to delete it; "Add set" copies the last row.
- **Set types:** Warm-up, Working, Failure, Drop set, Cool-down. Tap the set badge to change the type. The old AMRAP flag became Failure.
  - Volume, PRs, e1RM and muscle load count only completed Working, Failure and Drop sets.
- **Supersets and circuits:** link an exercise with the next one, in a workout or in a template. 2 linked exercises form a superset and 3 or more a circuit. Inside a group, rest starts only after the last exercise.
- **Progression:** the table is pre-filled with last time's numbers. The double-progression rule (rep target and increment per exercise; bench press is 6 reps / +10 lb) only shows as a text hint.
- **Rest timer:** each exercise has its own rest time (2:00 compound / 1:30 isolation by default); warm-ups rest at most 60 s. It can be adjusted by ±15 s or skipped, and a local notification fires when it ends.
- **Finish screen:**
  - Summary: duration, sets, volume, strain (0–100), PRs, and weight lifted per muscle.
  - RPE slider (1–10), pre-filled with an estimate from the set types.
  - A template-update toggle, or automatic updating if **Auto-update templates** is on in Settings. The update saves exercises, order, set counts and supersets; skipped exercises stay in the template.
- **Muscle load and freshness:** these are our own model; Bevel doesn't publish its formulas.
  - Each completed hard set adds stimulus: 1.0, Failure ×1.25, Drop ×0.75, scaled by session RPE ÷ 7.5. Primary muscles get the full stimulus and secondary muscles half. Fatigue decays with a 24 h half-life.
  - Freshness compares remaining fatigue with the muscle's median session stimulus over 6 weeks: ≥0.75 Depleted, ≥0.3 Fatigued, otherwise Recovered. A muscle needs 3 sessions to calibrate.
  - The 7-day load shows hard sets and volume per muscle, compared with the 4 weeks before.
  - Shown as a front and back body map on the Workout tab and on a Muscles screen, which History also links to.
- **Strain:** 100 × (1 − e^(−total stimulus / 20)).
- **Crash safety:** every set is saved as you go. Reopening the app offers "Resume workout".
- Swap, add, skip, remove and reorder exercises during a workout. Replacing an exercise that already has ticked sets adds the new exercise after it instead.

## Units
- Global lb/kg setting; lb is the default. Each set stores the unit it was entered in and is converted only for display.

## Exercises & templates
- Exercise list: [free-exercise-db](https://github.com/yuhonas/free-exercise-db) (800+ exercises, Unlicense), bundled with the app. Its images are not used because the license does not cover them.
- Muscle, equipment, and category data are stored but muscle groups are not shown in v1.
- The user can add custom exercises.
- Template editor: the user builds every day themselves on first launch (no defaults). Search by name or muscle and filter by equipment. Per exercise: number of sets, rep target, increment, rest time, primary and secondary muscles, and a "count ×2" toggle for volume. Drag to reorder; long-press to superset an exercise with the next one. The user can add days beyond PPL.

## History & Stats tab
- **Heatmap:** GitHub-style, the last 12 months, scrollable to earlier years. Color intensity comes from the day's volume, in 5 levels set by quintiles of the user's own training days. Tapping a day opens that workout.
- **Volume definition:** weight × reps over working sets only (warm-ups excluded). Exercises with the ×2 toggle are doubled (dumbbells). Bodyweight lifts count added load only.
- **PRs:** estimated 1RM (Epley), heaviest weight, and best reps at a given weight, counting working sets only. New PRs are flagged during logging.
- **Charts:** e1RM over time for each exercise (Swift Charts).
- **Stats:** total volume ever; volume per exercise (sortable); totals of workouts, sets, reps, and time trained; current and longest weekly streak. Filter by All time / Year / Month.
- Past sets and sessions can be edited or deleted; PRs, stats, and the heatmap recompute afterward.

## Themes & customization
- Light / dark / system appearance.
- About 6 accent colors.
- Preset themes (e.g. Default, OLED Black, Chalk, Iron) that also tint the heatmap.
- Font-size option.

## Export
- CSV of every completed set: date, workout, exercise, set #, type, weight, unit, reps, session RPE, note. Shared through the iOS share sheet.

## Later (not v1)
Exercise videos, JSON backup/restore, sync across devices, alternate app icons, programs other than PPL, RPE/RIR, plate calculator.

## Dev setup (user actions)
1. Install the Swift 6.4 toolchain (swift.org/install/linux) and `usbmuxd`.
2. Download Xcode 27.1 `.xip` from developer.apple.com/download/all.
3. Install the xtool AppImage and run `xtool setup` (password mode; point it at the .xip).
4. Check that `swift sdk list` shows `darwin`.
