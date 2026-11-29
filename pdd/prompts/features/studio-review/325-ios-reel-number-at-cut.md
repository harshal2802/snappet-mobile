# Prompt: An exported reel's heart-rate number changes at the cut

**File**: pdd/prompts/features/studio-review/325-ios-reel-number-at-cut.md
**Created**: 2026-11-29
**Project type**: iOS
**Chain**: prompt 319's device pass, Found 6. Built on `studio-v2` (after #504).
**Context**: `pdd/context/project.md`, `pdd/context/conventions.md`, `pdd/context/decisions.md`

## What changes for the user

In an exported highlight reel, when one clip cuts to the next and the two were filmed at different
efforts, the scorebug's number (and its zone, and the %HRR arc) changes on the first frame of the
new clip. Before, it kept the old clip's number for up to about a second.

## Problem

Device pass of prompt 319 (iPhone 13 Pro Max, `ReelHRDeviceUITests`): the "Reel Efforts" session
reel put the +60 s clip (90 → 110 bpm) at 0–40.5 s and the +200 s clip (160 → 180) at 40.5–80 s.
In the exported file the number read 109 at 40.5 s, where the reading is 160.25, and 160 from
40.9 s. The chart's dot was on time, and the preview's numbers were right.

## Cause

The burned number is a step function. `HROverlayValues.segments(for:steps:)` reads the value at 60
evenly spaced points over the tile and holds each until the next; each step is a text layer the
export shows over its window. The two clips belong to one session, so they are one run of the
scorebug (prompt 309) and one tile: 60 steps over 80 s, 1.36 s apart. The cut fell between the
steps at 39.32 s and 40.68 s, so the old clip's 109–110 held over it. The dot is keyed from the
series itself (which has the cut in it), so it was right; the preview reads every frame.

## Change

- `ReelHeartRate` passes a run's cuts (where one clip ends and the next begins) to
  `HROverlayValues(cutsSec:)` (`values.cutFractions`).
- `HROverlayValues.segments`: besides the 60 steps, one step at each cut, put up `cutLeadSec`
  (2 ms) before it, reading the next clip's first reading. 2 ms is far less than a frame (33 ms),
  so the frame at the cut shows the new number whichever way its time rounds, and the frame before
  still shows the old one. The steps inside a clip are unchanged. Segments starting at a cut say
  so (`atCut`).
- `HROverlayValues.readingFraction(atVideoFraction:)`: the one place a reading is read at, for the
  preview (`ReelViewModel.previewHRTile`) and for every export step. Between a cut and the next
  clip's first reading it reads that first reading, so the preview also shows the new clip's
  number on the cut's exact instant (it showed the old clip's last one there).
  The preview's tile draws its chart dot at the same fraction: at a cut the dot moves at most
  3 ms early (2 ms lead + the 1 ms between two clips' readings) and is never held, because the
  next clip's chart always starts on its first frame (`ClipHR.renditionChartSamples` puts a
  point at the footage's start). The export's dot is keyed from the series and does not use it.
- **Accepted:** a frame on the output grid can land in `[cut − 2 ms, cut)`. Cuts sit on frame
  boundaries when the clips are whole frames long, but not always. When one does, that frame, the
  last one of the old clip, shows the new clip's number one frame early: about 2 ms in 33 ms (6 %)
  of cuts at 30 fps, 12 % at 60 fps. That is one frame, early, against up to 27 frames late
  before.
- `StudioOverlays.gateKeyframes` (new, pure, used by every opacity gate): a window is shown over
  `[start, end)`. It fades out in the last `eps` before its end, not after it. Before, at a
  boundary both readings were fully drawn at that instant: a frame landing exactly on a cut would
  have shown 110 over 160.
- `StudioOverlays.gaugeKeyframes` (pulled out, pure): the %HRR arc glides between steps as before
  but snaps at a cut, and a last key at a cut is held to the end rather than moved to 1.
- `ReelHRDebug` records the burned number's steps (`numberSteps`), and `ReelHRDeviceUITests`
  checks the number one frame before, at and just after each cut in a burned stretch.

### The Studio export and "Share with heart rate"

Checked; they did not have the lag. Each Studio clip has its own tile, shown over the stretch its
clip owns (prompt 303), so the switch at a transition is the gate between two tiles, not a step
inside one. "Share with heart rate" burns one clip. The half-open gate does fix the one shared
problem: at the transition's handover both tiles were fully drawn at that instant; now one is.

## Tests

`ReelNumberAtCutTests` (new):

- `testTheBurnedNumberChangesAtTheCut`: the phone's reel (40.5 s + 39.5 s, the seed's ramp). The
  burned number one frame before the cut is the easy clip's (109–110), at the cut and 10 ms after
  "160". The cut's step starts 2 ms before 40.5 s.
- `testWithoutTheCutTheNumberHeldTheClipBefore`: the same run without the cut reads "110" at
  40.5 s and 160 only from 40.68 s: the cause, on record.
- `testThePreviewReadsTheSameNumberAtTheCut`: the preview reads 160 at the cut (the export's
  number), 110 one frame before, and the same as the export at grid steps.
- `testInsideAClipTheStepsAreUnchanged`: every 0.25 s outside 40.4–40.7 s, the same reading as
  before.
- `testACutOnAStepChangesOnce`: a cut exactly on a step: one "160" segment, starts increasing.
- `testOneClipHasNoCut`.
- `testAtABoundaryOneReadingIsDrawn`, `testAtATransitionOneStudioTileIsDrawn`: the gates.
- `testTheGaugeSnapsAtACut`.
- `testTheExportedZoneBarChangesAtTheCut`: a real export on the simulator through the Core
  Animation tool (`StudioComposer.export`), the way `ReelExporter` burns on the phone: a 5 s reel
  of two clips of one session cut at 2.5 s (frame 75), the Broadcast scorebug with its zone bar.
  The simulator does not draw the digits, but it draws the zone bar's lit cell (a filled layer):
  zone 1 for the easy clip, zone 4 for the hard one. Frames 72, 74 must light zone 1 and 75, 76,
  78 zone 4. Before the fix the cut was between steps at 2.458 s and 2.542 s, so frames 75 and 76
  lit zone 1.

What is not covered off the phone: the digits themselves in a file (the number layer is gated by
the same segments and the same gate as the zone cell, so the zone bar stands in for it).

No golden image changed: the golden scenes have no heart-rate tile drawn.

`ClipHRCharacterizationTests` hashes `String(describing:)` of each resolved tile. The new `atCut`
field printed in every segment changed those hashes, not any value; the digest now leaves out the
default `, atCut: false`, so the recorded hashes stand unchanged (none of those surfaces has a cut).

### Runs (iPhone 17 Pro simulator, iOS 26.5)

- `ReelNumberAtCutTests` + `HROverlayValuesTests` + `ClipHRCrossSurfaceTests`: Executed 47 tests,
  with 0 failures. Measured: burned "110 one frame before the cut, 160 at it, 160 after it"; lit
  zone by frame 72: 1, 74: 1, 75: 4, 76: 4, 78: 4.
- With the cuts taken out again for one run (`cutsSec: []`): `ReelNumberAtCutTests` Executed 10
  tests, with 7 failures; burned "110, 110, 110"; lit zone 75: 1, 76: 1 (the bug, in the file).
- Full unit suite (`SnappetTests`): Executed 3827 tests, 13 skipped; the only failures were the 44
  characterization hash lines above, which pass after the digest change (`ClipHRCharacterizationTests`:
  Executed 4 tests, with 0 failures). No golden-frame test changed.
- UI: `FeedHRCardUITests`, `RecapClipExportUITests`, `LiveWorkoutStudioWalkthroughTests` (opens
  and exports a reel), `StudioSelfCheckUITests` passed. `StudioHRTimingUITests` timed out once
  waiting 90 s for its export on an overloaded Mac (load ~650) and passed when run again:
  Executed 1 test, with 0 failures.
- Device compile (`generic/platform=iOS`, Debug): BUILD SUCCEEDED.

## Review follow-up (2026-11-29)

- The half-open gates also fix the frame where two tiles are drawn at a transition's handover on
  the Core Animation path. `StudioOverlayReference.knownWrongFrames` and the overlay reference
  README say so: `ref-hr-tile-transition-f021.png` stays listed because the committed capture
  predates this prompt. The next phone capture replaces it, and then it comes off the list
  ("Owed on device" 5).
- `ReelHRDeviceUITests` skips its "outgoing clip's number before the cut" check when the two
  clips' readings are within 1 bpm (the check cannot tell them apart).
- The preview's chart dot reads at `readingFraction` too. Checked: the next clip's chart always
  starts on its first frame, so the dot is at most 3 ms early and never held. This is documented,
  and `testTheBurnedNumberChangesAtTheCut` pins it (first point after the cut ≤ 1.1 ms later,
  160.25 bpm).
- The one-frame-early case on the 30/60 fps grid is noted above as accepted.
- `ReelHeartRate.Run.cutsSec` is removed (only the test read it; the cuts are in
  `values.cutFractions`).
- Runs: `ReelNumberAtCutTests`, `ClipHRCrossSurfaceTests`, `HROverlayValuesTests`,
  `ClipHRCharacterizationTests`, `StudioOverlayReferenceCaptureTests`, `StudioStickerExportTests`,
  `StudioSelfCheckPlanTests`, `HROverlayWouldDrawTests`: Executed 79 tests. The one failure was the
  new pin's bpm tolerance (0.05, against 160.25 on the smoothed series). With the tolerance at
  0.5, `ReelNumberAtCutTests` re-run: Executed 10 tests, with 0 failures. The UI target
  (`ReelHRDeviceUITests`) compiled.

## Owed on device

1. Install this build, open "Reel Efforts" (the device seed of prompt 319) and make its highlight
   reel; export it.
2. Run `ReelHRDeviceUITests.testReelScorebugPerClipInPreviewAndExport` with the `SnappetDevice`
   scheme: it now prints and checks "cut at 40.50 s: 110 at -0.04 s, 160 at the cut, 160 at
   +0.01 s".
3. Pull `tmp/reel-debug/reel-1.mp4` and step frames around the cut (40.47, 40.50, 40.53 s): the
   number reads the easy clip's on the frame before and 160 from the cut's own frame.
4. In the Studio, a transition between two clips at different efforts: at the transition's middle
   one tile is shown, never two on top of each other.
5. Capture the overlay reference again on the phone (Settings → Developer → Studio render check →
   "Capture overlay reference", or `StudioSelfCheckDeviceUITests/testCaptureOverlayReference`).
   `ref-hr-tile-transition-f021.png` now shows one tile at the handover. Replace the committed
   file with it and remove it from `StudioOverlayReference.knownWrongFrames` (and the
   "Known wrong" section of `GoldenFrames/OverlayReference/README.md`).
