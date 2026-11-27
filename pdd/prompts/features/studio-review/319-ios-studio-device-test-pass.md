# Prompt: The Studio phone checks, as device UI tests run on the phone

**File**: pdd/prompts/features/studio-review/319-ios-studio-device-test-pass.md
**Created**: 2026-11-26
**Project type**: iOS
**Chain**: Outside the P-steps of `PLAN.md` (a "—" row). Part of P0's verification: the phone list the
user was given for prompts 294–309. Built on `studio-v2` with prompts 307, 308 and 320.
**Context**: `pdd/context/project.md`, `pdd/context/conventions.md`, `pdd/context/decisions.md`

## Problem

Prompts 294–309 were checked on the simulator only. The user was given a 22-step list to do by hand
on the phone. Most of it a UI test can do: open the Studio, trim, save to the original, answer iOS's
own questions, read the tile's number, export, cancel. The user does not want to do by hand what a
test can do.

The first device run of this job found that a seeded test launch reached the person's Google Drive
and settings. That is prompt 320; this prompt is built on it and runs only on a build that has it.

## What was added (DEBUG only; no model change, nothing a user sees)

### A seed that writes test videos into Photos: `-uiTestSeedStudioDevicePhotos`

`StudioDevicePhotosSeed`. On a real phone only (on the simulator it reports `unsupported`):

- It makes a 40 s test video (the 540×960 overlay fixture of prompt 304, looped) and saves it into
  Photos three times as NEW assets, dated 3 February 2001, so the app's own search for media in a
  session's time finds nothing of the person's. With `-uiTestStudioDeviceReels` it makes five,
  for the reel sessions below.
- It seeds a workout with the ramp heart rate of prompt 306 (`bpm = 60 + seconds / 2`) and clips
  `save` (+60 s), `sibling` (+120 s) and `replace` (+200 s) pointing at those assets.
- Every asset it makes is noted with prompt 320's `TestLaunchAssets.noteCreated`, so this launch may
  change it and no other asset, and written to `tmp/studio-device-owned-assets.txt`. The new video a
  "Replace original" makes is recorded the same way.
- It never asks for Photos access (an answer would change the real app's permission); without
  access it stops with a message.
- Clean-up: at the end the test taps the seed's delete button in the same launch (owned assets only,
  one iOS prompt, Recently Deleted). If the run ended before that, the launch
  `-uiTestStudioDeviceCleanup` deletes the recorded assets whose creation date is in the seed's
  2001 window, and names any other it leaves.
- A debug "Revert to Original" button over the Studio does what Photos' own Revert does
  (`revertAssetContentToOriginal`) to a test-owned asset that was saved to.

The reel sessions (`-uiTestStudioDeviceReels`), one day apart:

| Session | Heart rate | Clips |
|---|---|---|
| Reel Efforts | ramp, ends at 300 s | +60 (≈ 90–110 bpm), +200 (≈ 160–180), +420 (two minutes after the band stopped) |
| Reel No Band | none | +30 |
| Reel Baked 2x | ramp | +60, its row a "Save to original" at 2× of an 80 s recording |

### Read-outs

- `studioDebug.clips`: every clip of the session's project with its trim, speed, the row's baked flag,
  time map and offset. The read-outs of prompt 306 are on for either seed.
- `reelDebug.report` over the reel maker (`ReelHRDebug`): the plan's segments, where each was placed,
  the preview's scorebug stretches with their readings, the stretches the export burned, and, on the
  device seed, the exported reel copied to `tmp/reel-debug/reel-<n>.mp4`.
- The render check writes its report to `tmp/studio-self-check/report-<n>.txt` and the frames of every
  failing check to `frames-<n>/`, when a run finishes.

### A screenshot after every action, and the report

`DeviceStepTestCase` (`SnappetUITests/DeviceTestSteps.swift`): each action of a device test runs in
`step("…", screen: "…")`, which waits for the next expected element and attaches a screenshot named
`Class.method|NN|action|screen`; one at launch and one at the end ("End — passed" or
"End — FAILED — <reason>", taken at the first failure). Screens are named by what the user sees.

`scripts/device-test-report.py` (Python standard library) reads `xcresulttool export attachments`
folders and writes one folder with `index.html` and the screenshots: a summary with each test's
result, then per test a diagram of the screens and the actions between them, and the steps as a
strip of cards joined by labelled arrows, a failed step outlined in red. The reports are kept
outside the repo (`~/SnappetPhoneBackups/device-test-reports/`); no screenshot is committed.

### Tests

| Class | Items | Notes |
|---|---|---|
| `StudioSelfCheckDeviceUITests` | 1, 2, 3 | the render check twice with the 20 s export; the overlay reference |
| `StudioPhotosDeviceUITests` | 7, 8, 9, 10, 12, 13 | one launch, three test videos |
| `ReelHRDeviceUITests` | 14, 15, 16, 18 | the session's highlight reel and the month reel |
| `StudioHRTimingUITests` (existing, steps added) | 5, 19–22 | runs on the phone with its generated video |

All Photos-writing tests skip on the simulator and without `TEST_RUNNER_SNAPPET_DEVICE_STUDIO=1`.
`StudioSelfCheckUITests` skips on a phone. `scripts/ci-ui-shard.py` now finds test classes that
inherit from a `…TestCase` base of the UI tests, and treats such a base as a shared helper.

## The phone list, item by item

Run on MrRobot (iPhone 13 Pro Max, iOS 27.2.1), Airplane Mode, 2026-11-26/27, one class per run,
from this branch on `studio-v2` 76b47cb8 (307, 308, 321) and prompt 320 d1e6ce89. The run was stopped
early by the safety rule (see "Found" 3); the overlay recapture (item 1) was not run.

| # | Check | How | Result on the phone |
|---|---|---|---|
| 1 | Overlay reference capture | `StudioSelfCheckDeviceUITests.testCaptureOverlayReference` | not run (pass stopped) |
| 2 | Self-check with the 20 s export, twice | `testCheckTwiceWithTheTimedExport` | test passes; check: 10 pass, 5 fail, 6 skipped, both runs. Every failure is the region-mean limit only (8.2–15.7 against 8 export / 10 preview; no pixel over its limit); the edges sit on the same columns as the golden images, the phone's are slightly sharper. Tolerance, not a real difference. Timed export 6.00 s / 5.52 s (3.3× / 3.6× real time), peak 253.4 / 255.2 MB (52.8 / 57.7 MB above the baseline): not slower, about the same memory |
| 3 | Brightness of an unedited export | the self-check's pass-through scenes | cut and trim-speed pass; export brightness 15–16, region mean ≈ 7 |
| 4 | HDR preview vs export | user's eyes | not automated |
| 5 | Text / climb tag / HR tile in an export | item 1's frames | not run |
| 6 | Dissolve | the self-check's dissolve scene | passes (region mean 5.5); the tile frames wait for item 1 |
| 7 | Save to original after a 10 s trim | `testPhotosRoundTripsOnTestOwnedClips` | **app crashes on "Save to original"** (Found 1); the trim (3.0 s and ≈ 10 s) works |
| 8 | Other clips keep their edits | same test | blocked by Found 1 |
| 9 | Replace original stays baked | same test | blocked by Found 1 (same code) |
| 10 | Revert in Photos is noticed | same test | blocked by Found 1 |
| 11 | iCloud download panel | needs an iCloud-only clip | not automated |
| 12 | Export progress + cancel | `testExportCancelAndScrubbing` (240 s clip at 4K) | pass: progress shown, Cancel unlocks the editor, Export on again, no alert |
| 13 | Scrub from the clip strip and the ruler | same test | clip strip: 0 → 3.000 s, settles; lane under the clip: 3 → 6.000 s; **ruler: does not move the playhead** (Found 4) |
| 14 | Reel scorebug per clip, preview and export | `ReelHRDeviceUITests` | blocked: the reel stays on "Building your reel…" over 7 minutes (Found 2) |
| 15 | Month reel with a no-band day | same test | blocked by Found 2 |
| 16 | Reel with a 2× baked clip | same test | blocked by Found 2 |
| 17 | Feed Animate with and without HR | — | not automated (saves into Photos outside the seed's record) |
| 18 | Clip two minutes after the band stopped | same test | blocked by Found 2 |
| 19–22 | 309's surfaces, existing suites | `ClipsFeedUITests` 14/15, `FeedHRCardUITests` 1/1, `ActivityProgressUITests` 5/6, `LiveWorkoutStudioWalkthroughTests` 0/1, `StudioHRTimingUITests` 0/1 | the failures are the seeds' made-up clip identifiers on a phone ("This clip can't be found"; the 306 seed's video is now reported available on a phone, not yet re-run); not retried because the pass was stopped |

## Found

1. **"Save to original" crashes the app on a phone, every time** (and "Replace original" has the same
   code). Crash: `EXC_BREAKPOINT` in `swift_task_checkIsolated` ← `closure #2 in
   ClipBakeService.saveToOriginal` ← `PHPhotoLibrary _performCancellableChanges` on Photos' own queue.
   `ClipBakeService` and `ClipBaking` are `@MainActor` (since prompt 117), so the `performChanges` blocks
   are main-actor closures that Photos runs off the main thread, and Swift 6 traps. Repro: Studio → a
   clip → trim → Export → "Save to original · revertible". Not fixed here. The test hooks of this prompt
   had the same fault and now make their Photos changes in nonisolated functions.
2. **A highlight reel never finishes building on the phone** with the seeded sessions (three or five
   40 s 540×960 test videos): "Building your reel…" for over 7 minutes, twice. The likely place is the
   Vision scene scoring (`SceneScorer`, one frame a second with three Vision requests), which runs only
   when feedback tuning exists, and on a test launch that tuning is read from the person's own feedback
   file (3).
3. **A test launch writes the person's highlight feedback file.** `FeedbackStore` appends to
   `Library/Application Support/highlight-feedback.jsonl` in the app's own container on every launch,
   test launches included; prompt 320's gate does not cover it. This pass added 8 "shown" rows (4 from
   `ClipsFeedUITests`' month reel at 00:13:55, 4 from `ActivityProgressUITests`' progress reel at
   00:21:11). The device pass was stopped here.
4. **A drag that starts in the timeline's ruler does not scrub**, on the phone too (306 saw it on the
   simulator). A drag on the clip strip or under it does.
5. **The leading trim handle is under the playhead line** when the playhead is at the clip's start: a
   touch in the middle of the handle scrubs instead of trimming (the test drags from the handle's left
   part).

The phone's settings (both domains) and `cloudBackup.lastManifest` were unchanged after the pass; the
real store differed only in its history tables and one usage row from the person using the app at
23:32 (no test was running then). Every test video was deleted (Recently Deleted).

## Still for the user's eyes

- HDR: the preview of a real HDR clip next to its exported file (item 4).
- The iCloud download panel on an iCloud-only clip (item 11).
- How real footage looks after an export, and scroll feel.
