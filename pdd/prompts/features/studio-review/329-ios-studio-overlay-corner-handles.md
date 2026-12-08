# Prompt: Text and sticker overlays resize from their corners, like the heart-rate tile

**File**: pdd/prompts/features/studio-review/329-ios-studio-overlay-corner-handles.md
**Created**: 2026-12-07
**Project type**: Native iOS feature (Swift / SwiftUI): the Studio's overlay canvas.
**Chain**: Outside the P-steps of `PLAN.md` (a "—" row). Built on `studio-v2` at `e9d0cc42` (after #515).
**Context**: `pdd/context/project.md`, `pdd/context/conventions.md`, `pdd/context/decisions.md`

## Goal

The person, after a phone check on 2026-12-07: text and sticker overlays in the Studio resize only by pinch,
and a small text box is hard to pinch. The heart-rate tile already has four corner resize handles (prompt 311,
319e). Give a selected text, sticker or climb tag the same handles: drag a corner and the overlay scales, as
with a pinch or the Size slider. Pinch keeps working. The handles must be easy to grab on a small text box.

Also in this PR, small leftovers from the review of #515:

1. The tile's resize handles are VoiceOver elements with no action: give them, and the new overlay handles,
   adjustable actions (swipe up / down = grow / shrink).
2. A misplaced doc comment in `StudioHRTileCompositorTests.swift` (the base test's comment sat on
   `exportP99Limit`): move it to the test.
3. Docs: 319e's prompt and decisions said the restore's `synchronize` writes the settings file at once. On the
   phone (2026-12-04) cfprefsd wrote the file about 10 s later; the restore itself is right (the next launch
   reads the restored values). Correct the wording; the 60 s poll of the file is in the lead's device-run
   scripts, not in this repo.

## Context the implementer needs

- `StudioOverlayCanvas.swift`: `TextOverlayChip` is a text / sticker / climb tag's hit box (the compositor
  draws the overlay, prompt 310), with drag and pinch; a pinch commits `overlay.scale × magnification` once.
  `HRTileView.swift`: `HRTileEditorView`'s corner handles (a 14-point dot, `studioHRTileCorner`,
  "Resize, top-right corner").
- The Size slider (`overlaySize`) → `vm.setOverlayScale`, range 0.5…3, one undo step per drag via
  `beginGesture` / `endGesture` (prompt 299). A pinch can go to 0.2…6 (`StudioProjectEditor`).
- The tile's handles were cut off at the tile's edge: the tile's ZStack had `.contentShape(Rectangle())`, which
  bounds the hit test of everything in it (319e: a drag from the handle's centre, on the edge, was not taken).

## Approach

- **Pure** `StudioCornerResize` (new): the touch target's placement (44 points, centre 14 points out from the
  corner on each axis: 36 out, 8 in, dot inside), rotation of corner vectors, the corner drag → scale mapping
  (about the centre, along the centre-to-corner line, clamped to 0.5…3 widened to include the starting scale),
  and the VoiceOver steps (×1.1 / ÷1.1; the tile's size within its min…1).
- **Shared view** `StudioCornerHandle` (new): the dot, the target, the adjustable accessibility element.
- **Tile**: uses the shared handle; its content shape moves from the whole ZStack to the face, so the
  targets reach past the tile. Its drag mapping is unchanged.
- **Overlays**: a selected `TextOverlayChip` shows four handles as siblings of the chip (outside its content
  shape), placed on the turned, live-scaled hit box. A handle drag (global coordinates: the handle moves with
  the scale it drives) scales the chip live (`scaleEffect`, as a pinch does), hands the overlay to the canvas
  (`onLive`), and on release commits `setOverlayScale` inside `beginGesture` / `endGesture` (new
  `onResizeGesture`). A cancelled drag ends on the next run loop, like the tile. The selected overlay is drawn
  above the others (`zIndex`) so its handles are not under a later overlay.

### Review of #517 (same PR)

An independent review found that the tile's handle targets (always on, reaching 36 points past the tile, and the tile
layer stacked above the overlay canvas) took every touch within ~36 points of a tile corner: a text there could not be
tapped or dragged, and a selected text's own handles under the tile's could not be grabbed. Fixed:

- **The tile is selectable** (`vm.hrTileSelected` / `selectHRTile()`: the selection holds the tile's fixed overlay id
  `StudioRenderPlan.hrTileOverlayID`, so a tile and an overlay are never selected at once and a tap on the empty canvas
  deselects both). A tap or a drag on the tile selects it; its corner handles show only while it is selected.
- **One stacking order**: the tile is drawn inside `StudioOverlayCanvas` (a view slot), above the empty canvas's
  tap-to-deselect, above unselected overlays, below a selected overlay, and above everything when selected. So an item
  that is not selected never takes a touch outside its own box.
- Found while testing the fix: a text's box has a margin that does not scale (its shadow), so a proportional corner
  mapping grew a "Hi" box only 12 % for a 40 × 20-point pull. The corner drag now makes the box's corner follow the
  finger, measuring the box at trial scales (secant method, `StudioCornerResize.overlayScale(from:corner:…measure:)`);
  the UI test checks the box's corner lands where the finger left it.
- Nits: an overlay's live corner drag measures the drawn picture (not the ≥ 24-point hit box), so a tiny
  sticker's outline does not jump on release; the tile's VoiceOver grow / shrink keeps its shape (both sides stop
  together at 1 or the minimum) and moves the centre to keep it on the video (`StudioCornerResize.steppedTile`); a
  test comment; the text test's pinch runs with nothing selected (no handle under a finger).

## Acceptance criteria

- [x] A selected text / sticker / climb tag shows four corner handles; dragging one out grows it about its
  centre, in one undo step; a pinch still resizes it.
- [x] Each handle's touch target is ≥ 44 points and reaches outside the box (a 24-point box keeps its middle
  free for moving).
- [x] Tile and overlay handles are adjustable VoiceOver elements (grow / shrink).
- [x] The mapping and clamping are pure and unit-tested (`StudioCornerResizeTests`).
- [x] A simulator UI test drags a text's corner from outside its box and asserts it grew, undo restores it, and
  a pinch grows it (`StudioTimelineTouchUITests.testDraggingATextCornerMakesItBigger`).
- [x] The tile's drag/resize UI test passes with the new target (`StudioHRTimingUITests`).
- [x] A text placed just off the tile's corner, with nothing selected, is selected by a tap there and dragged from
  there; its corner handle whose target lies over the tile resizes the text and not the tile; a tap on the tile
  selects it and shows its handles (`StudioHRTimingUITests.testATextByTheTileCornerIsTappedDraggedAndResized`).
- [x] `decisions.md` entry; knowledge graph updated; 319e wording corrected.
- No golden frame changes: the canvas's handles are not in the video (the compositor draws nothing new).

## Constraints

- No change to how an overlay is drawn or exported; only how it is resized on the canvas.
- No new UI test class: a change to `scripts/ci-ui-shard.py` would run the full suite (~8 h) on the PR, so the
  test is in `StudioTimelineTouchUITests` (same seed, its helpers).

## Test plan

1. `SnappetTests/StudioCornerResizeTests`, `SnappetTests/StudioHRTileCompositorTests` (simulator).
2. UI: `StudioTimelineTouchUITests`, `StudioHRTimingUITests`, `LiveWorkoutStudioWalkthroughTests` (simulator).
3. Phone (the lead): below.

## Owed on the phone

- A short text ("Hi"): grab each corner, including from just outside the box; it grows / shrinks about its
  centre, follows the finger, no flicker; one Undo puts it back. The text's middle still drags it.
- A sticker and a climb tag: the same. A turned text (rotation): handles on its turned corners.
- Pinch still works; the Size slider matches the size after a corner drag.
- The heart-rate tile: tap it to select it (its handles show only then); corners now grab from outside the tile
  too; a text right next to an unselected tile's corner can be tapped and dragged; the device test
  `StudioHRTimingUITests.testTheTileFollowsADragAndAResizeWithOneTileAtRest` (owed from 319e) on the phone.
- VoiceOver: a handle reads "Resize text, top-right corner, adjustable"; swipe up / down grows / shrinks.
