# Prompt: Progressive sets — ramp inside a session, and a suggested next step after it (prompt 344)

**File**: pdd/prompts/features/344-ios-progressive-sets.md
**Created**: 2026-12-22
**Project type**: Native iOS feature (Swift / SwiftUI) — code lands in this repo.
**Chain**: the owner's routine-play asks of 2026-12-21, part 3 of 4 on `feat/routine-play-upgrades` (after 342
timer and 343 focus mode; before 345 session feedback).
**Context**: `pdd/context/project.md`, `pdd/context/conventions.md`, `pdd/context/decisions.md`
**Schema**: `pdd/context/snappet-core-schema.md` (one additive Optional, `rampSets`, on `RoutineExercise` and
`SessionExercise`; no new raw value)

## Goal

The owner's words: "progressive sets, e.g. 30 s today → challenge 35–40 s next time; for weights (e.g. 40 lb)
help plan toward the max on that drill"; "maybe suggest the bump" (not automatic); "within a session ramp the
sets (e.g. 4 sets: warm-up first, then try to touch the max) and ask if they want to go up next time". The
agreed simple start: hit the target last time → a small bump; missed → hold.

## Context the implementer needs

- A routine block's targets: `RoutineExercise.weight` (+ unit, + free-text `reps`) for strength,
  `targetDurationSec` (or a count-down spec's `workSec`) for a simple timed block. `sets` is the planned count.
- A session started from a routine reads those through `SessionExercise.target*` (`RoutineSessionBuilder`).
  Every set at the same target: `quickAddSeed` repeats the last set; the hold timer counts down from the target.
- Nothing compares a finished session with its routine's targets. `Features/Progression` is the training buddy
  (XP), unrelated.
- The finish screen is `FreeformDoneSummaryView`; it can fetch the routine by `session.routineID`.

## Approach

- **Pure** `SetProgression.swift`:
  - **Ramp**: `rampFractions(sets:)` (2 → 70 / 100 %; 3 → 60 / 80 / 100; 4 → 50 / 70 / 85 / 100; more → even
    steps from 50 %), `rampedWeight` (on the person's ± step grid, never above the target), `rampedSeconds`
    (5 s steps), the stage (Warm-up / Build / Top set) and the hint line.
  - **Verdicts**: `holdVerdict` and `weightVerdict` → bump / hold(met, of) / not worked. Without a ramp every
    planned set has to reach the target; with a ramp only the top set does.
  - **Review**: `review(exercises:blocks:…)` pairs the session's exercises with the routine's blocks
    (`RoutineQuickEdit.blockIndexes`) and returns suggestions (current → next, a stretch for holds, the reason,
    the best so far for a weight) and "stay" lines.
  - `applying(_:of:to:)` writes an accepted step into the routine's blocks.
- `rampSets: Bool?` on `RoutineExercise` (set in `RoutineBlockEditor`: "Ramp up to this weight / this hold",
  shown once the block has a target and more than one set) and on `SessionExercise` (carried by the builder).
- In the session: `quickAddSeed` seeds a ramped strength block's set with its share of the target and the hint
  ("Warm-up · 20 lb of 40 lb"); `HoldTimer.targetSeconds(for:setIndex:)` counts a ramped hold down from its
  share, and the set label says "Set 1 of 4 · Warm-up · 0:15 of 0:30".
- `NextTimeCard` on the finish screen: per met block "Go to 0:35" · "0:40" · "Keep 0:30"; per missed block a
  "Stay at …" line. Only a tap on Go writes the routine.

### Decisions

- **Suggest, never apply.** The routine changes only on a tap. No answer = no change.
- **Steps**: a hold grows 5 s under a minute (stretch 10), 10 s under three minutes, 15 s beyond; a weight grows
  one of the person's own ± steps (Workout Settings → Weight ± step).
- **"Met" is strict without a ramp** (every planned set), **and only the top set with a ramp.**
- **"Plan toward the max"** is the ramp (sets build to the block's target) plus the best ever logged shown
  beside a suggested weight. A separate 1RM model is not built.
- **Only blocks with a target are judged**: a simple timed block with a hold, a strength block with a weight.
  Bodyweight reps, climbs, runs, protocols and racket are left out for now.
- **The ramp does not travel in a routine QR code** (`SharedRoutine` is its own wire format; unchanged).

## Output

- `ios/App/Snappet/Features/WorkoutTracker/SetProgression.swift`, `NextTimeCard.swift`
- Changes: `WorkoutModels.swift`, `RoutineSessionBuilder.swift`, `HoldTimer.swift`, `FreeformPlayerView.swift`,
  `RoutineEditorView.swift`, `RoutineDetailView.swift` (a "· ramp" suffix), `FreeformDoneSummaryView.swift`
- Unit: `SnappetTests/SetProgressionTests.swift`
- `docs/knowledge-graph/data.js`, `pdd/context/decisions.md`, `pdd/context/project.md`

## Acceptance criteria

- [ ] A 4-set block ramped to 40 lb (5 lb steps) seeds 20 / 30 / 35 / 40 lb with "Warm-up / Build / Top set".
- [ ] A 4-set hold ramped to 30 s counts down from 15 / 20 / 25 / 30 s.
- [ ] After a routine session where a 30 s hold was met on every set, the finish screen offers "Go to 0:35",
      "0:40" and "Keep 0:30"; Go writes the routine; Keep and no answer change nothing.
- [ ] A missed target shows "Stay at …" and no button.
- [ ] A Quick Session, and a block with no target, show no "Next time" card.
- [ ] A block that never turned ramp on encodes exactly as before.

## Constraints

- On-device only. Additive Optionals only.
- State verification honestly: written without a Swift toolchain; CI's results are in the PR.

## Test plan

1. `SnappetTests/SetProgressionTests`.
2. By hand: a routine with a 3 × 10 s hold; do all three; Finish → "Go to 0:15"; start it again → 15 s.
3. By hand: a routine with 4 × 5 at 40 lb, ramp on → the card seeds 20, 30, 35, 40.
