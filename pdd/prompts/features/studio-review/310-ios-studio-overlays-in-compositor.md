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

1. Settings → Developer → Studio render check → Run: all scenes pass (now with text, stickers and
   climb tags). Copy the report.
2. "Capture overlay reference": the text, sticker and climb-tag frames now come from the
   compositor. Compare them with the committed (Core Animation) reference by eye and with
   `StudioOverlayReferenceComparisonTests`' measures; the HR frames are unchanged (311).
3. Export a real clip with a text line (highlight, turned), a sticker (coloured, scaled, turned)
   and a climb tag with "Attempt N", and compare the file with the preview: same place, size,
   colour, turn, wrap and timing.
4. The same with an HDR clip from the camera: the overlays are not washed out or too bright.
5. Drag, pinch and edit text on the phone: the item follows the finger, there is no flash on
   drop, no double drawing at rest.
6. "Save to original" with a text overlay: the baked clip shows it as the preview did.
