# Prompt: A ready-made test routine in debug builds, and a phone-only checklist (prompt 346)

**File**: pdd/prompts/features/346-ios-phone-test-routine.md
**Created**: 2026-12-24
**Project type**: Native iOS (Swift / SwiftUI): debug-only code and a test document. Nothing ships.
**Chain**: after 342–345 on `feat/routine-play-upgrades`.
**Context**: `pdd/context/project.md`, `pdd/context/conventions.md`, `pdd/context/decisions.md`
**Schema**: none.

## Goal

The phone checklist for the routine upgrades opened with six hand steps that set a starter routine up, and
asked the owner to repeat checks the simulator UI tests already make. The owner's words (2026-12-24): "I want
you to figure out why it's asking the step it can automatically do." Two things:

1. A **debug-only, ready-made routine**, set up the way the old section 1 left "5-Minute Mobility", so the
   phone test starts at Start Workout. It must not alter or overwrite the owner's routines or data.
2. The checklist **cut to what only a phone can tell**, with the rest moved to a "covered automatically" note.

## Context the implementer needs

- A debug build has the same bundle id as the TestFlight build, so it runs on the owner's real store.
  Whatever a debug build adds stays in their data and their backups.
- Starters are seeded from `WorkoutTrackerModule.seedStarters()` (a `.task` on the Gym Tracker). A deleted
  starter is remembered in `workoutlog.dismissedStarters`; only starters have that.
- UI tests open "the first routine row" and expect a starter there; a test launch is
  `UITestStore.isTestLaunch`. The unit-test host sets `XCTestConfigurationFilePath`.
- Focus mode runs a block's prescribed rest only when it is above zero (`RoutineFocus.startsRest`).

## Approach

- `PhoneTestRoutine.swift`, the whole file inside `#if DEBUG`:
  - `blocks()`: Cat stretch 0:10 × 1; World's Greatest Stretch 0:20 × 2, ramped, 10 s rest; Hamstring stretch
    0:30 × 1; Goblet squat 4 × 5 at 40 lb, ramped. One block per check on the list.
  - `routine(now:)`: a plain routine (`isStarter == false`) with a **fixed id**, dated now so it sits at the
    top of the owner's routines.
  - `mayRun(arguments:environment:)`: false on a test launch and under the unit-test host.
  - `seedIfNeeded(context:defaults:now:)`: once per install (a `UserDefaults` flag), and only when no routine
    with the fixed id is in the store. It inserts one row and changes no other.
- `WorkoutTrackerModule.seedStarters()` calls it inside `#if DEBUG`.
- `docs/testing/routine-play-upgrades-checklist.md` rewritten: by ear, on screen, by voice, what was kept;
  then "If you have two more minutes", "Covered automatically", "What no test can do".

### Decisions

- **Seeded, not a debug menu.** The point is one less thing to do; a menu entry is another hand step.
- **Once per install, and a deleted copy stays deleted.** It lives in the owner's real store, so it behaves
  like a routine of theirs: no re-adding on every launch, no starter flag, no entry in `dismissedStarters`.
- **A fixed id** so a restored backup that already holds the copy is not given a second one.
- **Its own routine instead of edits to "5-Minute Mobility"**: nothing of the owner's is rewritten.
- **A weights block is in it**, though its sets land in the owner's lift history: the ramp's weights are on
  the phone list. The checklist says to delete the test session afterwards.

## Output

- `ios/App/Snappet/Features/WorkoutTracker/PhoneTestRoutine.swift` (new, `#if DEBUG`)
- Change: `WorkoutTrackerModule.swift` (`seedStarters`)
- Unit: `SnappetTests/PhoneTestRoutineTests.swift` (new, `#if DEBUG`)
- `docs/testing/routine-play-upgrades-checklist.md`
- `docs/knowledge-graph/data.js`, `pdd/context/decisions.md`, `pdd/context/project.md`

## Acceptance criteria

- [ ] A debug build shows "Phone test" at the top of the owner's routines after the Gym Tracker opens.
- [ ] A release build has none of this code.
- [ ] Opening the Gym Tracker again adds nothing; a deleted copy does not come back.
- [ ] No other routine is changed by the seeding.
- [ ] A UI-test launch and the unit-test host never get the routine.
- [ ] The checklist asks only for what a phone can tell and names what the tests cover.

## Constraints

- Debug only. No schema change. No change to any existing routine or session.
- State verification honestly: written without a Swift toolchain; the first compile is GitHub's or the
  owner's Mac. The routine has not been seen on a phone.

## Test plan

1. `SnappetTests/PhoneTestRoutineTests`.
2. The existing routine UI tests still pass (they must not see the routine): `WorkoutRoutineFocusUITests`,
   `WorkoutSessionFeedbackUITests`, `RoutineScheduleUITests`.
3. On an iPhone: the checklist.
