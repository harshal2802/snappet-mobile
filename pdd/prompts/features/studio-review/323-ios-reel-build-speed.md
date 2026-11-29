# Prompt: A highlight reel is ready in seconds, with or without highlight feedback

**File**: pdd/prompts/features/studio-review/323-ios-reel-build-speed.md
**Created**: 2026-11-28
**Project type**: Native iOS fix (Swift) — code lands in this repo.
**Chain**: Outside the P-steps of `PLAN.md` (a "—" row). Found by prompt 319's first device pass
(Found 2). Built on `studio-v2` with prompts 319 and 320.
**Context**: `pdd/context/project.md`, `pdd/context/conventions.md`, `pdd/context/decisions.md`

## What users saw

On the iPhone 13 Pro Max (2026-11-27, first device pass of prompt 319) a highlight reel stayed on
"Building your reel…" for over 7 minutes, twice, with three to five generated 40 s clips. That
launch still read the person's own `highlight-feedback.jsonl` (298 lines). Prompt 320 moved test
launches to an empty scratch log, and then the reel built at once. So a real person who has
given highlight feedback could wait minutes for every reel.

## Cause

- `AppModel.recomputeFeedbackTuning()` (on launch, from `RootShell`) replays the feedback log
  (`FeedbackStore.exportAll()` → `FeedbackReplay`). Once the log holds at least 5 endorsed
  highlights it gives a `TunedWeighting` (the person's log: HR 0.8 / scene 0.2).
- With a tuning, `AppModel.sceneSelector(for:)` runs `SceneScorer` before every reel
  (`ReelViewModel.generate`, every Generate and Regenerate) and before every feed Animate
  (`ClipExportCoordinator`). Without a tuning it skips the scorer. That is why an empty log was fast.
- The scorer read **one frame for every second of every clip**. Each frame got a new
  `AVAssetImageGenerator`, a Core Image sharpness pass and three Vision requests (saliency, faces,
  bodies). Nothing was kept, so the next reel of the same clips did it all again. The work scaled
  with footage length: a 10-minute clip is 601 frames, and a week or progress reel adds up every
  clip in it. It ran off the main actor (a nonisolated `async` method), but the reel waited for it.
  Replaying the log itself takes about 1 ms.
- It allowed iCloud downloads (`isNetworkAccessAllowed = true`), so an iCloud-only clip was
  downloaded in full to read a few frames.

## Measurements (simulator)

Own simulator (iPhone 17 Pro, iOS 26.5) on an Apple-silicon Mac that other agents were also
using. `SceneScorerTimingTests.testMeasureReelPickTimes` (opt-in, `SNAPPET_MEASURE_SCENE=1`) generates
1080×1920 H.264 clips (15 fps, a key frame every 2 s, a pattern that changes every second) and runs
the reel maker's pick as `ReelViewModel.generate` does: replay → tuning → scene scores → engine.
"Scene" is the wall time of the scene step. "Again" is the same clips a second time with the same
scorer.

| Log | Clips | Before: scene (frames) | Before: again | After: scene (frames) | After: again |
|---|---|---|---|---|---|
| empty | 5 × 40 s | 0 ms (not run) | 0 ms | 0 ms (not run) | 0 ms |
| synthetic, 298 lines | 5 × 40 s | 9,989 ms (205) | 10,259 ms | 1,316 ms (30) | 4 ms |
| synthetic, 298 lines | 1 × 300 s | 14,751 ms (301) | 14,052 ms | 239 ms (6) | 2 ms |
| real copy, 298 lines (local only) | 5 × 40 s | 9,788 ms (205) | 9,454 ms | 1,985 ms (30) | 8 ms |
| real copy, 298 lines (local only) | 1 × 300 s | 13,297 ms (301) | 13,355 ms | 446 ms (6) | 3 ms |

- Replaying the log: 0–1 ms in every case. The engine's pick: 1–31 ms.
- Before, about 48 ms a frame on the simulator: roughly one third decoding, two thirds Vision and
  Core Image. The new scorer reading every second (`Budget.everySecond`, one generator per clip,
  one Vision pass) still took 8.1–10.7 s, so the gain comes from reading fewer frames and from the
  cache, not from the other changes.
- **The simulator is far faster than the phone was.** 205 frames took 10 s here and over 7 minutes
  on the phone (more than 2 s a frame, or a frame that never came back; the pass could not tell).
  This prompt does not explain that gap. The fix limits it either way: a reel reads at most 36
  frames, and the scorer returns after 3 s whatever happens.
- The synthetic and the real log tune to the same weights (HR 0.8 / scene 0.2), and both give the same
  picks. No content of the real log was printed or committed; it was read from a local copy for this
  table only.

### Picks before and after (fixture clips, synthetic log)

`testSampledScoresPickTheSameClipsAsEverySecond` compares one frame a second (the old reading)
with the new plan on the same five clips:

| Reel | One frame a second | New plan |
|---|---|---|
| Session (full-length clips) | clips 1, 2, 3, 4 (moments 137, 240, 305, 407) | clips 1, 2, 3, 4 (moments 140, 206, 307, 414) |
| Week (trimmed moments) | two moments in each of clips 1–4: 101/137, 203/240, 305/331, 407/433 | two in each of clips 1–4: 113/140, 206/233, 307/334, 414/434 |
| No feedback (no scene term) | clips 1, 2, 3 | clips 1, 2, 3 |

The same clips are featured. With feedback the reel still differs from the reel without it (clip 4
comes in), so the tuning still changes the result. In a full-length reel the moment is used only
to choose the clip, and each clip plays whole. In a week reel the moments move by 1–12 s inside the
same clips, because the scene score is now known every 6–7 s, not every second.

## Fix

- **`SceneSampling`** (new, `Services/SceneSampling.swift`, PURE, unit-tested): the plan.
  - `Budget.standard`: at most **6 frames a clip** and **36 a reel**, never two frames under 1 s
    apart, and a **3 s** wall-clock limit. If a reel has too many frames, the clips with the most
    frames lose one each in turn, and every clip keeps at least one.
  - Frames are the centres of equal parts of the clip. They are read in `readingOrder`: every clip's
    middle frame first, then the rest. If time runs out, each clip still has a score.
  - `cacheKey`: asset id + modification date, so an edited asset (a bake saved to the original) is
    scored again.
  - `Lookup`: an offset takes the nearest frame of **its own clip**. A clip with no frame (time ran
    out, not on the phone) takes the reel's mean score, so it is neither helped nor hurt. At one
    frame a second this is the old nearest-frame rule.
  - `Budget.everySecond` is the old reading, kept as the reference for tests.
- **`SceneScorer`**:
  - reads only the planned frames, with one `AVAssetImageGenerator` per clip (the async
    `image(at:)`) and the three Vision requests in one handler pass;
  - keeps raw signals in memory per asset version and frame, so a second reel of the same clips
    reads nothing (about 400 clips are kept, then the cache is cleared);
  - the reading runs in its own task. `visualScore(for:)` returns when the reading is done or at
    the time limit, whichever is first. A frame or an asset that never comes back cannot hold the
    reel. Cancelling the caller cancels the reading;
  - is `@concurrent` (off the main actor);
  - never downloads from iCloud. Each clip's version comes from one `PHAsset` fetch for the whole
    reel, and the video is requested from Photos only for a clip that has a frame the cache lacks;
  - logs one line per reel (`SceneScorer` category: frames planned, decoded, from the cache, time,
    whether the limit was hit) and an `os_signpost` interval `sceneScores`.
- **After review:**
  - each Photos request and each frame decode has its own 1 s limit. A clip that runs over is
    unavailable for the session (until relaunch or an edit of the asset), takes the mean, and is not
    asked for again;
  - clips are read three at a time in two passes (every middle frame, then the rest), at most one
    reader per clip across reels, so one stuck clip cannot starve the others or every Regenerate;
  - a failed decode is retried once on a later reel;
  - the cache evicts the least recently used clip outside the current reel;
  - scores are kept per clip (two clips with the same start offset no longer share);
  - each call returns its own stats;
  - the time-limit timer is cancelled when the read finishes.

  After a reel that hit the 3 s limit, a Regenerate reads further and can pick different clips
  (decisions.md).
- **After the second review:**
  - a clip is given up only after two strikes. A strike is the clip's own 1 s load or frame limit;
    being cut off by the reel's 3 s limit is no strike;
  - an iCloud-only clip takes the mean and is looked at again on the next reel;
  - timed-out or cancelled Photos requests are cancelled;
  - stats count busy clips (another reel is reading them), given-up clips and iCloud-only clips
    separately, and `framesRead = framesDecoded + framesFromCache`;
  - sleep lengths are clamped.
- **After the CI hang (2026-11-29).** The test's video writer waited forever once the CI encoder failed.
  - The writer now stops on failure, has a deadline, falls back to default settings, and otherwise skips
    the test.
  - No test budget is infinite, and every test has a hard cap that fails rather than hangs.
  - The scorer's limits no longer depend on Swift's task thread pool: a dispatch timer, the callback decode
    API, and Vision and Core Image on a dispatch queue (decisions.md).
- **`AppModel.sceneSelector(for:)`** uses `visualScore(for:)`. The tuning gate is unchanged: no
  feedback, no scoring. The fusion weights still come only from the replayed log.
- `HighlightEngine` is unchanged.

## Acceptance criteria

- [x] Five 40 s clips with a 298-line log: scene step 1.3–2.0 s on the simulator (was ~10 s); a second
      reel of them 4–8 ms. A 5-minute clip: 0.24–0.45 s (was 13–15 s).
- [x] The scorer returns at its time limit when an asset never resolves (`testAStuckClipReturnsAtTheTimeLimit`).
- [x] The same clips are featured as with one frame a second, and the scene term still changes the
      pick (`testSampledScoresPickTheSameClipsAsEverySecond`).
- [x] The pure plan, cache key and lookup are unit-tested (`SceneSamplingTests`, 12 tests).
- [x] No platform imports in `HighlightEngine` (untouched). Vision stays in `Services/`.
- [x] `decisions.md` entry; knowledge graph `scenescorer` node updated.

## Owed on device

On the phone, with the person's real feedback log (it is in place on a normal launch, not a test
launch):

1. Build a **weekly reel** (Clips → week) and time "Building your reel…" from the tap to the
   preview. Expect a few seconds at most.
2. Build an **activity progress reel** the same way and time it.
3. Tap Regenerate on each and time again (the cache should make it near instant).
4. Optional: in Console, filter the `SceneScorer` category for the "Scene scores:" line. It gives the
   frames read, the time taken, and whether the 3 s limit was hit. If the limit is hit on short
   clips, the phone reads frames much more slowly than the simulator. That gap is the open question
   above.

## Test plan

1. `SceneSamplingTests`, `SceneScorerTests`, `SceneScorerTimingTests` (the measurement is opt-in:
   `TEST_RUNNER_SNAPPET_MEASURE_SCENE=1`, optional `TEST_RUNNER_SNAPPET_REAL_FEEDBACK_LOG=<local copy>`).
2. Full `SnappetTests`; the reel and feed UI classes (`Feed*UITests`, `Clips*UITests`,
   `ReelHR*` simulator tests, `ActivityProgressUITests`); a device compile.

Results (2026-11-28/29, own simulator, a loaded Mac):
- `SnappetTests`: 3833 tests, 0 failures, 14 skipped.
- `ActivityProgressUITests`, `ClipsFeedUITests`, `ClipsPostUITests`, `FeedHRCardUITests`,
  `FeedMediaCarouselUITests`, `FeedViewUITests`, `FeedWallUITests`, `RecapClipExportUITests`,
  `ReelHRDeviceUITests` (skips off a phone): 31 tests, 1 skipped. One failure,
  `testSessionDetailOpensPastClipsAndViewer`: a 6 s wait for the Apps tab's Gym Tracker card, before
  any reel code runs. It passed on rerun (50 s).
- After the review fixes: `SnappetTests` 3838 tests, 0 failures, 14 skipped (new:
  `testOneStuckClipDoesNotStarveTheOthers`, `testAStuckReelReturnsAtTheTimeLimit`,
  `testAFailedFrameIsRetriedOnce`, `testTheCacheEvictsOutsideTheCurrentReel`, the per-clip lookup and
  passes tests); the same nine UI classes, 31 tests, 0 failures, 1 skipped; device compile succeeded.
  The picks are unchanged (same table as above).
- The Scene* classes ran again after the last change: all pass. Device compile (`generic/platform=iOS`, fresh folder): BUILD SUCCEEDED.
