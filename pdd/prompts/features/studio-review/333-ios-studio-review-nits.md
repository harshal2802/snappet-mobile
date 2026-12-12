# Prompt: Review leftovers of #515 and #517 (the Studio's overlays and corner handles)

**File**: pdd/prompts/features/studio-review/333-ios-studio-review-nits.md
**Created**: 2026-12-12
**Project type**: Native iOS feature (Swift / SwiftUI): code lands in this repo.
**Chain**: `studio-review/PLAN.md`, follow-up to prompts 319e (#515) and 329 (#517). Built on `studio-v2`
(4b70dd8c, after #520).
**Context**: `pdd/context/project.md`, `pdd/context/conventions.md`, `pdd/context/decisions.md`

## Goal

The independent reviews of #515 and #517 left small findings that were not worth another CI run then. Fix each
one, or show that it is already fixed. One hardening of a guided phone tour rides along.

## Context the implementer needs

- `HRTileView.swift`: `HRTileEditorView` (the heart-rate tile's frame on the canvas). `StudioOverlayCanvas.swift`:
  `TextOverlayChip` (text, stickers, climb tags). `StudioCornerHandle.swift`: the shared handle (prompt 329).
  `StudioCornerResize.swift`: the pure geometry. Selection: `vm.selectOverlay`, `vm.selectHRTile()`; an item
  shows its four handles only while it is selected.
- Undo: an edit with no gesture open is one step and one save (`editOverlaysOnly`); a corner drag is one step
  through `beginGesture` / `endGesture` (prompt 299).

## The findings, and what was done

From #515 (prompt 319e):

1. **The tile's "Resize" handles could be found with VoiceOver but not used.** Already fixed by #517: the shared
   `StudioCornerHandle` is an adjustable element for the tile and for text, stickers and climb tags (swipe up /
   down → `StudioCornerResize.steppedTile` / `steppedScale` → `setTileFrame` / `setOverlayScale`, the commits a
   drag and a pinch use). What was missing is the proof of "one undo step per action": added
   `StudioUndoGestureTests.testEachVoiceOverAdjustOfACornerHandleIsOneUndoStep`. See also finding 5: the handles
   show only on a selected item, and selecting had no VoiceOver action.
2. **A doc comment on the wrong line** (`StudioHRTileCompositorTests`: the base test's comment sat on
   `exportP99Limit`). Already fixed by #517; nothing to do.
3. **Docs said the settings restore's flush writes the file at once, and described the 60 s poll as code in the
   repo.** The 319e prompt and `decisions.md` were corrected with dated notes by #517. Two code comments still
   said it: `TestLaunchPrefs.restore` ("on disk before the process can end") and
   `TestLaunchPrefsTests.testARestoreFlushesEachDomainAfterWritingIt` ("flushed to its file right after"). Both
   now say the flush is a request to cfprefsd and the file is current about 10 s later on the phone.

From #517 (prompt 329):

4. **Dragging the tile selected it mid-gesture** (the move gesture's first change, a point into the drag: the
   handles appeared and the stacking order changed under a moving finger). The tile is now selected at
   touch-down, by a zero-distance drag gesture run at the same time as the move gesture; this replaces the tap
   gesture. A text chip already selected at touch-down (its drag has no minimum distance).
5. **No VoiceOver "select" on the tile's face.** `studioCanvasSelectAction` (in `StudioCornerHandle.swift`): a
   named accessibility action "Select" (the Actions rotor) calls the item's `onSelect`, with a hint. On the
   tile's face (both the compositor-drawn face and the live `HRTileView`) and on the overlay chips. Named, not
   the default action: with a default action the tile's element was no longer a static text for XCUITest, and
   every `StudioHRTimingUITests` test (and the device tests) finds the tile as one (first run: 4 failures at
   "the tile is on the preview"). A double tap still selects through the touch VoiceOver sends (finding 4).
6. **`liveSizes` ran several times a body pass** (once for the chip, once per handle; during a corner drag each
   run measures the text's box at several scales). Now once per pass, handed to the chip and the handles.
7. **`overlayScale(from:box:boxAtDouble:…)` and `box(at:…)` had no caller in the app.** The app's math is the
   measured (secant) solver, so nothing is duplicated there. Both moved to `StudioCornerResizeTests` as a private
   extension: the closed form for a linear box is the solver's oracle.
8. **A unit test for a selected small text at the 50 % minimum.** The live-size math moved from the view to the
   pure `StudioCornerResize.liveSizes`; new tests: a corner pulled in at 50 % stays 50 % (no flip, no jump) and
   pulled out lands the box's corner under the finger; the live sizes during a corner drag and a pinch (the hit
   box never under 24 points); a pinch may go under 50 % (to 20 %) and the next corner drag / VoiceOver adjust
   does not jump it back.

Also: `StudioPhotosDeviceUITests.testGuidedImprovementsTour` found its text by exact value ("Hi") at stop 5; a
person who edits the text at stop 3 failed the tour at "the text is on the canvas at 0 s". After stop 3 the tour
finds the canvas's one text whatever it says (`theOnlyTextChip()`). The other tests keep the exact match.

## Acceptance criteria

- [x] Each finding is fixed or shown to be already fixed (above).
- [x] A touch on the tile selects it before it moves; the tile's drag / resize and "text by the tile's corner" UI
  tests pass (`StudioHRTimingUITests`).
- [x] VoiceOver: the tile and each text have a "Select" action; each handle adjust is one undo step (unit test).
- [x] The pure math is unit-tested (`StudioCornerResizeTests`), with the linear model in the test target only.
- [x] `SnappetDevice` still builds for testing (a device UI test changed).
- [x] `decisions.md` entry; knowledge graph updated.
- No golden frame changes: nothing the compositor draws changed.

## Constraints

- No change to how an overlay or the tile is drawn, exported or resized by touch.
- Nothing is installed or run on the phone in this prompt.

## Test plan

1. `xcodebuild test -only-testing:SnappetTests` on the simulator.
2. UI, simulator: `StudioHRTimingUITests`, `StudioTimelineTouchUITests`, `StudioOverlayFadeUITests`,
   `LiveWorkoutStudioWalkthroughTests`.
3. `xcodebuild build-for-testing -scheme SnappetDevice -destination generic/platform=iOS`.

## Owed on the phone

- VoiceOver on the Studio canvas: double tap (and the "Select" action of) the tile, then a text: each is
  selected and its four handles follow; swipe up / down on a handle grows / shrinks; Undo takes one adjust back.
- Touch the tile and hold still: it is selected (handles show) before it moves; a drag still moves it.
- The 319g tour with the text edited at stop 3: stop 5 still finds it.

## Still open (not in this prompt)

- The handle lags the finger on text under 24 points (the hit box's minimum side).
- #519's nit: heart-rate reserve switched off is frozen into the Studio's tile when it starts from the feed look.

## Results (2026-12-12, iPhone 17 Pro Max simulator)

- `SnappetTests`: 4022 tests, 0 failures, 12 skipped (run before finding 5's action became a named one; that
  change is accessibility only and was built and run by the UI classes below).
- UI: `StudioHRTimingUITests` (4), `StudioTimelineTouchUITests` (4), `StudioOverlayFadeUITests` (1),
  `LiveWorkoutStudioWalkthroughTests` (1): 10 tests, 0 failures. The first run, with a default accessibility
  action on the tile, failed all 4 `StudioHRTimingUITests` tests (finding 5).
- `SnappetDevice` build-for-testing for a generic iOS device: succeeded. Nothing was run on a phone.
