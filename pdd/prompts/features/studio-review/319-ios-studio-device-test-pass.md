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

Device results: _pending — filled in after the run on MrRobot_.

| # | Check | How | Result on the phone |
|---|---|---|---|
| 1 | Overlay reference capture | `StudioSelfCheckDeviceUITests.testCaptureOverlayReference`, after prompt 321 | pending |
| 2 | Self-check with the 20 s export, twice | `StudioSelfCheckDeviceUITests.testCheckTwiceWithTheTimedExport` | pending |
| 3 | Brightness of an unedited export | the self-check's pass-through scenes | pending |
| 4 | HDR preview vs export | user's eyes | not automated |
| 5 | Text / climb tag / HR tile in an export | item 1's frames | pending |
| 6 | Dissolve: one tile at a time | item 1's transition frames, the self-check's dissolve | pending |
| 7 | Save to original after a 10 s trim; tile from the trimmed start | `StudioPhotosDeviceUITests` | pending |
| 8 | Other clips keep their edits | same test | pending |
| 9 | Replace original stays baked | same test | pending |
| 10 | Revert in Photos is noticed | same test | pending |
| 11 | iCloud download panel | needs an iCloud-only clip | not automated |
| 12 | Export progress + cancel | same test | pending |
| 13 | Scrub from the clip strip and the ruler | same test | pending |
| 14 | Reel scorebug per clip, preview and export | `ReelHRDeviceUITests` | pending |
| 15 | Weekly/month reel with a no-band day | same test | pending |
| 16 | Reel with a 2× baked clip | same test | pending |
| 17 | Feed Animate with and without HR | — | not automated (saves to Photos outside the seed's record) |
| 18 | Clip two minutes after the band stopped | `ReelHRDeviceUITests` (no scorebug over it) | pending |
| 19–22 | 309's surfaces | the existing seeded suites on the phone | pending |

## Still for the user's eyes

- HDR: the preview of a real HDR clip next to its exported file (item 4).
- The iCloud download panel on an iCloud-only clip (item 11).
- How real footage looks after an export, and scroll feel.
