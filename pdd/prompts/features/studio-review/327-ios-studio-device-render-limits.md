# Prompt: The Studio render check's phone limits, from the first phone runs

**File**: pdd/prompts/features/studio-review/327-ios-studio-device-render-limits.md
**Created**: 2026-11-28
**Project type**: Native iOS feature (Swift / SwiftUI): code lands in this repo.
**Chain**: `studio-review/PLAN.md`, a follow-up to prompt 304 (the render check). Built on
`studio-v2` (82b6c5f2, after #501).
**Context**: `pdd/context/project.md`, `pdd/context/conventions.md`, `pdd/context/decisions.md`

## Goal

Prompt 304's debug "Studio render check" (Settings → Developer) compares each Studio scene,
rendered on the phone, with golden images made on the simulator. Its phone limits were a first
guess "to be set from the measured lines after the first phone run". This prompt sets them from
the phone runs, so a pass on the phone means the Studio draws what the simulator draws, and the
check still catches the mistakes it exists for.

## Context the implementer needs

- Three phone runs (iPhone 13 Pro Max, iOS 27.2.1, the build with prompts 304–322, 2026-11-26 and
  2026-11-27). Reports: `s319-runs/d1-selfcheck/apptmp/studio-self-check/report-1.txt` and
  `s319-runs/p1-selfcheck/apptmp/studio-self-check/report-{1,2}.txt`. The 36 other `report-*.txt`
  under `s319-runs/` are copies of the p1 pair. Each run gave 10 passed, 5 failed, 6 skipped. The
  runs agree to within 2 levels.
- The 5 failures (crop, transition-zoomIn, rotated, ken-burns, combined) fail only the region mean.
  No per-pixel limit is exceeded. Each failing frame was saved (`frames-1/…-rendered.png`).
- The limits are in `StudioSelfCheck.tolerance(for:on:)`
  (`ios/App/Snappet/Features/WorkoutTracker/StudioSelfCheckPlan.swift`). The comparison is
  `StudioGoldenCompare` (same folder).

## What the measurements say

The saved frames were compared with the golden images one 16 × 16 square at a time. Every large
region mean sits on a colour edge: up to 15.7 there, at most 4.0 in squares where the golden is
one colour. In those edge squares the brightness is right (mean brightness off by ≤ 1.3) and
only the colour has moved. The phone places the colour of a sharp colour edge a little
differently. One limit of ~20 for every square would let through a dropped filter (14.3), a
picture-in-picture a tenth off (8.1–18.2) and an eased dissolve (17.4). So the region mean is
split into flat and edge squares, and each square's mean brightness gets its own limit. The
picture-in-picture is small, so every square it changes is an edge square. Its mistake shows up
as brightness.

## Approach

- `StudioGoldenTolerance.edgeMean: Double?`: the region-mean limit for squares where the golden
  image has an edge (a channel varies by more than `StudioGoldenCompare.edgeRange` = 16 over the
  square and the half-square around it). `nil` = the same as `mean`. The simulator's tolerances
  leave it `nil`, so they work exactly as before.
- `StudioGoldenTolerance.brightnessMean: Double?`: a limit on how far one square's mean brightness
  (BT.709) may be off, flat or edge. `nil` = not checked (the simulator).
- `StudioGoldenCompare.Result` gains `maxFlatMean` / `maxEdgeMean` / `maxBrightnessMean` (and
  their squares). `passed` checks each against its limit. `summary` names them when the tolerance
  has them. `diffImage` outlines a square that is over its own limit.
- New device limits (below). Brightness and colour go up just enough that no measured pixel
  counts as differing. That lets one square be held to 5 %, under a one-pixel line across it.
- Report: the tolerance lines add ", at an edge 20.0, region brightness 4.0". The measured lines
  add "(flat …, at an edge …), region brightness …". The "first guess" line is replaced by a note saying where the
  numbers come from (`StudioSelfCheck.deviceToleranceNote`).

## The limits

| | Brightness | Colour | Frame | One square | Region mean, flat | Region mean, edge | Square brightness |
|---|---|---|---|---|---|---|---|
| Simulator export (unchanged) | 10 | 8 | 0.2 % | 6 % | 3 | 3 | none |
| Simulator preview (unchanged) | 24 | 22 | 0.5 % | 10 % | 6 | 6 | none |
| Phone export, old guess | 28 | 24 | 1 % | 15 % | 8 | 8 | none |
| Phone export, measured max | 31 | 17 | 0.09 % | 6.25 % | 4.0 | 15.7 | 3.0 |
| **Phone export, new** | **39** | **22** | **0.5 %** | **5 %** | **6** | **20** | **4** |
| Phone preview, old guess | 32 | 26 | 1.5 % | 20 % | 10 | 10 | none |
| Phone preview, measured max | 31 | 19 | 0 | 0 | 3.3 | 15.4 | 1.1 |
| **Phone preview, new** | **39** | **24** | **0.5 %** | **5 %** | **6** | **20** | **4** |

Margins: brightness, colour, edge mean and square brightness are the measured max × 1.25,
rounded up. Preview uses the export's square brightness, because only 2 preview frames were
saved. The flat mean is 4.0 × 1.5 = 6, the simulator preview's own limit. The margin is larger
because the passing scenes did not save frames, so their flat squares are unknown. The frame and
square shares measured 0 at the new brightness and colour limits: 0.5 % is the simulator
preview's share, and 5 % is under 6.25 %.

### Each scene: the measured region mean against the old and new limits

Largest of the three runs. "Flat / edge" is known only for frames the phone saved (the ones
that failed); for the others only the overall value is in the report, and it is under both new
limits when it is under 6, and under the edge limit in every case.

| Scene | Export, measured | Preview, measured | Old (8 / 10) | Flat / edge, from saved frames | New (flat 6, edge 20) |
|---|---|---|---|---|---|
| cut | 6.8 | 7.6 | pass | not saved | pass if ≤ 6 where flat |
| trim-speed | 7.0 | 7.6 | pass | not saved | as above |
| crop | 10.5 | 10.8 | **FAIL** | export 1.2 / 10.5; preview 2.0 / 10.8 | pass |
| base-frame | 5.5 | 3.6 | pass | not saved | pass |
| base-frame-blur | 6.9 | 4.0 | pass | not saved | pass if ≤ 6 where flat |
| filters | 7.9 | 8.4 | pass | not saved | pass if ≤ 6 where flat |
| transition-dissolve | 5.5 | 6.1 | pass | not saved | pass if ≤ 6 where flat |
| transition-fadeThroughBlack | 5.4 | 5.9 | pass | not saved | pass |
| transition-slideLeft | 7.4 | 6.1 | pass | not saved | pass if ≤ 6 where flat |
| transition-slideRight | 6.0 | 6.4 | pass | not saved | pass if ≤ 6 where flat |
| transition-zoomIn | 8.5 | 7.6 | **FAIL** (export) | export 2.2 / 8.5 | pass |
| pip | 7.1 | 7.5 | pass | not saved | pass if ≤ 6 where flat |
| rotated | 15.7 | 15.4 | **FAIL** | export 4.0 / 15.7; preview 3.3 / 15.4 | pass |
| ken-burns | 10.0 | 9.8 | **FAIL** (export) | export 1.3 / 10.0 | pass |
| combined | 11.1 | 8.5 | **FAIL** (export) | export 2.2 / 11.1 | pass |

Per-pixel values (every scene, both paths) are under the new brightness 39 and colour 22 / 24,
so no pixel counts as differing. In every saved frame the flat squares are ≤ 4.0 and every
square's brightness is ≤ 3.0. For the scenes that did not save frames, neither value is known.
Both are at most the scene's overall region mean. The phone run below settles it.

## What the phone limits still catch, and what they do not

Caught (unit tests at the phone's tolerances): the block one frame out, one pixel out, or
missing; a 64 × 64 area 8 levels warmer; a missing small box or tag; a box one or two pixels out;
a missing 12 % white tile; a dropped warm / cool filter; a filter dropped under an adjust; the
combined scene's second clip without its filter; a picture-in-picture a tenth too opaque or too
faint; an eased dissolve. Each of these fails its scene. One frame does pass: frame 22 of "a tenth
too faint" is halfway up the opacity ramp, so it is only half a tenth off (square brightness 3.6
against 4). Frames 35 and 38 of the same scene fail.

Not caught on a phone: a filter at the wrong strength (5.2 and 4.2 in a flat square). Room for
the phone's own 4.0 rules out a flat limit under 5. The simulator preview has the same gap, and
the simulator's export check (3) catches it.

## Output

- `StudioGoldenCompare.swift`: `edgeMean`, `meanAtEdges`, `brightnessMean`, `edgeRange`, the flat /
  edge split and the square brightness in `compare`, `summary` and `diffImage`.
- `StudioSelfCheckPlan.swift`: the device limits, `Worst.flatMean` / `edgeMean` / `brightnessMean`,
  the report lines, `deviceToleranceNote`.
- Tests: `StudioSelfCheckPlanTests` (pinned tolerances, limits vs measured, one-pixel shift at every
  tolerance, the phone's edge colour passes / the same change where flat fails, report text),
  `StudioGoldenCompareTests` (the synthetic mistakes at the phone's tolerances too),
  `StudioGoldenMutationTests` (rendered mistakes at the phone's tolerances too).
- `pdd/context/decisions.md` (2026-11-28 entry), `docs/knowledge-graph/data.js` (the render check's node).

## Acceptance criteria

- [x] Simulator tolerances unchanged; every golden-frame and mutation test passes as before.
- [x] Device limits as in the table, each above the measured maximum (test).
- [x] The one-frame shift, one-pixel shift and missing block fail at all four tolerances.
- [x] The rendered mutations (except the wrong strength, documented) fail at the phone's tolerances.
- [x] Report text no longer calls the limits a first guess.
- [x] Pure, unit-tested; no platform imports outside Services.
- [x] `decisions.md` updated with the numbers.

## Owed on device

1. Settings → Developer → Studio render check → Run, on the iPhone 13 Pro Max. Expected:
   **all 15 non-placeholder scenes pass** (6 placeholders skipped). Copy the report; its
   measured lines now give each scene's flat and edge region mean and its square brightness.
   If a flat value is over 6 or a brightness over 4, open that scene's difference picture
   before changing any number.

## Test plan

1. Full `SnappetTests` on the simulator (own sim, iOS 26.5).
2. `SnappetUITests/StudioSelfCheckUITests` (the render check on the simulator still passes every scene).
3. Device compile (`generic/platform=iOS`).

## Where the phone limits stop (review of #505)

These pass on a phone and fail on the simulator:
- A 1-pixel shift of an edge between two colours of similar brightness, such as red and blue at
  y = 160. A unit test pins it.
- A thin wrong-colour element (about 4 pixels or less) at an edge, with similar brightness.
- A 1-pixel stroke up to 38 levels off in brightness.

The mutation tests use clean simulator frames, so "caught on a phone" means "caught on clean
frames at the phone's limits". Some margins are thin: 3.6 against 4 for the faint
picture-in-picture.
