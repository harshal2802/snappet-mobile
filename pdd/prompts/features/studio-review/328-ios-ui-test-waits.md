# Prompt: UI tests that fail when the Mac is busy wait for what they expect, and the slowest one is short again

**File**: pdd/prompts/features/studio-review/328-ios-ui-test-waits.md
**Created**: 2026-11-28
**Project type**: iOS (UI-test target only, no app code)
**Chain**: Outside the P-steps of `PLAN.md` (a "—" row). Built on `studio-v2` at `82b6c5f2`.
**Context**: `pdd/context/project.md`, `pdd/context/conventions.md`, `pdd/context/decisions.md`

## Goal

A full UI-suite run on 2026-11-27, with the Mac's load average at 200–330, failed ten tests that pass
when run alone. Each one assumed the app would be ready within a few seconds, or read a value straight
after the step that changes it. Make each wait for the state it expects (with a long ceiling, not a
delay), and take the two longest tagging tests back to a normal length.

## Context the implementer needs

- The run's log and summary: `uifull.log` / `uifull-summary.json` in the session scratchpad (the
  xcresult was deleted). The failure text for each test is in the table below.
- Shared helpers live in `UITestTaps.swift` (`tap(_:until:)`, `scrollIntoView`). Seven classes had their
  own copy of `tapWhenHittable` that waited 4–6 s for the element and then tapped it whether or not
  it was hittable.
- XCUITest waits for the app to go idle before each step. If a video is playing, the app never goes
  idle and every step waits out the idle timeout (about 60 s).

## Approach

New in `UITestTaps.swift` (prompt 328):

- `UITestWait.ceiling` = 30 s. This is a ceiling, not a delay: every wait returns as soon as its
  condition holds.
- `XCUIApplication.tapWhenReady(_:)` (reworked after review; see "Review round" below) works in two stages:
  - Existence: it waits 5 s with no swipe, then swipes up for an element below the fold, then waits
    up to the ceiling.
  - Hittable: it waits 5 s for the element to become hittable before any scroll, so a sheet still
    sliding in is not swiped. Only then does it scroll the element into view and wait up to the
    ceiling.

  It taps as soon as the element is hittable. The seven per-class `tapWhenHittable` helpers now call it.
- `XCUIElement.waitUntil(_ predicate:)`, `waitUntilLabel(_:)`, `waitUntilValue(_:)` and
  `waitUntilHittable()` are `XCTNSPredicateExpectation` waits. They are for values that settle after
  the step that caused them. The names are deliberately not `wait(for:)` / `waitForLabel`, so that
  `scripts/ci-ui-shard.py` does not match unrelated `XCTWaiter().wait(for:)` calls or other classes'
  private `waitForLabel`, and a change to the helper file selects only the classes that use it.
- In the seven classes, every positive `XCTAssertTrue(x.waitForExistence / waitForNonExistence(timeout: N))`
  now uses `UITestWait.ceiling`. Negative checks (`XCTAssertFalse(… waitForExistence(timeout: 1))`) keep
  their short timeouts, because a longer one there would only add time. The `a.wait(N) || b.wait(M)` pairs
  were handled one of three ways:
  - Interval runner's `staticTexts[x] || otherElements[x]`: replaced by one any-type query with the
    ceiling.
  - Player's "surface or missing title": replaced by one `identifier IN {…}` query with the ceiling.
  - Festival's scanner-or-permission check and three other pairs (in RacketPlayer, RacketMatch and the interval runner): kept as they were.

## Per test

"Before" times come from the 2026-11-27 run under load, and from the rerun that morning with no other
tests running. "After" times are from this prompt's runs (see the test plan).

| Test | Failed with | Cause | Fix | Duration before → after |
|---|---|---|---|---|
| RacketSportsUITests.testPickleballSinglesTagSaysWhoServesNext | `racket.videos.mark.0` should exist | `tapWhenHittable` waited 6 s for Your videos' rows | `tapWhenReady`; the two labels after the tag tap use `waitUntilLabel` | 46 s (fail) / 50 s → 55–59 s; 5/5 under load |
| RacketSportsUITests.testTableTennisMatchIsScoredGameByGameAndDecides | (memory: pre-existing failure on main) | Passed alone on 2026-11-27 (196 s) and here. No current failure found; it gets the shared waits | shared waits | 196 s → 220–238 s; 5/5 under load |
| RacketPlayerUITests.testNoRalliesAndEndOfGame | PlayerEnd | A fixed 7 double taps (+10 s each) to reach the end of a 1:00 game. On a busy Mac a pair arrives more than 0.3 s apart, the app reads two single taps, and the playhead stays put | `skipToTheEnd()` double-taps until Replay shows (ceiling 40 pairs). `testControlsHideByThemselvesWhilePlaying` had the same loop and uses it too | 47 s (fail) / 48 s → 65–80 s; 5/5 under load |
| FestivalUITests.testCreateALineupFromScratchThenAddADay | Timed out evaluating UI query (load); "the new day appears" (alone, 6 s wait) | 6 s waits for the new day's section after the Add-a-day sheet closes | ceiling waits | 284 s (fail) / 388 s (fail) → 64–108 s; 5/5 under load |
| FestivalUITests.testScanningAFriendsCodePresentsTheImportConfirm | Failed to terminate com.snappet.app | Not in the test. XCUITest could not stop the previous test's app on a Mac at load 300. It passes in the later runs. Nothing in test code can wait on this | none (reported) | 61 s (fail) / 25 s → 20–25 s; 5/5 under load |
| RacketTaggingUITests.testTagFixAddAndShotsShowTheRallysVideo | `real frames` | (1) The Fix sheet's stand-in reads "Loading video…" until the frames are ready, and the test asserted it never appeared within 3 s. (2) **Slowness:** the tag sheet loops the rally's video. While it plays the app is never idle, and every later step waited out the ~60 s idle timeout (measured: rules tap +61 s, rules close +124 s, tag close +106 s, each swipe +55–78 s) | (1) Wait for the stand-in to go away. This changes what the check says: before, "the placeholder never appears within 3 s"; now, "the placeholder is gone within 30 s". It still fails if the video never loads, because the placeholder then stays and reads "No video saved". (2) Pause the loop once the sheet has shown it playing, as a person reading the sheet might; looping itself is `RacketRallyVideoUITests`' job | 575 s (fail) / 330 s / 670 s (fail, this Mac at load ~200) → 162 s at load 200–280; 145–200 s; 5/5 under load |
| RacketTaggingUITests.testWalkBadminton | XCTAssertTrue failed | The class's `tapWhenHittable` waited 4 s. It ran straight after TagFix on the same clone and was probably still paying for that test's busy app (363 s). This walk seeds no bundled video, so there is no loop to pause | `tapWhenReady`, ceiling waits | 363 s (fail) / 60 s → 84–161 s; 5/5 under load |
| RacketRecordingUITests.testMatchRecordsEverythingThenStopsToTheSplitPrompt | XCTAssertTrue failed (no message, at 29 s) | Selected chips and the "Recording…" status were read straight after the camera appeared | `waitUntil(isSelected)` and `label BEGINSWITH 'Recording'`, plus waits on the split line, the "not split yet" row and "2 marks" | 29 s (fail) / 84 s → 92–148 s; 5/5 under load |
| StructuredIntervalRunnerTests.testForceSensorShowsLiveForceAndTargetBand | live force during the hang | The force panel is on screen only during a 7 s hang after a 5 s get-ready, followed by 2 min of rest. A busy Mac's queries missed the window | Wait across the reps (5 + 7 + 120 + 7 + 15 s ceiling), and read the target band with `waitUntilLabel`. The "52 kg" max label also waits | 182 s (fail) / 50 s → 72–109 s; 5/5 under load |
| RacketMatchUITests.testPadelSetsItsDeuceRuleBeforeTheMatchForm | "Jordan & L" ≠ "Jordan & Lee" (alone) | The team name is worked out as each letter lands, and the field showed the last letters a moment later | `waitUntilValue("Jordan & Lee")` | 41 s (fail) → 68 s at load 230–550; 60–81 s; 5/5 under load |

Real app bugs found: none. The rally video looping while the rules sheet is open is intended (the tag
sheet loops the rally until paused). `RacketPlayback.stop()` leaves `playing` true, but nothing reads it
after the view has gone, so it was left alone.

## Review round (PR #507)

- **`skipToTheEnd` could pass without skipping.** The 1:00 game plays to its end by itself, so 40
  double taps would reach Replay even if double tap were broken. It now first proves a skip: within
  three tries, the clock in `surface.value` must jump at least 8 s more than the wall time the tap
  took. Only then does it loop. `testControlsHideByThemselvesWhilePlaying` passes `proveSkip: false`,
  because by then its game has been playing since the player opened (on a busy Mac, most of the
  minute). The skip itself is proven in `testNoRalliesAndEndOfGame` and
  `testTapTogglesControlsSpeedMenuSkipAndModes`.
- **`tapWhenReady` swiped before it waited.** `scrollIntoView`'s not-hittable loop ran straight away,
  so a sheet still sliding in could be swiped. Now it waits 5 s for hittable, then scrolls, then waits
  up to the ceiling.
- **`tapWhenReady` waited too long before the first swipe.** The 15 s existence wait cost ~11 s on
  every tap of an element below the fold. It is now 5 s (`firstLook`).
- **TagFix's pause was a silent `if`.** It now asserts the loop reads "Pause" (it plays by itself)
  before tapping.
- **RacketRecording's three label predicates** now start with `exists == true AND`.
- The prompt's wording on `a || b` waits and on the Fix-sheet check is corrected above.

Rerun after the fixes: the seven classes once each, at load 25–570 from other agents' simulators,
with no `yes` processes: **66/66 passed** in 4342 s of test time (4352 s before the fixes).
`testNoRalliesAndEndOfGame` took 50 s, `testControlsHideByThemselvesWhilePlaying` 51 s and
`RacketRecordingUITests` (lazy plan rows below the fold) 77 + 91 s. The 2× under-load rerun of the
player test was stopped on the coordinator's call: the Mac was at load ~650 with four agents'
simulators. It was not redone, because it needs both heavy slots (`/private/tmp/claude-501/heavy-slots.md`).

## Output

- `ios/App/SnappetUITests/UITestTaps.swift`: the helpers above.
- The seven test classes listed above: their `tapWhenHittable` now calls `tapWhenReady`, positive waits
  use the ceiling, and the per-test fixes.
- `scripts/test_ci_ui_shard.py`: the "call shape" test's example of a class that does not use
  `UITestTaps` is now `KilterStatsTests`, since `FestivalUITests` now uses it. Its bound is now < 15
  (10 users).

## Acceptance criteria

- [x] Each listed test waits on the state it expects; no new fixed sleeps.
- [x] TagFix is back to a few minutes, with every assertion kept.
- [x] `scripts/ci-ui-shard.py --check` passes and `scripts/test_ci_ui_shard.py` passes. Shard weights
  are unchanged (test counts are unchanged and there are no new files).
- [x] No app code changed (so no knowledge-graph change and no device compile).

## Test plan

1. The ten tests, 5 iterations each, on a dedicated iPhone 17 Pro (iOS 26.5) simulator, with 6
   `yes > /dev/null` processes running for the whole run (load average 300–480): **50/50 passed**
   (times are in the table).
2. The seven changed classes, run once without the extra processes (load average about 300 from the
   other agent): **66/66 passed**. TagFix took 115 s.
3. Full `SnappetTests` unit suite once: 3817 tests, 13 skipped, 0 failures (the first try hit "test runner hung before establishing connection" at load ~300 and was rerun).

Note on "load". The other agent's simulator kept this Mac at a load average of 180–550 for the whole
session, so even the runs "without load" were heavier than the failing night's 200–330.
