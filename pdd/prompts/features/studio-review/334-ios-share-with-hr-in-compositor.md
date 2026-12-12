# Prompt: "Share with heart rate" renders through the Studio compositor

**File**: pdd/prompts/features/studio-review/334-ios-share-with-hr-in-compositor.md
**Created**: 2026-12-12
**Project type**: Native iOS feature (Swift / SwiftUI): code lands in this repo.
**Chain**: `studio-review/PLAN.md`, cause 3 ("more than one burn heart rate into a video"); a
follow-up to prompts 300, 310 and 311 (one compositor for the Studio) and 309 (one heart-rate
resolver). Built on `studio-v2` (4b70dd8c, after #520).
**Context**: `pdd/context/project.md`, `pdd/context/conventions.md`, `pdd/context/decisions.md`

## Goal

The Studio review's aim is one renderer. Prompts 300, 310 and 311 moved the Studio export's
picture, its text, stickers and climb tags, and its heart-rate tile into one custom video
compositor (`StudioCompositor`), drawn the same in the preview and the export. Prompt 309 made one
heart-rate resolver for the feed, the share, the Studio and reels.

The Clips feed's "Share with heart rate" still rendered by itself: its own
`AVMutableVideoComposition`, the heart-rate tile through `AVVideoCompositionCoreAnimationTool`
(`StudioOverlays.makeAnimationTool`) and a title built as Core Animation layers in
`ClipShareService`. A second burn path is where the known doubts come from: a tile drawn
differently from the editor, a different orientation rule, different seconds for a reading, and a
picture 4–11 levels darker than the compositor's (found by prompt 319's fourth pass).

This prompt makes `ClipShareService.exportWithHeartRate` hand the Studio's composer a scene equal
to what the feed post shows, so the shared file is drawn by the same code as a Studio export.

## Context the implementer needs

- `ClipSharePlan.plan` (pure, prompt 160) already gives the render's inputs from the SAME payload
  the post draws: the kept range, the window's samples, the resolved tile (a session's Studio tile
  first, then the feed default, prompts 163 and 331), the title and the style. It returns `nil`
  for a photo, a reel, a baked clip and a clip with no heart rate; those share raw.
- The feed places a tile by its design, not by its Studio position (`ClipOverlayChrome`:
  `ClipOverlayStyle.posterSize` / `hAlign` at the style's edge). `ClipOverlayStyle.placed` is that
  placement on a render frame, and `titleOrigin` is the title's (out of the tile's way when they
  share an edge).
- `StudioComposer.assemble(resolved:…)` takes already-resolved `(TimelineClip, AVAsset)` pairs and
  per-clip heart-rate content (`clipHRByID`), and builds the composition with one
  `StudioOverlayFeed`. The compositor reads the tile's face and dot per frame from the clip's slot
  (`StudioRenderPlan.hrTileLook` / `hrDot`, prompt 311).
- The compositor could not draw the feed's title: a Studio text is one centred string on a
  highlight or with a shadow. The feed's title is a block (heavy line, semibold line, a white
  attempt chip) on a dark rounded chip or as plain shadowed text, left-aligned.
- The old share's lessons that must still hold: a sound track only when the source has sound, and
  a video composition made from the composition's own properties (-11838 / -16976 on a phone). The
  composer already does both.
- The golden-frame harness (prompt 304) renders a `StudioGoldenScene` through the export and the
  preview on the simulator; the compositor's overlays are Core Graphics pictures, so text is drawn
  there (it was the Core Animation tool the simulator could not draw).

## Approach

1. **`ClipShareScene` (pure, `Features/Feed/ClipShareScene.swift`).** `make(plan, assetDuration:,
   orientedSize:)` clamps the plan to the video's real length (`ClipSharePlan.clamped`) and gives a
   `Scene`: one `TimelineClip` trimmed to the kept range (speed 1, no crop or filter), the frame
   (`ClipEditGeometry.renderSize(for: .original, …)`, the composer's own rule for the video's
   upright size), the tile re-placed with `ClipOverlayStyle.placed` as that clip's
   `StudioClipHRContent`, and the title as a `StudioRenderPlan.ClipTitleLook`.
   `Scene.titleLayer(blockSize:)` is the title as one `OverlayLayer` at `titleOrigin`, shown to
   the end; `Scene.placedHR` is the tile's slot as the Studio's plan places it.
2. **The title block in the render plan (pure, `Features/Feed/ClipTitlePlan.swift`).**
   `ClipTitleLook` and `clipTitleLayout`: the poster's sizes scaled by the frame's width (the old
   layer tree's numbers), each line held to the block's widest. New cases
   `OverlayLook.clipTitle` and `OverlayKind.clipTitle`.
3. **`StudioClipTitleRaster` (`Services/`).** Measures the lines with Core Text and draws the block
   once (Core Graphics), kept by `StudioOverlayRaster` like a text line's picture.
4. **A fixed layer in the composer.** `StudioComposer.assemble(fixedOverlayLayers:)` →
   `StudioOverlayFeed(fixedLayers:)`: layers that are not made from an `OverlayItem`, drawn on top
   of the overlays' layers and under the tile. A Studio composition has none.
5. **`ClipShareService`.** `composition(for:asset:)` (the seam, no Photos): load the track's size
   and transform, make the scene, measure the title, call `assemble` with `.original`.
   `render(_:asset:)`: `StudioComposer.export(composition:)` at the highest quality, then the file
   is renamed to the share's `snappet-clip-<uuid>.mp4`. `exportWithHeartRate` resolves the Photos
   video and calls `render`; on the simulator, when that fails, it hands over the kept range with
   no overlay as before.
6. **Remove the old path.** The share's video composition, `titleLayer` and the `extraLayers`
   argument of `StudioOverlays.makeAnimationTool` go.

## Output

- New: `ClipShareScene.swift`, `ClipTitlePlan.swift`, `StudioClipTitleRaster.swift`,
  `ClipShareSceneTests.swift`, `ClipShareRenderTests.swift`, six golden images
  (`share-hr-f006/011/012/022.png`, `share-hr-top-f008/020.png`).
- Changed: `ClipShareService.swift` (the render), `StudioComposer.assemble` and
  `StudioOverlayFeed` (fixed layers), `StudioOverlayPlan.swift` / `StudioOverlayRaster.swift` (the
  new look), `StudioOverlays.swift` (`extraLayers` removed), `StudioGoldenScenes.swift` and
  `StudioGoldenRenderer.swift` (share scenes), the golden and self-check tests that list scenes.
- `docs/knowledge-graph/data.js`: `clips-share` now uses `studio-composer`; new nodes
  `clips-share-scene`, `clip-title-plan`, `studio-clip-title-raster`.
- `decisions.md`, `PLAN.md`.

## Acceptance criteria

- [x] `exportWithHeartRate` renders with `StudioCompositor`: the composition has its instructions
  and no Core Animation tool (`ClipShareRenderTests.testTheCompositionIsTheStudioCompositors`).
- [x] The mapping is pure and unit-tested: kept range (whole, trimmed, cut to a shorter video),
  frame (upright size, sideways source, even numbers), tile look and place (every edge, portrait
  and landscape, a trailing design), title (look, place on a shared and on a separate edge), and
  which reading is on which second for a whole and a trimmed clip (`ClipShareSceneTests`).
- [x] A baked clip and a reel have no share plan and so no scene: they share their own pixels,
  whose tile is on the seconds the bake's map gave (prompt 305). Nothing is drawn twice.
- [x] A share with no title has the frames of a Studio export of the same clip, trim and tile, on
  the export and the preview path
  (`ClipShareRenderTests.testAShareHasTheFramesOfAStudioExportOfTheSameClipAndTile`).
- [x] Golden frames: `share-hr` (built-in look, trimmed clip, the number's step on frames 11 / 12)
  and `share-hr-top` (top edge, HUD pill, plain title, landscape), gated on the simulator like
  every scene; measured, not gated, on a phone until a phone pass sets their limits (the rule of
  prompts 310 and 311).
- [x] Kept: sound only when the source has sound; the video's upright size at its own resolution;
  the simulator's kept-range fallback; a temp `snappet-clip-<uuid>.mp4`; `exportForSharing`
  (share without heart rate) is not touched.
- [x] The old drawing path is removed (`ClipShareService.titleLayer`, its video composition, and
  `makeAnimationTool(extraLayers:)`).
- [x] Unit suite green on the simulator; the app builds for a device.
- [ ] Phone check (below).

## Constraints

- Scope is "Share with heart rate" only. **Still separate, on the Core Animation tool:** the reel
  maker's scorebug and captions (`ReelExporter`, retired at PLAN P10) and the shared rally video's
  captions (`RacketVideoLibrary`). `StudioOverlays` stays for them.
- No model change, no new screen. Nothing is installed or run on the phone.
- A unit test on the simulator proves the composition and the simulator's encode; the phone's
  encoder and a real Photos video are checked only on the phone.

## What changes for the person

- The shared video's tile is the Studio export's tile, drawn by `StudioHRTileRaster`, not the Core
  Animation layer tree. The two were matched in prompt 311 (overlay reference); small differences
  that prompt recorded now apply to a share: the gauge and the zone bar step with their reading
  where the old export's glided, and the tile's shadow is Core Graphics'.
- The picture is the compositor's: SDR BT.709, and not the 4–11 levels darker the Core Animation
  tool's export drew. An HDR clip is shared as SDR (as a Studio export is).
- The title block is drawn with Core Graphics: square-cornered arcs where SwiftUI's continuous
  corners differ by a pixel; otherwise the old layer tree's sizes.
- The title is rounded to whole pixels so its picture is not resampled.

## Test plan

1. `ClipShareSceneTests` (pure + the title's picture): the scene, the frame, the tile, the timing,
   the title, the feed's fixed layer.
2. `ClipShareRenderTests` (fixture videos, simulator): the composition, a sideways source, a
   source with no sound, nothing left after the trim, the written file, no picture kept after a
   share (one that gave a file and one that did not), no composition when the tile, its dot or the
   title cannot be drawn, the dot and the reading of frames 0 to 5 in the preview and the file
   (by the plan, and measured in the pictures), and the frames against a Studio export of the
   same clip (frames 0 and 3 included).
3. `StudioGoldenFrameTests.testShareWithHeartRate` / `testShareWithHeartRateTopEdgePlainTitle`,
   and the list tests (`testEverySceneHasATest`, `testGoldenFolderHoldsExactlyTheScenesImages`,
   `StudioSelfCheckPlanTests`, `StudioOverlayPlanTests.testEveryRenderCheckSceneIsGatedOnAPhone`).
4. `ClipSharePlanTests`, `ClipHRCrossSurfaceTests`, `ClipHRCharacterizationTests` unchanged and
   green (the plan did not change).
5. No UI test shares with heart rate (the share needs a Photos video); the Clips feed UI classes
   are run for the ⋯ menu.
6. `xcodebuild build -scheme Snappet -destination generic/platform=iOS`.

## Check on the phone

The phone is the only place the real encode and a real Photos video run. Compare the feed post
with the file from ⋯ → Share with heart rate → Save Video, by eye:

1. **An upright clip with the built-in look.** The Broadcast band is against the bottom edge with
   the same gap at the sides and the bottom as on the post; the title chip (name, grade · angle,
   the white attempt chip) sits just above it on the left. Same design, same stats, same colours.
2. **Numbers at a known second.** Pause the post at about 3 s and note the bpm and the dot's place
   on the chart; open the saved video at 3 s: the same bpm (within one reading) and the dot at the
   same place. Check the last second too: the last reading stays to the end.
3. **A clip trimmed in the Studio.** The saved video starts and ends where the post does, and the
   number at its first second is the post's at its first second (not the raw clip's).
4. **A landscape clip and a clip filmed sideways.** The saved video is upright at the clip's own
   shape and resolution (Photos → Info), the band spans the width.
5. **A session styled in the Studio** (another design, for example the hero card): the saved
   video has that design where the POST draws it.
6. **The ✎ style set to top / plain title:** the tile and the title are at the top, the title
   under the tile, plain text with a shadow.
7. **A clip with no sound** (a screen recording, or a muted camera clip): the share is prepared,
   not "couldn't prepare".
8. **Brightness.** The saved video is not darker than the post's video (it was, slightly).
9. **Share original clip** still hands over the untouched video, and a baked clip or a reel
   offers only that.
10. Settings → Studio render check: the two "Share with heart rate" scenes report "measured";
    note their numbers so they can be gated.
11. **The gauge and the zone bar step.** On a design with a gauge or a zone bar, the old shared
    video moved them smoothly between two readings; they now step with the number, as the post and
    the Studio draw them (`StudioRenderPlan.hrTileLook`). Look at a clip whose heart rate climbs:
    is the stepping acceptable in the saved video?
12. **Memory.** Share with heart rate several times in a row, on long clips: the app does not grow
    with each share (the tile's pictures are forgotten when a share ends).

## Open

- `StudioOverlayRaster.picture(for:)` remembers every look whose draw returned nothing as "draws
  nothing" until the cache is emptied. That is right for an unknown symbol or empty text, and wrong
  for a tile face or a dot whose bitmap could not be made once: the Studio would then show no tile
  for that reading until it closes. Not changed here (the share checks its first frame and empties
  the cache after); worth a prompt of its own.
- The two share scenes are not gated on a phone until a phone run gives their numbers
  (`gatedOnDevice = false`).
- `StudioComposer.assemble` reports the export's placed tiles to `StudioHRTimingDebug` in a Debug
  build; a share in a Debug build writes there too. Read only by the UI test of prompt 306, which
  does not share.
- The post's stack gap between the title and the tile is 10 pt and the share's rule
  (`titleOrigin`) uses 0.8 × the 12 pt inset = 9.6 pt, as before this prompt: under half a point
  on a post. Not changed.

## Results

Opened as PR #523; reviewed and changed once (below).

### Review of #523 (2026-12-12)

1. **The pictures were kept after a share.** Only the Studio emptied `StudioOverlayRaster` (on
   close, on a memory warning). `ClipShareService.render` now calls `removeAll()` when it ends,
   with or without a file, and registers the memory-warning emptying. `removeAll` keeps the
   working sets of live compositions, so an open Studio only draws its pictures again.
2. **A tile that could not be drawn gave a share without it.** The compositor leaves out a picture
   that fails to draw. `ClipShareService.composition` now draws the first frame's tile face, its
   dot and the title before anything is exported, and returns nil when one fails (and when the
   plan has a tile and the composition has no tile layer). The Studio is unchanged. Still open:
   `StudioOverlayRaster.picture(for:)` records any failed draw as "draws nothing" for good, also a
   tile face that failed for want of memory; see Open.
3. **The frame was checked by a Debug assertion.** Now a `guard`: no composition when the
   composer's frame is not the scene's. A video whose size cannot be read gives no composition
   (the share fell back to 1080 × 1920 and the composer to 1920 × 1080).
4. **Why the golden frames of `share-hr` start at frame 6.** On the simulator, frames 0 and 3 of
   the preview were over the limit against the export's image: frame 0 region mean 6.6 (limit 6.0),
   frame 3 brightness 32 on 3 of 57 600 pixels (limit 24) and region mean 6.2, at x 24–39,
   y 304–319. That region is the tile's chart dot. The question was whether the preview and the
   file show another moment of the trimmed clip (trim start 0.2 s). They do not:
   - By the plan (`testThePreviewAndTheFileHaveTheSameDotAndReadingOnTheFirstFrames`): the
     preview's and the export's tile layer are equal, the slot starts at 0, and the dot's centre
     and the tile's look are identical at frames 0 to 5.
   - Measured in the pictures (`testTheDotIsAtTheSamePlaceInThePreviewAndTheFileOnTheFirstFrames`):
     the centre of the dot's white disc, in px (x, y):

     | frame | plan | preview | export |
     |---|---|---|---|
     | 0 | 12.14, 311.72 | 12.15, 311.75 | 12.15, 311.77 |
     | 1 | 18.63, 311.18 | 19.00, 310.81 | 18.98, 310.81 |
     | 2 | 25.12, 310.07 | 25.02, 309.88 | 24.92, 309.83 |
     | 3 | 31.61, 308.55 | 31.83, 309.01 | 31.74, 308.88 |
     | 4 | 38.10, 306.86 | 38.01, 307.02 | 38.07, 306.99 |
     | 5 | 44.58, 305.23 | 45.04, 305.01 | 44.95, 305.01 |

     The dot moves 6.5 px a frame. The two paths differ by at most 0.13 px (frame 3: 0.09, 0.13;
     frame 0: 0.00, 0.02), and both are within 0.5 px of the plan. A frame's difference would be
     6.5 px.
   So the difference is the encoder's rendering of a small white disc on the dark tile near the
   tile's corner, a few brightness steps over the simulator's limit on 2 or 3 pixels, not timing.
   The limits are not widened for it. The golden frames stay at 6, 11, 12, 22 and 8, 20, and the
   first frames are covered by the two tests above (the measured one asserts 0.75 px between the
   paths and 1.5 px to the plan) and by `testAShareHasTheFramesOfAStudioExportOfTheSameClipAndTile`,
   which now also compares frames 0 and 3 (same path on both sides, so the same encoder).
- Not done: the simulator's fallback resolves the Photos video a second time. The render takes
  the asset as `sending` (it is not Sendable), so it cannot be used again after; the second
  resolve runs only on a simulator after a failed render.
