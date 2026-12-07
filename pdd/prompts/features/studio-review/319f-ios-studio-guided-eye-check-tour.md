# Prompt: A guided eye-check tour of the Studio on the phone

**File**: pdd/prompts/features/studio-review/319f-ios-studio-guided-eye-check-tour.md
**Created**: 2026-12-07
**Project type**: Native iOS: one opt-in device UI test; no user-facing change.
**Chain**: `studio-review/PLAN.md`, a follow-up to prompt 319 (the phone checks as device UI tests) and 319e
(the fifth pass). Built on `studio-v2` at `e9d0cc42` (after #515).
**Context**: `pdd/context/project.md`, `pdd/context/conventions.md`, `pdd/context/decisions.md`

## Goal

The checks that only a person's eyes can make (a flash when the heart-rate tile is dropped, the tile while
playing, how a drag and a pinch feel, the live text and tile against the same after "Save to original") are set
up on the phone by a test, which then holds on each screen while the person looks and answers yes or no on the
Mac. The test never touches the person's own clips: it runs on prompt 319's Photos seed (three generated videos
the test owns, deleted at the end) and prompt 320's test store.

## Approach

1. `StudioPhotosDeviceUITests.testGuidedEyeCheckTour`, opt-in twice: the Photos seed's
   `TEST_RUNNER_SNAPPET_DEVICE_STUDIO=1` and `TEST_RUNNER_SNAPPET_EYE_TOUR=1` (it holds for a person, so it must
   never run unattended).
2. Stops: (1) the tile on the paused preview, (2) playing with the tile, (3) a text and the tile to drag and
   pinch, (4) the live text and tile at 0 s before "Save to original", (5) the baked text and tile after it.
3. **The hold**: at each stop the test prints `EYETOUR STOP <n>` and waits (up to 20 minutes; no answer fails
   the test there, before anything else is done) for
   `tmp/eyetour-go-<n>` in the UI test runner's own container, which the Mac pushes with
   `xcrun devicectl device copy to --domain-type appDataContainer --domain-identifier
   com.snappet.uitests.xctrunner`. A file in the runner's container is the only channel from the Mac to a running
   device UI test; the app's container is not readable by the runner. The person may touch the phone during a
   stop; the test checks Snappet is in front before it acts. Go files from an earlier tour are removed first;
   `TEST_RUNNER_SNAPPET_EYE_TOUR_FROM=<n>` passes the stops before n at once (a rerun after answers).
4. Nothing is asserted about what the person sees; their answers go into the phone report.

## Not in scope

Checks on the person's own clips (HDR footage, a real workout's brightness, "Share with heart rate" from the
feed): those stay by hand, because the tests never open the person's clips.
