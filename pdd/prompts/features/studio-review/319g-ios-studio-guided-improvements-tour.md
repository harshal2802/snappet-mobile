# Prompt: A guided eye-check tour of the Studio improvements on the phone

**File**: pdd/prompts/features/studio-review/319g-ios-studio-guided-improvements-tour.md
**Created**: 2026-12-07
**Project type**: Native iOS: one opt-in device UI test; no user-facing change.
**Chain**: `studio-review/PLAN.md`, a second tour after 319f (the guided eye-check tour). It covers what merged
into `studio-v2` after it: #517 (prompt 329, corner handles), #518 (prompt 330, one-tap fades), #519 (prompt 331,
the Studio's tile starts in the feed's look). Built on `studio-v2` at `c3075986`.
**Context**: `pdd/context/project.md`, `pdd/context/conventions.md`, `pdd/context/decisions.md`

## Goal

The phone checks owed by prompts 329, 330 and 331 that only a person's eyes can make are set up on the phone by
a test, which holds on each screen while the person looks, tries the gesture, and answers yes or no on the Mac.
The test never touches the person's own clips: it runs on prompt 319's Photos seed (three generated videos the
test owns, deleted at the end) and prompt 320's test store.

## Approach

1. `StudioPhotosDeviceUITests.testGuidedImprovementsTour`, in the existing class (a new class needs a
   `scripts/ci-ui-shard.py` line, which runs the ~8 h full UI suite on the PR). Same opt-ins as 319f:
   `TEST_RUNNER_SNAPPET_DEVICE_STUDIO=1` and `TEST_RUNNER_SNAPPET_EYE_TOUR=1` (the skip before the seed's
   launch now matches every `testGuided…` test); same go-file channel (`tmp/eyetour-go-<n>` in the runner's
   container), same 20-minute hold, same `TEST_RUNNER_SNAPPET_EYE_TOUR_FROM=<n>`; stale go files are cleared first
   (`startTour()`, shared with 319f).
2. Stops, on the seed's `save` clip (+60 s), as the test prints them (`EYETOUR STOP <n> …`):
   1. The Clips feed, the seeded post's first clip: its tile in the feed's look (the seed's feed default, a hero
      card at the top). *Is a hero-card tile drawn at the top of the clip?*
   2. The Studio on that clip, tile just switched on. *Does it start in the same look as stop 1?*
   3. A text "Hi", shrunk to the Size slider's 50 % minimum, selected. *Four corner handles, the tile none? A
      corner drag (also from just outside the box) grows and shrinks it about its centre, following the finger?*
   4. The tile, tapped. *The tile selected with its four handles, the text's gone? A corner drag resizes it?*
   5. The text selected again, Fade in and Fade out tapped, played from 0 s (the text shows 0–3 s). *Does it fade
      in and out? Dark wedges at both ends of its timeline bar?*
   6. The tile switched to the Ring design in the Studio, the Studio closed, the feed. *Does the post draw the
      Studio's Ring tile, not stop 1's hero card?*
   7. "Save to original" (319f's `saveToOriginal()`: only the seed's own asset, iOS's Modify prompt answered only
      when it is about Snappet and Photos), the feed. *Baked ✓, the Ring tile and the fading text in the video,
      the tile drawn once, the other two clips still the Ring tile?*
3. Choices:
   - **Stop 6 changes the design first.** The Studio's tile starts as the feed's look (331), so without an edit
     "the Studio tile wins in the feed" would look the same as "the feed default". Ring differs from hero in
     shape at a glance.
   - **Stop 6 is before the save and stop 7 after it**: the unbaked clip shows the Studio tile live (the
     session's tile wins over the default), the baked one has it in its pixels and the feed draws no live tile
     over it (`ClipHROverlay.make` returns nil for a baked clip): a doubled tile would show there.
   - **No sticker.** The Studio has no way to add one (stickers exist only in the golden scenes and the overlay
     reference); the handles are the same shared `StudioCornerHandle` as the text's, tested on the simulator.
   - **No climb tag, so no tile-and-tag layout stop.** The seed is a gym session (a squat), so the Climb button
     is off (`hasClimbInfo` needs a Kilter log or a freeform climb caption). Giving the Photos seed a climb would
     change app code for one stop; `StudioTileTagLayout` is unit-tested on three aspects in both orders.
   - Before acting after a stop the test pauses the preview if the person left it playing, and every action
     checks Snappet is in front (`step` / `guardFront`). Elements are reached by frames, not `isHittable`
     (319f's phone lesson); the action-bar drag to Text is 319f's, now a shared helper.
4. **319f's deselect fixed here:** its tap at a fixed spot (0.12, 0.08 of the preview) now lands on the tile, which
   since 331 starts as the seed's hero card at the top left, and would select it. Every deselect in the class
   (319f's tour, the text and tile bake tests) now taps the grid point of the preview farthest from the frames of the
   tile, every overlay, every resize handle and the seed's debug buttons (`deselectOnThePreview()`). This tour's own
   stops select by tapping and never deselect.
5. **From the review of #520:** (a) a selected text replaces the action bar with its panel, so before the HR tool
   or Text the test deselects (`showTheActionBar()`: the panel's Done, else an empty spot), whatever the person left
   selected; without it stop 6 never found the bar. (b) `seekToStart()` drags the ruler from just right of the playhead,
   not the lane under the clip (the overlays' lane, where it moved the text's 0–3 s window instead of the playhead;
   this also hit 319f's stop 4) and not the clip strip (a start within 22 points of the selected clip's edge is a
   trim in `StudioTimelineTouch.target`, so just after the clip's start a seek would cut the clip), and checks
   `studioDebug.playhead` is back at 0. (c) Stop 7 drags the
   carousel back to its first clip (the "1/3" counter) and finds the post by whichever page is on screen.
6. A whole-class run with `TEST_RUNNER_SNAPPET_EYE_TOUR=1` runs both tours (319f, then this one, each with its own
   seed launch) back to back; use `-only-testing:…/testGuidedImprovementsTour` for this one alone.
7. Nothing is asserted about what the person sees. The test prints `studioDebug.tile` and
   `studioDebug.selectedOverlay` at stops 2, 3, 5 and 6 for the report.

## Not in scope

Stickers and climb tags on the phone (above); checks on the person's own clips (those stay by hand).

## Verify

- `xcodebuild build-for-testing` of the UI tests compiles.
- On the simulator, `-only-testing:SnappetUITests/StudioPhotosDeviceUITests/testGuidedImprovementsTour` is
  skipped (opt-in, and device only). Not run on a phone here: the lead runs the tour with the person.
