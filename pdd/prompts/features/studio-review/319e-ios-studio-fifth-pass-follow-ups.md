# Prompt: The Studio's fifth phone pass (prompt 311) and what it found

**File**: pdd/prompts/features/studio-review/319e-ios-studio-fifth-pass-follow-ups.md
**Created**: 2026-12-03
**Project type**: Native iOS: device tests, test hooks and the render check's phone gating; no user-facing change
apart from accessible resize handles on the heart-rate tile.
**Chain**: `studio-review/PLAN.md`, a follow-up to prompt 319 (the phone checks as device UI tests) for prompt
311 (the heart-rate tile drawn by the compositor). Built on `studio-v2` at `d3d0e145` (after #514).
**Context**: `pdd/context/project.md`, `pdd/context/conventions.md`, `pdd/context/decisions.md`

## Goal

Run prompt 311's "Owed on device" list on the person's iPhone ("MrRobot", iPhone 13 Pro Max, iOS 27.2.1) as
automated device tests where a test can drive it, with prompt 320's isolation, and turn what the run found into
code: the phone limits it measured, the reference it captured, and the two problems it hit (a settings restore
that was not on disk yet when checked, and a corner-resize drag the phone did not take).

## Context the implementer needs

- Device runs: `SnappetDevice` (UI tests, step screenshots of Snappet only) and `SnappetDeviceUnit` (listed unit
  tests in the app as host, launched on the test store). Opt-in `TEST_RUNNER_SNAPPET_DEVICE_STUDIO=1`.
- The person's real data must not change: a backup and a before/after comparison of the store, the settings and
  the highlight feedback around every run (prompt 319).
- Disk on the Mac was tight (about 5 GB): the app container backup left out `tmp/` videos and `Library/Caches`
  (its README lists every file, with size and reason).

## Approach

1. **Tests added for the pass** (commit 1): "Save to original" with the HR tile
   (`StudioPhotosDeviceUITests.testSaveToOriginalWithAHeartRateTile`: three pictures of the paused preview,
   compared in the tile's box); drag and resize the tile with one tile at rest, paused and playing
   (`StudioHRTimingUITests.testTheTileFollowsADragAndAResizeWithOneTileAtRest`); in the device unit scheme the
   base with and without the tile and the two 20 s timed exports (`SNAPPET_DEVICE_TIMING` stands in for the
   repo's `.timing` marker, which is not on the phone); `ScreenshotPixels` shared by the screenshot checks.
2. **Settings restore flushed** (`TestLaunchPrefs.Domain.flush`): after putting a domain back, the restore
   synchronizes it (`UserDefaults.synchronize`, `CFPreferencesAppSynchronize`). On the phone the unit host's
   restore had succeeded (the next launch's snapshot held the right values) but the file still showed the cleared
   settings 2 s later; a check reading the file then looked like data loss, and the chain was stopped.
   **Corrected 2026-12-07 (prompt 329):** the flush does not write the file at once; on the phone (2026-12-04)
   cfprefsd wrote it about 10 s after the restore. The restore is right (the next launch reads the restored
   values). The poll of the file for up to 60 s, before every test class and after it, is in the lead's device-run
   scripts, not in this repo.
3. **Phone gating**: `hr-tile` and `hr-tile-transition` are gated on the phone with the existing device limits;
   the base test's export 99th percentile is 3 on a phone (2 on the simulator).
4. **Overlay reference** replaced with the phone's compositor capture; README and the frozen `renderer` updated.
5. **Corner handles are accessibility elements** ("Resize, top-right corner") with the 14-point circle as their
   frame (the modifiers sit before `position`, which would make the element the whole tile). The test drags from the
   handle's quarter that lies inside the tile, the only part inside the tile's touch area; a drag from the handle's
   centre (on the tile's edge) was not taken on the simulator either.

## Acceptance criteria

- The phone run: render check 18 passed / 0 failed in two runs, HR scenes 0 of 8 frames over the device limits;
  real data byte-identical before and after (store, settings, App Group settings, feedback).
- A restore flushes each domain right after writing it (`TestLaunchPrefsTests.testARestoreFlushesEachDomainAfterWritingIt`).
- Every render-check scene is gated on a phone (`StudioOverlayPlanTests.testEveryRenderCheckSceneIsGatedOnAPhone`).
- The committed reference is one whole phone capture with the compositor's `renderer`
  (`StudioOverlayReferenceCaptureTests`), and `StudioHRTileReferenceComparisonTests` passes against it.
- The drag/resize test passes on the simulator; on the phone it is owed to the next pass (below).

## Constraints

- Test hooks only; no change to what the person sees except the handles' accessibility labels.
- Never write the person's settings from a backup; recover only through the app's own snapshot and restore launch.

## Test plan

Simulator (heavy slots): the affected unit classes and the Studio UI classes. Phone: the fifth pass itself
(results below); the corner-resize test once more in the next pass.

## Results (MrRobot, 2026-12-03)

- **Render check** (two runs): 18 passed, 0 failed, 1 skipped (photo-clip); `hr-tile` and `hr-tile-transition`
  measured, 0 of 8 frames over the device limits. Worst: `hr-tile` export brightness 31, colour 11, at an edge
  7.7, region brightness 1.5; preview brightness 33, at an edge 7.7. `hr-tile-transition` export brightness 23,
  at an edge 6.3; preview at an edge 6.1. Timed export (no tile) 3.6 s (5.5× real time), peak about 260 MB.
- **Base with and without the tile** (unit, phone): preview identical (max 0); export mean 0.064, brightness
  119.55 / 119.54, max 13, 99th percentile 3 at frame 3 (2 at 15 and 27): over the simulator's 2, encoder noise.
- **Timed exports** (unit, phone): 20 s at 1080×1920 with a tile per clip, compositor 6.68 s (2.99×), the Core
  Animation tool 7.36 s (2.72×); prompt 310's overlays 5.59 s (3.58×), +36 MB. A playing player showed an
  overlay edit 174 ms after it.
- **Baked vs unbaked** (`StudioHRTimingUITests`): every reading the recording's (A 90/92/94, B 170/172/174 and
  its export, C at 2× 120/124/128); the 326 revert check passes.
- **Drag and resize**: the paused drag followed the finger exactly and left nothing at the old place (0.00);
  the corner drag aimed at the raw corner was not taken on the phone, so the resize and the playing drag were not
  run there (fixed here, owed to the next pass).
- **"Save to original" with a tile**: tile box live vs no tile 50.65, baked vs live 5.07, baked vs no tile 48.83;
  the live tile stood down. Test videos deleted.
- **Reels**: scorebug numbers as in pass 3, the export's number changes at every cut.
- **Overlay reference**: text, sticker and climb-tag frames byte-identical; the six HR frames the compositor's,
  same layout and dot, one tile at frame 21, base 4–12 levels lighter.
- **Settings**: the unit host's restore worked, but the file read 2 s later still showed 8 cleared keys; the next
  test launch (already started) cleared them again and was stopped before its restore. Recovered with the
  restore-only launch, verified byte-identical to the backup; from then on every class was gated before and after.

## Owed

- The corner resize and the playing drag on the phone (the next pass).
- For the person's eyes: a flash at the drop, "Share with heart rate" (a share sheet), the base on real footage.
