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
  `-uiTestStudioDeviceCleanup` (`StudioDeviceCleanUpUITests`) deletes the recorded assets whose
  creation date is in the seed's 2001 window or within the last day, and names any other it leaves.
  The last-day rule is for the new video a "Replace original" makes: it carries the day it was made,
  not the seed's date (the pass of 2026-11-28 left one, and the clean-up test deleted it). Run the
  clean-up within a day of an interrupted run; after that such a video is named, not deleted.
- The record of what the test made is in the app's temporary folder, which iOS may empty. If it is
  gone nothing more is deleted than before, but an interrupted run's test videos may stay in Photos
  (dated February 2001) until deleted by hand.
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

On the person's phone it also: waits out a notification banner and stops the test if Snappet is not
in front, before every step and every swipe outside one (`guardFront`); takes no screenshot while
another app or the system share sheet (`ActivityListView`, it lists the person's contacts) is
showing, whatever the step is called, and keeps that step as text; answers a system alert only when
its title is Snappet's Photos prompt (`systemAlertButton`), and stops on any other. Device runs use
the `SnappetDevice` scheme, whose automatic screenshots and UI snapshots are off
(`systemAttachmentLifetime = keepNever`), and the run script deletes screen recordings.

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

Two passes on MrRobot (iPhone 13 Pro Max, iOS 27.2.1), one class per `xcodebuild` run. Pass 1
(2026-11-26/27, Airplane Mode) found the bugs in "Found" and was stopped by the safety rule. Pass 2
(2026-11-28, Airplane Mode, Wi-Fi off, Do Not Disturb) ran on `studio-v2` `82b6c5f2` (307, 308, 320,
321, 322) with this branch's tests. The report of each pass, with a screenshot after every action,
is outside the repo (`~/SnappetPhoneBackups/device-test-reports/2026-11-28-studio-319/`).

| # | Check | How | Result on the phone |
|---|---|---|---|
| 1 | Overlay reference capture | `StudioSelfCheckDeviceUITests.testCaptureOverlayReference` (pass 2, last) | pass: 12 files; every PNG looked at; committed as the reference (star and orange flame leaning left; "Second go" falls to the right; f021 still shows two tiles, as expected until prompt 311) |
| 2 | Self-check with the 20 s export, twice | `testCheckTwiceWithTheTimedExport` (pass 1) | test passes; check: 10 pass, 5 fail, 6 skipped, both runs. Every failure is the region-mean limit only (8.2–15.7 against 8 export / 10 preview; no pixel over its limit); the edges sit on the same columns as the golden images, the phone's are slightly sharper. Tolerance, not a real difference. Timed export 6.00 s / 5.52 s (3.3× / 3.6× real time), peak 253.4 / 255.2 MB: not slower, about the same memory |
| 3 | Brightness of an unedited export | the self-check's pass-through scenes | cut and trim-speed pass; export brightness 15–16, region mean ≈ 7 |
| 4 | HDR preview vs export | user's eyes | not automated |
| 5 | Text / climb tag / HR tile in an export | item 1's frames | text, climb tag ("Pinch Me · V5 · 40°") and tile ("152 BPM", chart) are in the exported frames |
| 6 | Dissolve | item 1's transition frames, the self-check's dissolve | one tile at frames 10 and 35; two at f021 only (the handover frame, the known Core Animation case); the dissolve scene passes (region mean 5.5) |
| 7 | Save to original after a 10 s trim | `testPhotosRoundTripsOnTestOwnedClips` (pass 2) | pass: trim 10.000 s, saved, row baked with a map, clip 30.000 s; tile added after: 95.00 bpm at t = 0 (ramp at 70 s, exact), 97.00 at 4 s; the export got the window 92.5 → 125.0 bpm (5 s lead-in, 30 s tail) |
| 8 | Other clips keep their edits | same test | pass: the sibling's 3.0 s trim is unchanged after the save |
| 9 | Replace original stays baked | same test | pass: the clip points at the new video (38 s, offset 202, baked, map); reopened, still baked; the live tile stands down over the burned one |
| 10 | Revert in Photos is noticed | same test | pass: "This clip was reverted in Photos. Check it and save again.", nothing saved, baked flag and map cleared, the video 40 s again; the second save works and reads 95.00 bpm at its start (iOS did not ask before the revert of an asset the app made) |
| 11 | iCloud download panel | needs an iCloud-only clip | not automated |
| 12 | Export progress + cancel | `testExportCancelAndScrubbing` (pass 1, 240 s clip at 4K) | pass: progress shown, Cancel unlocks the editor, Export on again, no alert |
| 13 | Scrub from the clip strip and the ruler | same test | clip strip: 0 → 3.000 s, settles; lane under the clip: 3 → 6.000 s; **ruler: does not move the playhead** (Found 4) |
| 14 | Reel scorebug per clip, preview and export | `ReelHRDeviceUITests` (pass 2) | pass: one stretch 0–80 s; +60 clip 90.03 → 109.97, +200 clip 160.02 → 179.97 (each its own ramp) across the cut; the export burned the same stretch. In the exported file the number lags the cut (Found 6) |
| 15 | Month reel with a no-band day | same test | not exercised: the month reel did not pick the no-band day's clip (its 6 placements are from the two days with heart rate) |
| 16 | Reel with a 2× baked clip | same test | pass: 98.05 → 107.95 bpm over 10 s (1 bpm a second, twice the ramp), as the map says |
| 17 | Feed Animate with and without HR | — | not automated (it saves into Photos outside the seed's record) |
| 18 | Clip two minutes after the band stopped | same test | pass: no scorebug over it (80–120 s of the session reel) |
| 19–22 | 309's surfaces, existing suites | `StudioHRTimingUITests` (pass 2), `ClipsFeedUITests`, `FeedHRCardUITests`, `ActivityProgressUITests` | HR timing passes on the phone, exact (A 90/92/94, B 170/172/174, C 120/124/128). `FeedHRCardUITests` 1/1; `ClipsFeedUITests` 14/15 and `ActivityProgressUITests` 6/6 after the two fixes below (Found 9, 10). `LiveWorkoutStudioWalkthroughTests` skips on a phone (its seeded clips are not in Photos) |

## Found

1. **"Save to original" and "Replace original" crashed the app on a phone, every time** (pass 1).
   `ClipBakeService` is `@MainActor`, so its `performChanges` blocks were main-actor closures that
   Photos ran on its own queue, and Swift 6 trapped. Fixed by prompt 322; pass 2 passes items 7–10.
2. **A highlight reel never finished building** (pass 1, over 7 minutes twice): the Vision scene
   scoring ran because a test launch read the person's own feedback file. With prompt 320's scratch
   feedback log the reel builds at once (pass 2: 0 s).
3. **A test launch wrote the person's highlight feedback file** (pass 1: 8 "shown" rows). Prompt 320
   now keeps it in scratch on a test launch; pass 2 left the file unchanged (298 lines, same hash).
4. **A drag that starts in the timeline's ruler does not scrub**, on the phone too (306 saw it on the
   simulator). A drag on the clip strip or under it does.
5. **The leading trim handle is under the playhead line** when the playhead is at the clip's start: a
   touch in the middle of the handle scrubs instead of trimming.
6. **In an exported reel the number lags a cut** between clips at different efforts: 109 at 40.5 s,
   inside the +200 s clip where the reading is 160.25, and 160 from 40.9 s (109 at 39.5, 162 at 45,
   170 at 60 are right). The chart's marker is on time. Up to about 0.9 s.
7. **After a revert is noticed, the start trim made on the baked video stays on the restored one**
   (5 s off a 40 s original, where it was made against a video that started 10 s later). Not
   asserted; a question for the editor's revert handling.
8. **A notification banner can take a test's tap** (pass 2: one opened the person's mail). Every
   step now waits out a banner, stops the test if Snappet is not in front, and takes no screenshot
   of another app or of the share sheet.

9. **`ClipsFeedUITests.testUnresolvableClipWithoutPhotosAccessIsNotCalledMissing` cannot hold on a
   phone.** It needs Snappet without Photos access, which only the simulator can set up (prompt 320
   never resets the person's permission). On the phone, with full access, the seeded made-up clip
   shows "Not on this phone" with "Find clip" (the failure's UI dump). That is the right answer with
   full access: Photos was asked and has no such video, which is what a deleted clip looks like, and
   "Find clip" is the way back. The test now skips on a phone with that reason.
10. **`ActivityProgressUITests.testEffortCardAndGhostCompare` failed on the phone because of its own
    scrolling.** "Compare" was at y 836–852, half under the tab bar (from 843) and just below the
    floating "Log it now" bar (ends at 835): the loop stopped once the button was hittable, and the
    tap went to the tab bar. Not the seed and not the app. The test now scrolls until the button is
    clear of the floating bar; it passes on the phone (46.6 s).

Pass 2's real data: identical before and after (49 tables, 37,987 rows including the history
tables; both settings domains; `cloudBackup.lastManifest`; `highlight-feedback.jsonl` 298 lines,
same hash); the settings restore ran after every class; every test video was deleted (one left by a
"Replace original" was deleted by `StudioDeviceCleanUpUITests`).

## Still for the user's eyes

- HDR: the preview of a real HDR clip next to its exported file (item 4).
- The iCloud download panel on an iCloud-only clip (item 11).
- How real footage looks after an export, and scroll feel.
- Feed Animate with and without heart rate (item 17), and the no-band day in a weekly/month reel
  (item 15), which the reel did not pick on its own.

## Fourth pass (2026-12-02, studio-v2 `0693ea27`, prompt 310 on the phone)

Added for it:
- `StudioPhotosDeviceUITests.testSaveToOriginalWithATextOverlay` (310, owed on device 7). It takes three
  pictures of the paused preview at 0 s: before the text, with the live text, and after "Save to
  original". The text then stands down and is in the video's pixels. In the text's box, the baked
  picture must match the live one and differ from the one without text. The canvas sits inside the
  preview, whose identifier replaces the chip's, so the text is found by its label and value.
- The scrub check now asserts the ruler drag (fixed by 324) instead of recording it as a finding.
- The `SnappetDeviceUnit` scheme runs a UNIT test on the phone (310's playing-player check). The
  hosted unit test's host is the app itself, so the scheme launches it with `-uiTestFreshStore` (a
  test launch). `DeviceUnitHostTests` proves that the host got the argument (it is skipped under the
  other schemes). On the simulator this was proved before the phone run. When the test bundle
  finishes, it puts the settings back from the launch's snapshot; a run cut short is restored by
  the next normal launch's fallback, within 6 h. The scheme runs only the tests it lists
  (`selectedTests`). `ClipBakePhotosIsolationTests`, which writes to Photos, now skips anywhere but
  the simulator (found in review).
- `testAPlayingPlayerShowsAnOverlayEditWithinAFewFrames` prints the player's state when it does not
  play.

Results on MrRobot: the render check passed 15, failed 0, measured 3, skipped 3, in both runs. Text,
stickers and climb tags each had 0 frames over the device limits. The timed export ran 4.65–5.30 s
(it was 3.47 s in pass 3). The playing player showed the edit 201 ms after it was made (a first run
did not play: 0.054 s in 0.5 s, and that did not repeat). The text bake measured 15.25 for the live
text against the clip without text, 1.60 for baked against live, and 15.49 for baked against no text.
The timeline touch tests passed 3/3. In the recaptured overlay reference, the HR frames are
byte-identical. The text, sticker and climb-tag frames have the same elements in the same colours,
but the base video is 4–11 levels lighter. The goldens drawn by the compositor show the same base
with and without overlays, so the darker base belongs to the Core Animation tool's export. The real
store and settings were byte-identical before and after.

Follow-ups, in the same change:
- The overlay reference is replaced with this capture. The README says what changed and why the
  base is lighter, and the frozen `renderer` string follows the new manifest.
- Text, stickers and climb tags are gated on a phone with the existing device limits.
- Prompt 311 gets an acceptance criterion in PLAN.md: an export with an HR tile must have the same
  base brightness as one without.
