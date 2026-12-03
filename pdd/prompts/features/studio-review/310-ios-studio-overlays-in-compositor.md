# Prompt: Text, stickers and climb tags drawn by the Studio compositor

**File**: pdd/prompts/features/studio-review/310-ios-studio-overlays-in-compositor.md
**Created**: 2026-12-02
**Project type**: Native iOS feature (Swift / SwiftUI): code lands in this repo.
**Chain**: `pdd/prompts/features/studio-review/PLAN.md` → P2. Built on `studio-v2` (33418cad).
**Context**: `pdd/context/project.md`, `pdd/context/conventions.md`, `pdd/context/decisions.md`

## What changes for the user

Nothing they have to learn. The text, stickers and climb tags they see in the Studio's preview
are now the same pixels the exported video and a "Save to original" bake get: one piece of code
draws them for both. Before, the preview drew them with SwiftUI and the export with a Core
Animation layer tree, so they could differ (padding, wrapping, shadow, the turn, the fade). In
the preview a text line may sit a little differently than before, because it now shows exactly
what the file will hold. Dragging, pinching and selecting an overlay work as before.

## Goal

PLAN P2. Today the video is drawn by `StudioCompositor` (prompt 300) and text, stickers and climb
tags are drawn twice: SwiftUI in the preview (`StudioOverlayCanvas`) and a Core Animation tree in
the export (`StudioOverlays.makeAnimationTool`, `AVVideoCompositionCoreAnimationTool`). The
simulator's Core Animation tool draws no glyphs, so no test has ever seen a letter of an exported
Studio text. This job makes the render plan list them and the compositor draw them, in the
preview and the export, so preview == export by construction, and the simulator can check text.

## Context the implementer needs

- `StudioRenderPlan` (pure) lays out clips, transitions and picture-in-picture;
  `StudioComposer.assemble` puts sources on tracks and emits one `StudioCompositionInstruction`
  per segment; `StudioCompositor.compose` draws a segment with Core Image in the output's encoded
  values (prompt 304's colour fix).
- `StudioOverlays.makeAnimationTool` is also used by `ReelExporter` (reel captions + scorebug),
  `ClipShareService` ("Share with heart rate": HR tile + title block) and `RacketVideoLibrary`
  (shared-rally captions). None of those uses `StudioCompositor`.
- The editor composes a climb tag's text ("Attempt N", "by setter") with
  `KilterClimbCaption.composeClimbTag` in `StudioEditorViewModel.renderedOverlays` before handing
  the project to the composer and the canvas. The overlay reference capture (prompt 307) passed
  the raw text, so its tag has one line.
- The phone's overlay reference (`SnappetTests/GoldenFrames/OverlayReference/`, prompt 307,
  recaptured 2026-11-29 with prompts 308 and 321) is the "before" picture of the Core Animation
  export.

## Approach

### 1. The plan (pure, `Features/WorkoutTracker/StudioOverlayPlan.swift`)

- `StudioRenderPlan.OverlayLayer`: one text, sticker or climb tag as the compositor draws it:
  its look (`OverlayLook`: the text's string, font, weight, italic, colour, highlight, font size
  and wrap width in canvas pixels; or the sticker's symbol, colour, point size and size cap), its
  centre in canvas pixels (top-left), its turn, its time window and its opacity (fixed or
  keyframed).
- `overlayLayers(_:canvas:totalDuration:)`: every non-video overlay with content, in overlay
  order (the later one on top), with the sizes `StudioOverlays` used: text 5 % of the canvas
  height × scale (climb tag 4 %), at least 8 px; wrap width 0.9 × canvas width − 24; padding
  12 × 6 px; highlight at 55 % with an 8 px corner; a climb tag has a black highlight unless it
  has its own; sticker point size 12 % of the height × scale, at least 24.
- `overlayOpacity(_:at:)` and `visibleOverlays(_:at:hidden:)`: shown over `[start, end)` (half
  open, prompt 325's rule; a window that reaches the end of the timeline is shown to the end), at
  the overlay's opacity, or its keyframes read with `StudioGeometry.value` (the editor's rule,
  easing included).
- `textBox(textSize:)` and `overlayPlacement(boxSize:center:rotationDegrees:)`: the box around
  measured text and where a box goes (turned about its centre, positive = clockwise on screen,
  the editor's direction, prompt 321).
- `climbTagContent(_:setter:)`: the one composition of a climb tag's text, used by the editor's
  view model and the golden / reference scenes.

The overlays are a function of time, not cut into the plan's segments: the instruction list does
not change when an overlay is added, moved or edited, so the preview can show an overlay edit
without rebuilding the player item.

### 2. Drawing (`Services/`)

- `StudioOverlayRaster` (new): rasterises an `OverlayLook` once into an 8-bit sRGB premultiplied
  bitmap at one pixel per output pixel, and keeps it (key = the look; at most 64 kept). Text with
  Core Text (`CTFramesetter`: measured and drawn by the same engine, centred lines), the
  highlight as a rounded rectangle, a soft black shadow when there is no highlight (blur 10, 60 %, matched to the phone reference).
  Stickers with `StudioOverlays.stickerImage` (prompt 308: the tinted symbol). Thread-safe; the
  compositor calls it from its render queue.
- `StudioOverlayFeed` (new, `Sendable`, a lock): the overlay layers of one composition, plus the
  ids hidden while the canvas draws them. The export's feed is fixed; the preview's can be
  updated in place.
- `StudioCompositor.compose`: after picture-in-picture, each visible overlay's bitmap is turned
  upright, placed (whole pixels when not turned), turned, converted to the output's encoded
  values like every other layer, faded to its opacity, and laid on top. Per frame: a dictionary
  lookup and a few Core Image transforms; no text is laid out per frame.
- Colour: the bitmaps are sRGB, tagged; Core Image converts them into the output buffer's colour
  space like the video layers (prompt 304), so the blend is in the output's encoded values, as
  the Core Animation tool blended. The output is SDR BT.709 in every case (HDR and P3 sources are
  converted before the compositor), so an overlay's white is the output's white, never above it,
  and the overlay is drawn after the source's tone mapping, so an HLG clip does not change it.

### 3. Callers

| Caller | Text, stickers, climb tags | HR tile and its own overlays |
|---|---|---|
| Studio preview (`StudioEditorViewModel`) | compositor (live feed) | SwiftUI tile, unchanged (311) |
| Studio export (`StudioComposer.export`) | compositor | Core Animation tool, unchanged (311) |
| "Save to original" / "Replace original" bakes (`ClipBakeService` via `StudioComposer`) | compositor | Core Animation tool |
| Reels (`ReelExporter`) | keeps the Core Animation tool for its captions | scorebug: Core Animation (P10 retires `ReelExporter`) |
| "Share with heart rate" (`ClipShareService`) | none (its title block is its own layers) | Core Animation, unchanged |
| Shared rally video (`RacketVideoLibrary`) | keeps the Core Animation tool for its captions | — |

`StudioOverlays.makeAnimationTool` keeps drawing text kinds for the three callers that are not
the Studio; `StudioComposer` hands it only the HR tile now.

### 4. The editing canvas

`StudioOverlayCanvas` no longer draws a resting text, sticker or tag: the compositor's frame
shows them. Each keeps an invisible hit box of the drawn size (from the same bitmap), its
selection outline, gestures and accessibility. While it is dragged or pinched, the canvas draws
the item itself from the same bitmap (so it looks the same), the feed hides it from the
compositor, and on drop the model changes, the feed moves it, and one redraw is asked of the
paused player (the player item's video composition is set again). A selected overlay outside its
time window, or fainter than 15 %, is drawn by the canvas as before so it stays grabbable.
Every overlay-only edit (text, style, size slider, time window) updates the feed and asks for a
redraw at most every 50 ms; it does not rebuild the player item.

## Tests

- `StudioOverlayPlanTests` (pure): sizes, padding, wrap width, default highlight; window gate
  (half open, end of timeline), keyframes; order; hidden ids; turn direction; climb tag text.
- `StudioOverlayRasterTests`: bitmap size and transparency; highlight colour; shadow only without
  highlight; a wrapped line; cache identity; a sticker is the tinted symbol.
- `StudioOverlayCompositorTests`: the compositor draws text glyphs on the simulator; a live feed
  update moves an overlay in a paused preview; a hidden overlay is not drawn; overlays on the P3
  and HLG fixtures have the same colours as on BT.709.
- `StudioOverlayReferenceComparisonTests`: the reference scenes (text, sticker, climb tag)
  rendered through the compositor on the simulator, export and preview, compared element by
  element with the phone's frames; and the comparison fails for a missing element, the wrong
  turn, a black-box sticker, a 4 px shift, a wrong colour and a wrong time window.
- Golden frames: `text`, `stickers`, `climb-tags` stop being placeholders.
- Export timing: 20 s at 1080×1920 with 3 texts, 2 stickers and a tag, before and after.

## Owed on device

1. Settings → Developer → Studio render check → Run: every scene passes except `text`, `stickers`
   and `climb-tags`, which say "measured" (not gated on a phone yet). Copy the report and send their
   measured lines, so their phone limits can be set and they can be gated.
2. "Capture overlay reference": the text, sticker and climb-tag frames now come from the
   compositor. Compare them with the committed (Core Animation) reference by eye and with
   `StudioOverlayReferenceComparisonTests`' measures; the HR frames are unchanged (311).
3. Export a real clip with a text line (highlight, turned), a sticker (coloured, scaled, turned)
   and a climb tag with "Attempt N", and compare the file with the preview: same place, size,
   colour, turn, wrap and timing.
4. The same with an HDR clip from the camera: the overlays are not washed out or too bright.
5. Drag, pinch and edit text on the phone: the item follows the finger, there is no flash on
   drop, no double drawing at rest or at the start of a drag; a tap only selects. Play the
   preview and change a text's style: the change shows within a few frames (the simulator could
   not run this, see the review follow-up 4).
6. Re-export a project that has opacity keyframes on a text, sticker or tag: the fade follows the
   editor (held at the first keyframe, eased) — on purpose different from the old export.
7. "Save to original" with a text overlay: the baked clip shows it as the preview did.

## Results

### Comparison with the phone's reference (`StudioOverlayReferenceComparisonTests`)

Each element is measured in its own region against the known fixture picture (a pixel counts when
a channel differs from the pattern by more than 40; pixels within 3 px of a pattern edge are left
out on both sides, since both encoders smear them). Measured, simulator compositor (export) vs the
phone's Core Animation export:

| Element | Pixels | Centre | Box | Turn | Colour (mean RGB) |
|---|---|---|---|---|---|
| "REP PR" (white, shadow), f5 | 3741 / 3787 | 1.0 px apart | 156×36 / 158×37 | −0.7° / −0.3° | (206, 196, 188) / (204, 193, 184) |
| "Second go" (italic on yellow, 10°, 80 %), f15 | 9860 / 9775 | 0.9 px | 236×93 / 235×93 | 11.9° / 12.2° | (127, 122, 102) / (117, 114, 94) |
| star, f10 | 7520 / 7507 | 0.5 px | 130×123 / 129×124 | round | (253, 248, 248) / (253, 248, 247) |
| flame (2×, −20°), f10 | 31446 / 31462 | 0.0 px | 211×234 / 211×234 | 68.8° / 68.9° | (255, 149, 0) / (253, 149, 0) |
| climb tag, f10 | 20661 / 20315 | 1.0 px | 357×59 / 357×59 | 0° / 0° | (97, 97, 92) / (93, 91, 88) |

"Second go" is absent on frames 5 and 27 in both (0–1 pixels). The preview path measures the same
within a pixel or two and a few levels. The first run used a shadow blur of 6 for text with no
highlight: "REP PR" then had 3162 pixels at (224, 219, 214), lighter than the phone's — the Core
Animation shadow spreads further. A blur of 10 matches (3741 pixels, 2–4 levels).

**Tolerances** (`StudioOverlayReferenceComparisonTests.tolerance`), each about twice the largest
natural difference above and under the smallest mistake below:

| Measure | Limit | Largest natural | Why |
|---|---|---|---|
| present | ≥ 150 px | 0–1 px when absent; ≥ 3598 when present | absent vs present is three orders apart |
| pixel count | within 35 % | 5 % (preview "REP PR") | a missing glyph line or a box twice as big fails |
| centre | 2.0 px | 1.0 px | the 4 px shift measures 4.2–4.6 px |
| box | 8 px per side | 2 px | the black box measures 318×352 vs 211×234 |
| turn | 4° | 0.4° | the wrong direction measures 21° (text), 38° (flame) apart |
| brightness | 16 levels | 10 ("Second go": the yellow blended a little lighter) | a black box is 160 levels darker |
| channel balance (R−G, G−B) | 10 levels | 6 | the orange highlight: 26 vs 3 in R−G; the red flame: 193 vs 104 |

A plain per-channel colour limit did not work: the compositor's yellow box is about 8–10 levels
lighter in every channel, and the orange-for-yellow mistake moves the channels by only 11–12 each.
Brightness and channel balance apart separate them.

**The comparison fails for each mistake** (rendered through the compositor, export, unless noted):

| Mistake | What fails |
|---|---|
| the flame removed | flame: "missing here, drawn in the reference (0 vs 31462 pixels)" |
| "Second go" turned −10° | centre 15.5 px; turned −9.1° vs 12.2° |
| the flame turned +20° | box 205×258 vs 211×234; turned −72.7° vs 68.9° |
| a black-box flame (prompt 308's bug, painted into the frame) | 66664 pixels vs 31462; box 318×352; colour (0, 0, 0) |
| "REP PR" 4 px right | centre 4.4 / 4.3 / 4.4 px on its three frames |
| the tag 4 px down | centre 4.6 px |
| an orange highlight for the yellow | colour (128, 102, 103) vs (117, 114, 94) |
| a red flame for the orange | colour (254, 61, 48) vs (253, 149, 0) |
| "Second go" shown to the end | drawn on frame 27, missing in the reference |
| "Second go" from 0.6 s | missing on frame 15 |

### Colour, HDR and wide colour (`StudioOverlayCompositorTests`)

- Orange #FF9500, white and grey #808080 stickers over a BT.709, a Display P3 and an HLG clip, on
  the export and the preview: orange (255, 149, 0), white (255, 255, 255), grey 128–129 on all six.
  The overlay is drawn after AVFoundation converted the source to SDR BT.709, so the source's
  colour space and its HLG brightening (prompt 304, "Found") do not reach it, and it is never
  brighter than the output's white.
- The yellow highlight blended over the clip: compositor (230, 151, 35), the Core Animation tool
  on the simulator (which draws boxes) (228, 152, 30): the same blend in encoded values.

### Export time (`StudioOverlayExportTimingTests`, iPhone 17 Pro simulator, iOS 26.5)

20 s at 1080×1920, four clips, 3 texts (one wrapped on a turned highlight at 80 %, one keyframed),
2 stickers and a two-line climb tag:

| | Export | Peak memory over baseline |
|---|---|---|
| Before (Core Animation tool, `1f621e00`) | 340.6 s (0.06× real time) | +567 MB |
| After (compositor) | 19.8 s (1.01× real time) | +445 MB |

The simulator's offline Core Animation renderer is very slow (and draws no glyphs), so the
"before" overstates what a phone pays; the phone numbers are owed (the render check's timed
export has no overlays; this test can be run on a device the same way).

### Golden frames

New, for the reasons above (no old image to replace): `text-f003/f009/f015/f023/f024`,
`stickers-f010`, `climb-tags-f010/f029/f030/f045` (10 PNGs). Looked at each: the text frames show
"REP PR", "Second go" turned clockwise on yellow (frames 9–23 only) and "Fade in" growing; the
sticker frame a white star, an orange flame leaning left, a faint pink heart; the tag frames
"Pinch Me · V5 · 40° / Attempt 2" on the dark chip (frames 10, 29) and "Blue Crux / 6c · 40° /
Attempt 3" on blue (30, 45) — one tag on each frame at the cut. **No existing golden image
changed**: the 66 earlier frames pass unchanged (none of those scenes has text, a sticker or a tag).

### Runs (iPhone 17 Pro simulator, iOS 26.5, own simulator and derived data)

- New classes: `StudioOverlayPlanTests` (13), `StudioOverlayCompositorTests` (10),
  `StudioOverlayReferenceComparisonTests` (7): Executed 30 tests, 0 failures after the shadow and
  colour-measure changes above (first run: 3 failures, all the "REP PR" shadow colour).
- Full unit suite: Executed 3925 tests, 12 skipped, 9 failures — all in two
  `StudioSelfCheckPlanTests` that counted 66 golden files and required every overlay's `content`
  to be a fixture name (true only for picture-in-picture). Fixed; `StudioSelfCheckPlanTests` and
  `StudioOverlayExportTimingTests` re-run: Executed 24 tests, 0 failures. Every golden-frame test
  passed in the full run.
- UI: `LiveWorkoutStudioWalkthroughTests`, `StudioHRTimingUITests` (2), `StudioSelfCheckUITests` (now 18 scenes pass, `text` among them), `StudioTimelineTouchUITests` (3): Executed 7 tests, with 0 failures. `scripts/ci-ui-shard.py --check`: ok (no new UI class).
- Device compile (`generic/platform=iOS`, Debug, fresh folder): BUILD SUCCEEDED.

## Not done

- **The paused player's redraw** (setting the item's video composition again after an overlay edit)
  is not tested on a player: the tests show that the same video composition draws the feed's new
  state (`testThePreviewsLiveFeedChangesWhatIsDrawn`, through `AVAssetImageGenerator`) and that the
  editor updates and hides in the feed without a rebuild, but not that a paused `AVPlayer` shows the
  new frame at once. "Owed on device" 5.
- The reel maker, "Share with heart rate" and the shared rally video keep the Core Animation tool
  (see the table above); nothing there changed.
- The HR tile is prompt 311's; its reference frames are not compared here.
- The device render check gets the three overlay scenes through the golden list (they run on the
  phone against the simulator's images); the phone limits of prompt 327 were set without text, so
  a text frame may fail there on glyph edges. If it does, the report's measured lines say by how
  much.

## Review follow-up (2026-12-02)

The review of #512 found no race, crash, changed golden or loosened gate; it asked for these.

1. **Hit box vs picture.** The 24 pt minimum was applied to the drawn picture, stretching a small
   one during a drag (a landscape climb tag ~13 pt tall drawn 24 pt). Now the picture is drawn at
   its own size and only the hit box grows (`StudioRenderPlan.chipSizes`, tested).
2. **Picture cache.** A byte budget of 80 MB, least recently used out first; emptied when the
   Studio closes and on a memory warning. The canvas measures hit boxes without drawing
   (`pictureSize`) and draws only cached pictures during a gesture, so the Size slider does not
   rasterise on the main thread.
3. **Hand-over on rendered frames** (feed generation reported by the compositor), not on fixed
   delays: no darker double drawing at the start of a drag, no gap after a slow render. A tap is
   not a drag. Tested with the feed's rendered generation, and the 1 s fallback.
4. **Paused redraw.** New instruction objects and a zero-tolerance seek
   (`StudioComposer.redrawPaused`). `testAPausedPlayerShowsAnOverlayEditAfterTheRedraw` uses a real
   `AVPlayer` with `AVPlayerItemVideoOutput`: paused, the moved sticker is on a shown frame 6 ms
   after the redraw (limit 1 s). `testAPlayingPlayerShowsAnOverlayEditWithinAFewFrames` asks the
   same while playing (limit 0.5 s), but the simulator's test host does not run the player's clock
   (the time stayed at 0.5 s while "playing", also with the host clock as its source), so it skips
   itself there: **owed on device**. Found on the way: an output frame can arrive from before the
   redraw, so the test waits for a frame with the change rather than taking the next one.
5. **Undo / Redo** update the preview's feed at once.
6. **The canvas reads windows with the timeline's length** (the last frame was drawn twice), and a
   selected faint overlay is topped up to 15 % instead of drawn again at 15 %.
7. **Text picture**: shadow margin 2 × blur, the frame's slack below the text (it sat a pixel
   high), a text taller than the canvas is cut there (tested).
8. **Owed on device, added**: re-export a project that has opacity keyframes on a text, sticker
   or tag: the fade now follows the editor (held at the first keyframe, eased), on purpose
   different from the old export.
9. **Device render check**: the `text`, `stickers` and `climb-tags` scenes are *measured, not
   gated* on a phone (`gatedOnDevice = false`, status `measured`, their numbers and the frames over
   the limits in the report) until a phone run sets their limits; the simulator gates them as
   before. Owed on device 1 now reads: all non-overlay scenes pass; copy the report and send the
   three scenes' measured lines so their phone limits can be set.

The golden images `text-*` and `climb-tags-*` were recorded again for item 7 (the shadow's faint
edge and the text a pixel lower; introduced by this PR, no older image changed); `stickers-f010`
is unchanged.

Runs after the follow-up (iPhone 17 Pro simulator, iOS 26.5): full unit suite, Executed 3936 tests,
with 13 tests skipped (the new playing-player test among them) and 0 failures; every golden-frame
test passed. UI: `LiveWorkoutStudioWalkthroughTests`, `StudioHRTimingUITests` (2),
`StudioSelfCheckUITests`, `StudioTimelineTouchUITests` (3): Executed 7 tests, with 0 failures. Device
compile (`generic/platform=iOS`, Debug, fresh folder): BUILD SUCCEEDED.

## Re-review follow-up (2026-12-02)

1. **A redraw never replaces a seek.** `StudioOverlayRedraw.decide(player:seekInFlight:)` (pure,
   tested): paused with no seek in flight → redraw now; a seek in flight (a rebuild's resume, a
   scrub) or a player waiting to play → later (retried when the seek ends or the status changes);
   playing → not needed. The redraw seeks to the editor's playhead in the player's time, through
   the seek gate. `testARedrawRightAfterASeekLandsOnTheSeeksTarget` (real player): a seek to 0.2 s
   in flight, then the redraw: the frame shown is source frame 6 (the target) with the edit, and the
   player rests at 0.2 s.
2. **Playing hand-over** waits 4 frame durations after the rendered frame (AVPlayer renders ahead).
3. **Picture cache**: a live feed's looks are pinned (never dropped for the budget); the size
   cache is capped (512) on both paths. Tested with six 4K stickers over the budget: nothing is
   drawn twice while the feed lives.
4. **Two quick drags**: the second drag ends the first's hand-over at the same rendered frame
   (tested). 5. **An overlay removed mid-drag** stops being live and canvas-drawn (tested).
6. A selected faint overlay gets the full 15 % top-up as soon as its drag starts.
7. The playing-player test skips only on the simulator (`#if targetEnvironment(simulator)`, "simulator
   only"); on a device it fails if the player does not play.

Runs after the re-review follow-up (iPhone 17 Pro simulator, iOS 26.5): the touched classes
(`StudioOverlayPlanTests`, `StudioOverlayCompositorTests`, `StudioEditorStateTests`,
`StudioMediaPlanTests`, `StudioCompositorRenderTests`): Executed 121 tests, 1 skipped (the playing
player, simulator only), 0 failures. Full unit suite: Executed 3940 tests, with 13 tests skipped and
0 failures. The four Studio UI classes: Executed 7 tests, with 0 failures. Device compile
(`generic/platform=iOS`, Debug, fresh folder): BUILD SUCCEEDED.
