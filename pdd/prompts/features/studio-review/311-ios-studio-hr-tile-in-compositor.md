# Prompt: The heart-rate tile drawn by the Studio compositor

**File**: pdd/prompts/features/studio-review/311-ios-studio-hr-tile-in-compositor.md
**Created**: 2026-12-03
**Project type**: Native iOS feature (Swift / SwiftUI): code lands in this repo.
**Chain**: `pdd/prompts/features/studio-review/PLAN.md` → P3. Built on `studio-v2` (bbbf9012).
**Context**: `pdd/context/project.md`, `pdd/context/conventions.md`, `pdd/context/decisions.md`

## What changes for the user

- The heart-rate tile in the Studio's preview is now the same pixels the exported video and a
  "Save to original" bake get: one piece of code draws it for both. Dragging and resizing the tile
  work as before; while a finger is on it, the canvas draws it (as before), and at rest the video
  shows it.
- **An export with a heart-rate tile is no longer darker** than one without. The Core Animation
  tool's export drew the video under the tile 4–11 levels darker (prompt 319's fourth pass).
- In the preview the tile's number now steps like the file's (the export's 60 readings per clip),
  instead of following every frame, and the preview shows no live blur behind the card (the file
  never had it). The gauge's arc steps with its reading instead of gliding between readings.

## Goal

PLAN P3. The heart-rate tile is the last Studio overlay drawn by `AVVideoCompositionCoreAnimationTool`
(`StudioOverlays.hrTileLayer`), in the export only; the preview drew it with SwiftUI
(`HRTileView`). Move it into `StudioCompositor`, in the preview and the export, the way prompt 310
moved text, stickers and climb tags, so that nothing in a Studio export uses the Core Animation
tool.

## Context the implementer needs

- Prompt 310 (`310-ios-studio-overlays-in-compositor.md`): `StudioRenderPlan.OverlayLayer` /
  `OverlayLook`, `StudioOverlayRaster` (pictures, 80 MB LRU), `StudioOverlayFeed` (one per
  composition, live in the preview), the compositor drawing pictures, the canvas hand-over
  (`overlayGestureChanged`, `canvasDrawnOverlayID`), `StudioOverlayRedraw`.
- The tile's values: `ClipHeartRate` → `HROverlayValues.resolveTile` → `ResolvedHRTile` with each
  metric's display segments (prompt 309, one resolver). The segments already carry
  `readingFraction` and the reel cut steps 2 ms before a cut (325). The per-clip windows (115) and
  the baked-clip time map (305/306/326) are in the samples and the window `clipHRContent()` makes.
- The composer placed each clip's tile on its slot (`placedHR`, owned stretch, prompt 303) and the
  Core Animation tool gated it with `gateKeyframes` (half open since 325).
- Other callers of the Core Animation tool: `ClipShareService` ("Share with heart rate": the HR
  tile and the title block), `ReelExporter` (captions and the scorebug tile), `RacketVideoLibrary`
  (shared-rally captions). None uses `StudioCompositor`.

## Approach

### 1. The plan (pure, `Features/WorkoutTracker/StudioHRTilePlan.swift`)

- `PlacedClipHR` moves here (pure data). `HRSlot` (a clip's slot and owned stretch, from
  `PlacedMain`) and `placedHR(slots:clipHRByID:sessionSamples:sessionTile:totalDuration:)`: one
  tile per clip with content that owns a stretch, else the session tile over the whole timeline
  (the old `makeAnimationTool` fallback).
- `HRTileLayer`: a placed tile on the canvas: its `ResolvedHRTile`, samples, slot, visible window
  (`hrTileGate`, the composer's rule), the box in canvas pixels, the opacity (at least the legible
  floor), the dot's keyframes and the chart's box.
- `hrTileShown(_:at:)`: shown over `[start, end)`, to the end when the window reaches it. At the
  handover `s == e` exactly one tile is drawn.
- `hrTileLook(_:at:)` (`HRTileLook`, Hashable): the tile's face at a moment: style, box size,
  samples, and every metric's reading from `HROverlayValues.segment(in:atFraction:)` at the slot
  fraction, the rule the export's opacity gates applied. Two moments with the same readings have
  the same face, so the face is rasterised once per reading.
- `hrDotKeys` / `hrDotPoint` / `hrDot` (`HRDotLook`): the chart's playhead dot, keyed as the export
  animated it (`HRChartGeometry.playheadKeyframes` over the display series, strictly rising, first
  0 and last 1, linear between keys), coloured by the zone of the bpm under it.
- `hrOverlayLayers(_:at:)`: for each shown tile, its face and its dot as two `OverlayLayer`s
  (`kind .hrTile`, `look .hrTile` / `.hrDot`, id `hrTileOverlayID`), made for that frame.

### 2. Drawing (`Services/`)

- `StudioHRTileRaster` (new): the Core Graphics port of `hrTileLayer`, element by element, with
  the same `HRTileLayout`, `HRTileStyle` and `HRChartGeometry` numbers, in the same bottom-left
  space: the glass card and hairline, the card's shadow (of everything on it, one transparency
  layer), template chrome, the chart (panes, ticks, area, glow, zone-banded stroke through a
  clip, peak label), the hero / field / chip / pill / gauge / zone-bar slots, and Core Text for the
  tabular rounded font. Core Animation shadow radii are drawn as a blur of radius × 10/3 (prompt
  310's measured match). The dot is its own small picture.
- `StudioOverlayRaster`: `OverlayLook.hrTile` / `.hrDot` go through the same cache, the same 80 MB
  budget; they are never pinned (they change with the readings).
- `StudioOverlayFeed`: keeps the composer's `hrSlots` and the heart-rate content;
  `update(heartRate:)` changes the content in place; `frame(at:)` adds the tile's layers on top of
  the text, unless the canvas hides `hrTileOverlayID`.
- `StudioComposer.assemble`: the feed gets the slots and the content for the preview and the
  export; **no `animationTool`** is set any more. `StudioCompositionInstruction.enablePostProcessing`
  is false (a test seam keeps `true` for the old-way timing).

### 3. Callers

| Caller | HR tile |
|---|---|
| Studio preview (`StudioEditorViewModel`) | compositor (live feed; the same content the export gets) |
| Studio export, "Save to original" / "Replace original" bakes | compositor |
| "Share with heart rate" (`ClipShareService`) | Core Animation tool, unchanged |
| Reels (`ReelExporter`) | Core Animation tool, unchanged (P10 retires it) |
| Shared rally video (`RacketVideoLibrary`) | — (captions only, Core Animation tool) |

So **the Core Animation path is removed from the Studio** (no Studio composition sets an
`animationTool`), and `StudioOverlays.makeAnimationTool` / `hrTileLayer` **are kept** for the three
callers outside the Studio.

### 4. The editing canvas

`HRTileEditorView` draws only the frame and its handles over the compositor's tile (an invisible
face of the tile's size keeps the `studioHRTile` id). A drag or a corner resize reports its start
and end (`hrTileGestureChanged`), which hands the tile over exactly like a text
(`overlayGestureChanged(hrTileOverlayID)`): the feed hides it, the canvas draws `HRTileView` (no
live blur, closer to the compositor's), and after the drop the canvas keeps it until a frame with
it is rendered. With no compositor (a refused composition) the canvas draws it, as before. Every
tile edit (design, metrics, frame, opacity, chart, a clip's HR window) updates the feed's content
and asks for a redraw; none rebuilds the player item.

## Acceptance criteria

1. [x] **The HR tile is drawn by the compositor in preview and export**, from the 309 resolver's
   segments: number, unit, the zone chart and its marker, the glass look. Per-clip HR windows
   (115), baked-clip timing (305/306/326 `BakedTimeMap`), reel cut steps 2 ms before each cut
   (325) and `readingFraction` are kept: they are inside the samples, the window and the segments
   the compositor reads.
2. [x] **Exactly one tile on the transition frame.** A pure unit test of the window rule at `s == e`
   (`StudioHRTilePlanTests.testExactlyOneTileAtTheHandoverInstant`), and the golden scene
   `hr-tile-transition` frames 20 / 21. (The overlay reference's `ref-hr-tile-transition-f021`
   documented the old double tile in the 2026-11-26 capture; the current capture has one.)
3. [x] **Same base brightness with and without an HR tile**
   (`StudioHRTileCompositorTests.testTheBaseIsTheSameWithAndWithoutTheTile`).
4. [x] **The Core Animation overlay path is removed from the Studio export**; kept for "Share with
   heart rate", reels and the shared rally video (table above).
5. [x] **Golden frames and the overlay reference**: `hr-tile` and `hr-tile-transition` scenes,
   measured, not gated, on a phone; the reference comparison
   (`StudioHRTileReferenceComparisonTests`); README and `knownWrongFrames` reviewed.
6. [x] **Performance**: a face is drawn once per reading (the dot is a separate picture), under the
   80 MB LRU; the self-check's timed export is unchanged (it has no tile).

## Tests

- `StudioHRTilePlanTests` (pure): one tile at `s == e` and on every frame of a transition; the last
  tile to the end; the gate is the export's; session fallback and empty owned stretch; box,
  opacity floor, chart and dot; the face steps with its segment (two faces in thirty frames); a
  cut step 2 ms early; a gauge's fraction; the dot keys and interpolation; the feed (on top,
  hidden by id, updated in place).
- `StudioHRTileCompositorTests`: the base with and without a tile (preview: identical; export:
  within the encoder's noise); no Core Animation tool, no post-processing; glyphs, curve and glass
  on the simulator; drawn once per reading; under the budget with 200 faces of a 4K tile; the
  editor's hand-over and in-place update.
- `StudioHRTileReferenceComparisonTests`: the two reference scenes, export and preview, element
  by element (card, number, curve, dot) against the phone's frames; and the comparison catching a
  4 px shift, a missing chart, a wrong number, a dot from the wrong moment.
- `StudioHRTileExportTimingTests`: 20 s at 1080×1920 with a tile per clip (60 readings, a zone
  pill, the chart), the compositor vs the Core Animation tool (marker `.timing`); a small run in
  every suite.
- Golden frames: `hr-tile-f003/f014/f015/f027`, `hr-tile-transition-f010/f020/f021/f035`.

## Results

### Base brightness (`StudioHRTileCompositorTests`, iPhone 17 Pro simulator, iOS 26.5)

`ref-hr-tile` (540×960) rendered with and without its tile, every pixel more than the card's
shadow + 16 px from the tile compared (369 684 pixels a frame):

| Path | Frames | Mean brightness with / without | Largest difference | 99th percentile | Mean |
|---|---|---|---|---|---|
| preview | 3, 15, 27 | 119.46 / 119.46, 119.47 / 119.47, 119.47 / 119.47 | 0 | 0 | 0.000 |
| export (H.264) | 3, 15, 27 | 119.46 / 119.46, 119.47 / 119.46, 119.47 / 119.46 | 7, 5, 5 | 0 | 0.026, 0.010, 0.010 |

The export's few differing pixels are the encoder coding a block next to the tile differently.
Limits: brightness within 0.5, mean under 0.5, 99th percentile at most 2; the preview exactly 0.

### Comparison with the phone's reference (`StudioHRTileReferenceComparisonTests`)

Compositor (simulator export) vs the phone's Core Animation export, frame 3 of `ref-hr-tile`
(the other five frames and the preview path measure the same within a pixel or two):

| Element | Pixels | Centre | Box | Colour (mean RGB) |
|---|---|---|---|---|
| card | 47517 / 47459 | 0.8 px apart | 336×156 / 334×155 | (86, 86, 76) / (78, 78, 72) |
| number "152" | 2873 / 2919 | 0.9 px | 129×51 / 128×51 | (242, 243, 246) / (242, 243, 245) |
| curve | 549 / 612 | 5.3 px (along the line) | 288×24 / 291×26 | (183, 121, 60) / (171, 125, 73) |
| dot (white disc) | 10 / 8 | 1.3 px | 6×6 / 5×5 | (226, 236, 254) / (249, 250, 253) |

The card is 8 levels lighter: the video under the glass is the compositor's lighter base (the
reference's is the tool's darker one). The handover frame (transition f21) has one tile in both,
with the second clip's dot at 0.3 of its chart (212.9 vs 213.1 px). The curve is a 2.6 px line:
which of its pixels pass the saturation cut depends on the encoder's 4:2:0 colour (the preview's
line measures greener, (157, 140, 82)), so its centre moves along the line by up to 5.4 px; it has
its own looser tolerance (centre 8 px, balance 40). Tolerances: card and number as prompt 310's
(centre 2 px, box 8 px, count 35 %, brightness 16, balance 12); the dot present from 4 pixels,
centre within 3 px.

**The comparison fails for each mistake:**

| Mistake | What fails |
|---|---|
| the tile 4 px right | card: centre 4.7 / 5.1 / 5.0 px; number 4.3–4.6 px; dot 5.5 px |
| no chart | curve: missing here (0 vs 612 pixels); the number moves (centre 23.5 px, 160×64) |
| "88" for "152" | number: centre 29.6 px, 88×51 vs 128×51 |
| the dot of frame 27 against frame 3 | dot: centre 231.7 px |

### Golden frames

New: `hr-tile-f003/f014/f015/f027` (the number 118 up to frame 14, 131 from frame 15, the dot
moving along the sparkline) and `hr-tile-transition-f010/f020/f021/f035` (frame 20 the first clip's
tile, 131, its dot at 0.67; frame 21 the second's only, 118, its dot at 0.3). Looked at each. No
existing golden image changed. On a phone both scenes are measured, not gated
(`gatedOnDevice = false`), until a phone run gives their numbers.

### Performance

- Thirty frames of a clip whose number changes once draw two faces and a few dot pictures, each
  once (`testTheTileIsDrawnOncePerReading`).
- Forty faces of a 1080×1920 tile (about twice the budget) keep the cache under 80 MB at every
  step (`testTheTilesPicturesStayUnderTheBudget`).
- The self-check's timed export has no tile: unchanged.
- Export time (`StudioHRTileExportTimingTests`, `.timing` marker, simulator): 20 s at 1080×1920,
  four clips, each with a hero tile (60 readings), a zone pill and the chart: **compositor
  12.2 s (1.64× real time)**; the same composition the old way (no tile in the compositor, the
  Core Animation tool drawing it) 34.6 s (0.58× real time). The simulator's offline Core Animation
  renderer is slow, so the "before" overstates what a phone paid; the phone's numbers are owed.

## Owed on device (the fourth-style automated pass)

1. Settings → Developer → Studio render check → Run: every scene passes except `hr-tile` and
   `hr-tile-transition`, which say "measured". Send their measured lines so they can be gated.
2. "Capture overlay reference", and commit it: the heart-rate frames are now the compositor's
   (lighter base, compositor tile). Compare with the committed ones by eye and with
   `StudioHRTileReferenceComparisonTests`' measures; update the frozen `renderer` string.
3. Export a real clip with an HR tile, and the same clip without: the video away from the tile is
   the same brightness (the phone's fourth pass measured 4–11 levels darker before).
4. Export two clips with a dissolve and a tile: one tile on every frame, the second clip's from the
   middle of the dissolve; the number steps, the dot moves along the curve.
5. A baked clip (with a trim, at 2×) next to an unbaked one: the tile's bpm is the recording's at
   that moment in preview and export (prompt 306's checks, now through the compositor).
6. Drag and resize the HR tile in the preview: it follows the finger, no flash or double tile at
   the drop; edit its template, metrics, opacity and chart switch while paused and playing.
7. "Save to original" with a tile: the baked clip shows it as the preview did.
8. "Share with heart rate" and a reel with a scorebug: unchanged (still the Core Animation tool).
9. Timed: export 20 s with a tile per clip (`StudioHRTileExportTimingTests` with `.timing`) on the
   phone, for the phone's numbers.

## Runs

iPhone 17 Pro simulator, iOS 26.5, own simulator and derived data:

- New classes: `StudioHRTilePlanTests` (11), `StudioHRTileCompositorTests` (6),
  `StudioHRTileReferenceComparisonTests` (5), `StudioHRTileExportTimingTests` (2, the 20 s one
  with `.timing`), and `StudioGoldenFrameTests` (35, the two tile scenes among them): 0 failures
  after the curve and dot got their own tolerances (first run: 3 curve differences, the 4:2:0
  colour above) and the budget test was made smaller (the first, 200 faces of a 4K tile, took 269 s).
- Full unit suite: Executed 3965 tests, 12 skipped, 4 failures, in two tests that put the Core
  Animation tool on a Studio composition to compare with it (`ReelNumberAtCutTests`' exported zone
  bar, `StudioOverlayCompositorTests`' highlight blend): Studio instructions no longer ask for
  post-processing, so the tool drew nothing. They now copy the instructions with
  `copied(postProcessing: true)`; re-run with `StudioComposerProfilingTests` and
  `StudioHRTileExportTimingTests`: Executed 32 tests, 2 skipped, 0 failures.
- UI: `LiveWorkoutStudioWalkthroughTests`, `StudioTimelineTouchUITests` (3) passed.
  `StudioHRTimingUITests` (2) failed first: they read the tile's number from the SwiftUI tile's
  texts, which the canvas no longer draws. The tile's frame now carries what the compositor's tile
  shows as its accessibility label ("118 BPM", `compositorHRTileText`, which VoiceOver reads too),
  and the tests accept the number within 0.1 bpm of the ramp (the tile steps like the file).
  `StudioSelfCheckUITests` failed once on opening the `cut` scene's frames under load (every scene
  passed, `hr-tile` and `hr-tile-transition` included). Re-run: `StudioHRTimingUITests` (2),
  `StudioSelfCheckUITests`, `StudioTimelineTouchUITests` (3): 6 tests, 0 failures.
  `scripts/ci-ui-shard.py`: no new UI class.
- Device compile (`SnappetDevice`, `generic/platform=iOS`, Debug, fresh folder): BUILD SUCCEEDED.

## Review follow-up (2026-12-03)

The review of #514 asked for these.

1. **The preview's tile was stale when the Studio opened.** The first preview build runs in
   `onAppear`, before the view loads the overlay context (the session's max / rest HR, the
   profile), and `setOverlayContext` did not push anything to the feed: the preview's zones used
   the 190 fallback and profile metrics were missing until the first overlay edit, while the
   export resolved fresh. `setOverlayContext` now refreshes the preview's overlays.
   `testThePreviewsTileTakesTheContextLoadedAfterTheFirstBuild` (a Studio with real heart rate
   and a session max HR of 150, the context loaded after the first build): the feed's tile has
   max HR 150 and equals the export's. Without the fix it fails (190).
2. `testTheGateIsTheExportsRule` compared the gate with itself (the old function calls the new
   one); now `testTheGateIsTheSlotNarrowedToTheOwnedStretch` checks literal windows.
3. The editor test's feed checks never ran (no slots, no heart rate). It now runs on a Studio with
   a session's heart rate, a clip's capture row and the clip's slot in the feed, and unwraps the
   tile (the dropped frame's centre and width are checked).
4. **A tile fades as one group.** The face and the dot were faded separately, so below full
   opacity the curve showed through the dot (the Core Animation tool faded the tile's tree once).
   The compositor now lays the dot on its face and fades the pair once.
   `testTheTileFadesAsOneGroup` draws the tile over black with `StudioCompositor.compose` and
   reads the dot's centre in the blend's encoded values: at 100 % (255, 138, 0), at 50 %
   (128, 69, 0), half. With the faces faded apart it reads (191, 104, 0) and fails.
5. The HR timing read-out (`StudioHRTimingDebug.exportPlaced`) reports the per-clip tiles only
   (`StudioComposer.placedHR`), never the session-wide fallback, so prompt 306's "one clip, one
   tile" check cannot pass on the fallback.
6. **The per-clip heart rate is cached** on everything it reads (series, clips, source lengths,
   capture clocks, max / rest HR, kcal, HRV, profile, the tile), compared by value; the session
   tile likewise. Every overlay-only edit pushes the heart-rate content to the feed, slider ticks
   and text drags included; they now read the cache.
   `testTheClipsHeartRateIsNotResolvedAgainForATextEdit`: a text added and dragged ten times
   resolves nothing; a tile opacity edit resolves once; a new context once.

Runs after the review follow-up (iPhone 17 Pro simulator, iOS 26.5, own simulator and derived
data): `StudioHRTilePlanTests` (11) and `StudioHRTileCompositorTests` (9): 20 tests, 0 failures;
with the fixes 1 and 4 taken out, their two new tests fail as above. Full unit suite, end to end:
Executed 3968 tests, with 12 tests skipped and 0 failures. UI: `LiveWorkoutStudioWalkthroughTests`,
`StudioHRTimingUITests` (2), `StudioSelfCheckUITests`, `StudioTimelineTouchUITests` (3): 7 tests,
0 failures.
