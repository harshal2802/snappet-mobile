# Prompt: The third guided tour's test code, fixed after its first run on the phone

**File**: pdd/prompts/features/studio-review/338-ios-tour-test-fixes.md
**Created**: 2026-12-13
**Project type**: Native iOS: device UI test code and its Debug-only seed; no user-facing change.
**Chain**: `studio-review/PLAN.md`, after 336 (`336-ios-guided-follow-ups-tour.md`). Built on `studio-v2` at
`c1cf3600`. Prompt 337 (Festival's "Scan a code", production code) runs in parallel and does not touch the
test files changed here.
**Context**: `pdd/context/conventions.md`, `pdd/context/decisions.md` (prompts 319, 320 and 336, and the
2026-11-26 incident)

## Goal

The third guided tour (`StudioPhotosDeviceUITests.testGuidedFollowUpsTour1Studio` / `…2Scans`) ran on the real
iPhone on 2026-12-13. All 7 stops were answered yes and every `EYETOUR CHECK` was ok. Three defects of the test
code showed up. Fix them, without weakening any guard on the person's data.

## What the run showed

1. **The clean-up refused iOS's delete prompt.** Part 1 seeded four test videos and, with
   `TEST_RUNNER_SNAPPET_EYE_TOUR_PHOTO_PICK=1`, one code photo. iOS asks about videos and photos together as
   `Allow “Snappet” to delete 5 items?`. `systemAlertButton` answered only a title with "video", "photo" or
   "librar" in it, so it failed (`a system alert that is not Snappet's Photos prompt is up`), in the test's
   launch and again in the clean-up launch. The assets stayed in Photos until the person tapped Delete by hand.
2. **A resumed run skipped too little.** `TEST_RUNNER_SNAPPET_EYE_TOUR_FROM=6` on part 2 passed stop 5's hold
   and then ran what follows it, `importTheScannedRoutine`, which failed: a new launch has no scan.
3. **A code already in view is read at once.** With a code in front of the camera when the Scan tab opens, the
   sheet closes before the test has seen the scanner, and the step failed with "did not appear".

## Approach

1. **`DeviceTourRules`** (`SnappetUITests/DeviceTourRules.swift`, Foundation only): the decisions that need no
   phone, in one file that `project.yml` compiles into `SnappetTests` too (the UI test target cannot be
   imported), tested by `SnappetTests/DeviceTourRulesTests`.
   - `isSnappetsPhotosPrompt(title)`: as before (names Snappet, and speaks of videos, photos or the library),
     plus exactly `Allow “Snappet” to delete <n> items?` / `…this item?` (the whole title, any one quote
     character around the name). Tested over the delete, modify and access wordings and over alerts that must
     still be refused (another app's delete prompt, Snappet's camera / notification / Bluetooth / network /
     location prompts, "items" inside a longer or different sentence).
   - `firstStop(env)`, `isAnswered(stop:from:)`, `isAnswered(part:from:)`: the resume decision.
   - `arrival(scannerUp:landingUp:)`: `.waiting`, `.scanner` or `.readAtOnce` (the landing wins).
   - `namesAnEarlierRun(word)`, `cleanedCount(word)`: reading the clean-up's result.
2. **The clean-up.**
   - The code photo is dated now (it has to be the picker's newest), not 2001. The delete button in the test's
     own launch already deleted it (it is owned by that launch). The clean-up launch deleted it only as "a
     recorded asset made in the last day"; after a day it was left. Now `mayDeleteLeftover` (pure) also allows a
     recorded picture that reads as the seed's own code (`isTheSeedsCode`: one QR code, `codePhotoRoutine`'s),
     whatever its age. A picture's bytes are read only for a recorded asset that the dates do not explain.
   - The record (`tmp/studio-device-owned-assets.txt` in the app's container) stays across launches and runs:
     it is not in prompt 332's sweep, and a test install does not empty `tmp/`. iOS may empty `tmp/` when
     storage is low, and deleting the app removes it. But a later run's own clean-up deletes only what ITS
     launch made, so leftovers of an earlier run stayed until someone ran the clean-up test. Now
     `deleteTestAssetsNow` reports `cleaned <n>, <m> recorded by an earlier run` when the record names more, and
     the test then runs the clean-up launch as well.
   - Nothing outside the record is ever deleted or looked for. If the record is lost, leftovers are found by
     hand: the videos are dated 3–6 February 2001; the code photo is a QR code on white, dated the day of the run.
   - **Clean-up only:** `StudioDeviceCleanUpUITests.testDeleteLeftoverTestVideos` (prompt 319) already is that
     run. It used the same recogniser, so it would have refused the same prompt. It now also prints
     `STUDIO-DEVICE clean-up only: deleted <n>`.
3. **Resume.** In the third tour a stop answered before is left out whole (`runs(_:)`: set-up, hold and what
   follows), printed as `EYETOUR SKIP <n> (answered before …)`. No stop of that tour needs an earlier one's
   result, except that stop 2 used the Studio that stop 1 opened: it now opens it itself when stop 1 was left
   out. The 319f and 319g tours are unchanged: each stop builds on the one before, nothing in them needs what
   the person did, so an answered stop's steps run and only its hold passes at once. `hold` and the part-1 skip
   read the same rule.
4. **A code read at once.** `scannerOrLanding` waits for the scanner or its landing (stop 5: the import
   preview; 6: the import confirm; 7: the alert). The landing: an `EYETOUR NOTE`, no camera check, and the hold
   says that the code was read at once. The scanner: two more seconds for a code in view to be read, then the
   usual hold. Neither in 15 s: the stop fails with that as its message. At stop 4 (Choose from Photos) a code
   read at once fails the stop with what to do, since the picker cannot be opened any more.
5. Festival's "Scan a code" workaround (the sheet opening on My Code) stays; prompt 337 fixes the app.

## Not in scope / left out

- Production scan code, and Festival's sheet opening on My Code (prompt 337).
- Looking through Photos for assets no record names (by the 2001 date or otherwise): a test launch does not
  read the person's library.
- Moving the record out of `tmp/`.
- A dry-run stand-in for "a code read at once": the canned scan is tapped by the test, after the scanner is up.

## Output

- Test code: `ios/App/SnappetUITests/DeviceTourRules.swift` (new), `DeviceTestSteps.swift`,
  `StudioDeviceSeedTestCase.swift`, `StudioDeviceCleanUpUITests.swift`, `StudioPhotosDeviceUITests.swift`;
  `ios/App/SnappetTests/DeviceTourRulesTests.swift` (new).
- Not test code:
  - `ios/App/Snappet/Features/WorkoutTracker/StudioDevicePhotosSeed.swift` (all of it is `#if DEBUG`, and acts
    only with its seed argument on the test store): `mayDeleteLeftover`, `isTheSeedsCode`, `cleanedWord`, the
    clean-up launch reading a recorded picture.
  - `ios/App/project.yml`: `SnappetUITests/DeviceTourRules.swift` is also a source of `SnappetTests`.
- `pdd/context/decisions.md`, `studio-review/PLAN.md`.
- No golden frame changes and no knowledge-graph change: nothing a person can reach changed.

## How to run the clean-up only (the lead, with the person)

```sh
TEST_RUNNER_SNAPPET_DEVICE_STUDIO=1 xcodebuild test-without-building -scheme SnappetDevice \
  -destination 'id=<udid>' -only-testing:SnappetUITests/StudioDeviceCleanUpUITests/testDeleteLeftoverTestVideos
```

It deletes what the record names and the seed provably made, answers iOS's one Delete prompt, and prints
`STUDIO-DEVICE clean-up launch: cleaned <n>[, left <ids>]` and `STUDIO-DEVICE clean-up only: deleted <n>`.
`cleaned 0` with no prompt: the record names nothing that is still in Photos.

## Verify

Run on 2026-12-13, on a Mac with the iPhone 17 Pro Max simulator (`0293041F…`). Nothing was run or installed
on a phone.

- **Unit suite** (`-only-testing:SnappetTests`): 4095 tests, 12 skipped, 0 failures (4081 before, plus
  `DeviceTourRulesTests`' 14). `GuidedTourSeamTests`: 11 tests, 0 failures.
- **Device build:** `xcodebuild build-for-testing -scheme SnappetDevice -destination 'generic/platform=iOS'
  -allowProvisioningUpdates`: TEST BUILD SUCCEEDED.
- **Dry runs on the simulator** (`TEST_RUNNER_SNAPPET_EYE_TOUR_DRY=1`, scheme `Snappet`), all 0 failures:
  - part 2, stops 5–7: 92 s; stop 5's four readings ok with the canned scan; stops 6 and 7 up to the scanner
    ("Camera access" on a simulator); the My Code note still shows at stop 6 (the app is unchanged here).
  - both parts with `TEST_RUNNER_SNAPPET_EYE_TOUR_FROM=6`: part 1 skipped before its launch; part 2 printed
    `EYETOUR SKIP 5 (answered before …)`, opened Festival from a fresh launch, and ran stops 6 and 7: 86 s.
  - part 1: 189 s, stop 1's four readings and stop 2's ok (the share took 6.5 s; 180 × 320 px, 10.0 s).
  - part 1 with `FROM=2`: `EYETOUR SKIP 1`, then stop 2 opened the session and the Studio itself: 121 s.
- `scripts/ci-ui-shard.py --check`: ok (109 classes; no new UI test class).
- **Never executed anywhere:**
  - iOS's "delete <n> items" prompt being answered (the recogniser is unit-tested on the wording from the run's
    log; the tap is the same code that answered "delete 4 videos" in earlier runs);
  - the delete button reporting an earlier run's record, and the clean-up launch that then follows;
  - the clean-up launch on a code photo older than a day: reading a recorded picture's bytes from Photos
    (`imageData`) and deleting it (`isTheSeedsCode` itself is unit-tested on the seed's PNG and on other codes);
  - `StudioDeviceCleanUpUITests.testDeleteLeftoverTestVideos` since this change;
  - a code read at once at any stop (`scannerOrLanding`'s `.readAtOnce` branch, its hold texts, stop 4's
    failure); the dry run only takes the `.scanner` branch;
  - a resumed run on a phone, and stops 3 and 4 in any run of this code (the dry run has neither);
  - that the record survives a new `xcodebuild` install on the phone (it survived a relaunch in the run:
    the clean-up launch asked about the same 5 assets).
- **Not run:** the other simulator UI classes (the changed files are compiled only into device-test classes
  that skip on the simulator, apart from the dry runs above).
