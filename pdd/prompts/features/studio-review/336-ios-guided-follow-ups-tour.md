# Prompt: A third guided phone tour, for the follow-ups (tile tap, Share with heart rate, the scanners)

**File**: pdd/prompts/features/studio-review/336-ios-guided-follow-ups-tour.md
**Created**: 2026-12-13
**Project type**: Native iOS: two opt-in device UI tests and their test-only seams; no user-facing change.
**Chain**: `studio-review/PLAN.md`, a third tour after 319f and 319g. It covers the phone checks owed by what
merged into `studio-v2` after 319g: #522 (prompt 333, the tile selects at touch-down), #523 (prompt 334, "Share
with heart rate" through the Studio compositor) and #524 (prompt 335, a code scanned from a share sheet). Built on
`studio-v2` at `1a9c58b0`.
**Context**: `pdd/context/project.md`, `pdd/context/conventions.md`, `pdd/context/decisions.md` (the entries for
prompts 319, 320, 319f and 319g, and the 2026-11-26 incident)

## Goal

The remaining phone checks are set up on the phone by a test that holds on each screen while the person looks or
points the phone at a code, and answers yes or no on the Mac. Same mechanics as 319f / 319g, not new ones. The
test never reads or writes the person's own data: the test store, prompt 320's isolation, and in Photos only
assets the test made and deletes.

Standing rule (2026-12-13): any change that touches QR scan, share or link routing must check that a QR import
still works. Part 2 of this tour is that check on a real phone. No production scan code changes here.

## Approach

1. **Two tests in the existing class** (`StudioPhotosDeviceUITests`; a new class needs a `scripts/ci-ui-shard.py`
   line, which runs the full UI suite on the PR). Their names sort in running order, and the stops are numbered
   through both, so one `xcodebuild` run with both `-only-testing` arguments is one tour:
   - `testGuidedFollowUpsTour1Studio`, stops 1–4, on the Photos seed (it needs test videos);
   - `testGuidedFollowUpsTour2Scans`, stops 5–7, on the plain test store with Festival's seeded lineup
     (`-uiTestFreshStore -uiTestSeedFestivalPlan`): no test videos, nothing written to Photos. A failure in
     part 1 does not cost part 2, and a rerun of part 2 does not write videos again.
   Opt-ins, go files (`tmp/eyetour-go-<n>` in the runner's container), the 20-minute hold and
   `TEST_RUNNER_SNAPPET_EYE_TOUR_FROM=<n>` are 319f's. New: with `FROM` above 4, part 1 is skipped whole.
2. **Stops** (as the test prints them, `EYETOUR STOP <n> …`):
   1. *Studio tile tap (333).* The `save` clip, tile on, a text "Hi" added (selected), then the tile tapped.
      Before the hold the test reads `studioDebug.tile` before and after the tap (the tile did not move), that the
      text's panel went, and that one Undo takes back the text (so the tap added no step); then Redo, select the
      text, tap the tile again. *Does the tile get selected at once without jumping?*
   2. *Share with heart rate, upright (334).* The tile set to the Ring design in the Studio (a gauge, and "a
      session styled in the Studio"), then the post's share button on the `save` clip. *Same tile, place, stats
      and colours as the post; the number at the same second (90 at 0 s, 95 at 10 s, 100 at 20 s); the arc moves
      in steps; not darker?*
   3. *Share with heart rate, landscape, three times (334).* The Broadcast design (a zone bar), the seed's new
      landscape clip, shared three times in a row; the third stays up. *Landscape and upright, the band across
      the width where the post draws it, the zone bar in steps (145 → 165 bpm), the app still quick?*
   4. *Choose from Photos (335), only with `TEST_RUNNER_SNAPPET_EYE_TOUR_PHOTO_PICK=1`.* A routine's Share → Scan
      → Choose from Photos; the PERSON picks the newest picture, a QR code the seed added. *Is the import preview
      for "Tour Photo Routine" showing over Routines?* Then the test imports it and finds it in the list.
   5. *Routine Share → Scan, real camera (335).* The person points the phone at `routine.png`. *Did the sheet
      close and is the import preview for "Tour Leg Day" showing over Routines, not the App Library?* Then the
      test taps "Add to my routines" and finds it in the list.
   6. *Festival Share → Scan, real camera (335).* The seeded lineup → ⋯ → Scan a code, `festival.png`. *Is the
      import confirm "Add a lineup" for "Tour Friend Fest" showing?* Then the test imports it.
   7. *Kilter scanner, real camera (335).* More → Scan QR code, `kilter.png`. *Is "Climb not in your catalog"
      showing?* A test launch's catalog is an empty scratch folder (prompt 320), so that is the right landing.
3. **Test-only seams (all in Debug builds only, all behind a test-store argument):**
   - **`ClipSharePreviewSeam`** (`-uiTestClipSharePreview`, `Features/Feed/`): on such a launch a Clips post
     presents the shared file in an in-app player, in place of the system share sheet. Why: the share sheet has
     no player, and its "Save Video" would write into the person's Photos. The file is the same one from the same
     `ClipShareService.exportWithHeartRate`. The sheet has a half-height detent with the feed in use behind it, so
     the post and the file can be seen together, and a line with the file's upright size, length and sound.
   - **The Photos seed** (`StudioDevicePhotosSeed`): `-uiTestStudioDeviceTour` adds a fourth clip, `wide`, the
     320×180 landscape golden source looped to 40 s at +170 s (145–165 bpm, so a zone bar changes zone in it);
     `-uiTestStudioDeviceCodePhoto` adds a PNG of a routine's code (the app's `QRCodeImage`) as one more owned
     asset, dated now so it is the picker's newest. Both go through `TestLaunchAssets.noteCreated` and
     `recordOwned`, so the same clean-up deletes them. If the photo cannot be made the seed goes on without it.
   - **`ClipShareService.videoAsset`**: in a Debug build the simulator seed's `uitest-generated://` clips resolve
     to their generated video, as `StudioComposer` resolves them since prompt 306. Why: so the tour's share stop
     can be run on the simulator (below). No Photos identifier has that form.
4. **The codes.** `SnappetTests/GuidedTourSeamTests` builds the three values with the app's encoders
   (`SharedRoutine`, `SharedLineup.lineup`, `KilterClimbLink`), in the https form the share sheets draw
   (`SnappetWebLink.webForm`), checks that the strings kept in the UI test (`TourCodes`; the UI target cannot
   import the app) read back as those values through the app's decoders, that each is read by its own decoder
   only, and that the UI test's source holds the same strings. `testWritesTheCodePictures` writes each as a PNG
   through the app's `QRCodeImage` (20 px a module, 100 px white margin), reads it back with `QRImageDecoder`,
   and prints the path. The lineup has a `mine-` id, so it stays a payload: its import fetches nothing.
5. **A dry run on the simulator** (`TEST_RUNNER_SNAPPET_EYE_TOUR_DRY=1`, simulator only): the same two tests
   with no holds, on stand-ins: prompt 306's generated clips for the Photos seed, and prompt 335's canned scan
   for the camera in stop 5. It runs the driving code; it is not a check of what a person sees.
6. **A person poking at the screen during a hold:** the text is found whatever it says; the tile is switched on
   again by the HR tool; the preview sheet is closed only if still up; the post is found by whichever page is on
   screen and the carousel by its counter; after a scan the test accepts the import preview or, if the person
   already tapped the import, the imported item. A stop that cannot go on fails with what it found (the camera
   permission view, the system share sheet, "couldn't prepare", no preview and no imported routine).
7. **The tour's own readings** (`check`) are printed (`EYETOUR CHECK ok|FAILED — …`), do not stop the tour, and
   fail the test at its end, so the person's remaining stops still run.
8. **Screenshots at stop 4:** the system picker shows the person's library inside Snappet. `noScreenshotsWhile`
   (`DeviceStepTestCase`) is set before the picker opens and cleared once the import preview or the list shows;
   until then every step, the hold and a failure are kept as text.

## Not in scope / left out

- **HDR, an iCloud-only clip, a clip filmed sideways, a clip with sound** in the share stops: the seed draws its
  videos in code (SDR, local, silent). The sideways source exists (180×320 after rotation) but is too small to
  judge a tile on; left to `ClipShareRenderTests`.
- **The system share sheet** for "Share with heart rate" (the preview stands in for it) and **the app's memory**
  over repeated shares (the test prints each share's seconds; it cannot read memory).
- **A trimmed clip's share** (334's list item 3) and **the ✎ style sheet** (item 6): more Studio driving for one
  more look at the same render; the seed's feed style already is "top edge".
- **Temp-file clean-up** (measured on the phone: 67 → 20 files), **VoiceOver**, **recording with the camera**.
- **Recap → Share my plan → Scan** (the second Festival host of 335): the same sheet and the same `onDismiss`
  hand-off as stop 6; it needs a finished night seeded.

## Output

- `ios/App/SnappetUITests/StudioPhotosDeviceUITests.swift` (the two tests, `TourCodes`, their steps),
  `StudioDeviceSeedTestCase.swift` (a launch without the Photos seed, the dry run, optional assets),
  `DeviceTestSteps.swift` (`noScreenshotsWhile`).
- `ios/App/Snappet/Features/Feed/ClipSharePreviewSeam.swift` (new), `ClipPostCard.swift` (presents it),
  `ClipShareService.swift` (the generated clips in a Debug build),
  `ios/App/Snappet/Features/WorkoutTracker/StudioDevicePhotosSeed.swift` (the two extras).
- `ios/App/SnappetTests/GuidedTourSeamTests.swift` (new).
- `pdd/context/decisions.md`, `studio-review/PLAN.md`.
- No golden frame changes: nothing the compositor draws changed. No knowledge-graph change: nothing a person
  can reach changed.

## How to run (the lead, with the person)

```sh
TEST_RUNNER_SNAPPET_DEVICE_STUDIO=1 TEST_RUNNER_SNAPPET_EYE_TOUR=1 \
  xcodebuild test-without-building -scheme SnappetDevice -destination 'id=<udid>' \
  -only-testing:SnappetUITests/StudioPhotosDeviceUITests/testGuidedFollowUpsTour1Studio \
  -only-testing:SnappetUITests/StudioPhotosDeviceUITests/testGuidedFollowUpsTour2Scans
```

`TEST_RUNNER_SNAPPET_EYE_TOUR_PHOTO_PICK=1` adds stop 4. `TEST_RUNNER_SNAPPET_EYE_TOUR_FROM=<n>` resumes at stop n.
The code pictures: `xcodebuild test … -only-testing:SnappetTests/GuidedTourSeamTests/testWritesTheCodePictures`
on a simulator, then copy the three files it prints (`TOURCODE png <path>`).

## Verify

Run on 2026-12-13, on a Mac with the iPhone 17 Pro simulator. Nothing was run or installed on a phone.

- **Unit suite** (`-only-testing:SnappetTests`): 4081 tests, 12 skipped, 0 failures. `GuidedTourSeamTests`: 11
  tests, 0 failures; it wrote the three code pictures (routine 1300 px for a 168-character code, festival
  1700 px for 354, Kilter 1060 px for 97) and read each back with `QRImageDecoder`.
- **Device build:** `xcodebuild build-for-testing -scheme SnappetDevice -destination 'generic/platform=iOS'
  -allowProvisioningUpdates`: TEST BUILD SUCCEEDED.
- **Dry run on the simulator** (`TEST_RUNNER_SNAPPET_EYE_TOUR_DRY=1`, both tests): 2 tests, 0 failures, 301 s
  (part 1 191 s, part 2 110 s). The first dry run failed twice, both in the test: two posts each have a
  share button (the test now takes the one under the carousel on screen), and Festival's "Scan a code"
  opened the sheet on My Code (see decisions; the test notes it and taps Scan).
  - Stop 1: all four readings ok (the tile did not move, `hero 0.29,0.19` before and after; the text's panel
    went; one Undo took back the text; Undo did not move the tile).
  - Stop 2: the share took 5.5 s to the preview; the file is 180 × 320 px, 10.0 s, no sound; the preview's
    screenshot shows the tile and the title block in the shared video.
  - Stop 5 with prompt 335's canned scan: the import preview, the import, Routines and the Gym Tracker in
    the stack all ok.
  - Stops 6 and 7: driven up to the scanner, which shows "Camera access" on a simulator.
- **Without the opt-ins on the simulator:** `StudioPhotosDeviceUITests` and `ReelHRDeviceUITests`: 9 tests, 9
  skipped. `scripts/ci-ui-shard.py --check`: ok (no new UI test class).
- **Never executed anywhere:** the Photos seed's two extras (the landscape clip and the code photo, as
  Photos assets) and their deletion; stop 3 (the landscape share, three times); stop 4 ("Choose from
  Photos"); every real-camera scan; what follows the scan at stops 6 (the import confirm, its text, Cancel)
  and 7 (the alert, its text, OK); `requireTheCamera` failing a stop on a phone; a hold being released by a
  go file in these two tests (the hold itself is 319f's, unchanged).
- **Not run:** the other simulator UI classes. No simulator UI test taps the Clips post's share button, and
  the sheet is the system share sheet unless `-uiTestClipSharePreview` is given on a test store.
