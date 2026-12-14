---
version: 1
slug: "app"
primary_target: "app"
related_targets: []
---

# Surface brief: Strength app (all tabs), mode Operate, platform ios

## Direction: Meet Board
World: a powerlifting meet — attempt board, the three judges' lights, calibrated plate colours. Contributes type, palette roles, density and one signature move only; layout, navigation and controls stay stock iOS (TabView, NavigationStack, inset grouped List, sheets, swipe actions, system keyboard).

- Type: SF Pro. Numbers (weights, reps, totals, timers) are the board: bold/heavy, monospaced digits, rounded-free, slightly condensed width where space is tight. Labels small semibold uppercase captions with tracking.
- Palette: themes + accent unchanged (accent drives interactive elements). World adds two semantic roles: judge white (lights: white on dark themes, near-black ink on Chalk) and plate colours (red 55/25kg, blue 45/20, yellow 35/15, green 25/10, white/grey 10/5) used only as thin ticks on barbell weight cells, derived from the heaviest plate per side.
- Signature move: three judges' lights. A completed set shows three lights instead of a single check; ticking fires them left→right (≈60 ms stagger) with a rigid haptic. A PR is a "good lift" call: lights + gold medal banner with heavy haptic. The finish sheet is an attempt card: header block (day, date, duration) and a grid of each exercise's top set as attempt cells revealing in sequence.
- Progress moments: heatmap columns fill left→right once on appear; charts draw in; body-map muscles fade in by state.
- Never: confetti, glow halos, plate colours as decoration elsewhere, any animation that blocks input. Reduce Motion: no stagger/scale; crossfade only.
