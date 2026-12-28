# Prompt: Routine focus mode, and a quick edit for order and sets (prompt 343)

**File**: pdd/prompts/features/343-ios-routine-focus-mode-and-quick-edit.md
**Created**: 2026-12-22
**Project type**: Native iOS feature (Swift / SwiftUI) — code lands in this repo.
**Chain**: the owner's routine-play asks of 2026-12-20/21, part 2 of 4 on `feat/routine-play-upgrades`
(after prompt 342's full-screen timer; before 344 progression and 345 session feedback).
**Context**: `pdd/context/project.md`, `pdd/context/conventions.md`, `pdd/context/decisions.md`
**Schema**: `pdd/context/snappet-core-schema.md` (no new field, no new raw value)

## Goal

Two asks about playing and adjusting a routine:

1. **A routine-level full-screen focus mode** while a routine plays, hiding the tabs and distractions; the
   person can switch back to the normal view to adjust things.
2. **An edit mode for a routine** to change the order of its items and the number of sets, in the original
   routine.

## Context the implementer needs

- Every session plays in `FreeformPlayerView`, a pager: a glass nav, a rail of exercise chips (the "tabs"), one
  page per exercise (hero, media shelf, record button, ledger) and a dock. It is already a full-screen cover.
- The heroes log through one funnel (`appendLog`), which also starts the rest timer when the dock's auto-rest
  switch is on. A met plan shows `PlanCompleteNudge` with "Next: … →".
- The routine editor can already reorder (Edit → drag) and change sets (open a block, a stepper), one block at
  a time and only on the saved routine. A running session can change one exercise's planned count
  (`plannedSets`) and cannot be reordered.
- UI tests that start a routine expect the pager.

## Approach

### Focus mode

- **Pure** `RoutineFocus.swift`: opens in focus (a routine, with drills, preference on); the drill in focus for
  the pager's page; position ("Drill 2 of 5", neighbours, how many are done); where focus moves by itself (the
  drill's plan is met and no rest runs → the next unfinished drill); whether a logged set starts the prescribed
  rest; the "Then: …" drill.
- `RoutineFocusView.swift` → `RoutineFocusShell`: chrome only. Top: **Normal view** · routine name + elapsed ·
  Finish. Then "Drill 2 of 5", a progress bar, the drill's name, the hero. Bottom: ‹ · "Then: …" and **Order &
  sets** · ›.
- `FreeformPlayerView.playerShell` chooses the focus shell or the pager. All of `loggingContent`'s sheets and
  covers stay attached to either, so both shells log through the same paths. The hero is the pager's own
  (`pageHero`), except a simple timed drill, which gets `HoldTimerPanel` inline (the ring is the screen).
- In focus mode: a logged set starts the block's prescribed rest whatever the dock's switch says (never after the
  routine's last set); a rest that runs out ends by itself, focus moves on, and — with the spoken cue on — a
  voice says "Rest over. <drill>, set 2 of 3."; a drill whose plan is met moves focus to the next unfinished one.
- The pager's nav gets a focus button (`freeform.focus`); Workout Settings → Routines → "Open routines in focus
  mode" (`workout.routineFocus.auto`, on by default).
- A UI-test launch starts with the preference OFF; `-uiTestRoutineFocus` opts in (the festival-onboarding
  precedent in `SnappetApp.init`).

### Order & sets

- **Pure** `RoutineQuickEdit.swift`: rows (name, symbol, sets, whether the count is editable), moving a row,
  applying rows to a saved routine, to a running session, and to the routine a session was started from (blocks
  pair with session exercises by exercise + name, in order).
- `RoutineQuickEditSheet` (in `RoutineFocusView.swift`): one list, each block with ↑ ↓ and − / +. Staged; Save
  writes.
- Entry points: a routine's detail ("Order & sets" in the blocks header → the saved routine); the player's
  overview page and the focus shell (→ the running session, with "Also update “<routine>”" on by default).

### Decisions

- **Focus mode is a second shell, not a second player.** One session, one log funnel, one set of sheets; the
  guided set-by-set player was retired in prompt 119 for that reason.
- **Focus is the default for a routine** (the ask: "while playing a routine"), a Quick Session stays on the
  pager (it starts empty), and there is a setting.
- **Focus mode runs the prescribed rests** even with auto-rest off: a guided run-through with silent gaps would
  leave the voice cue's "next up" hanging.
- **No auto-start of the next set after a rest.** Not asked; a timer that starts by itself logs sets nobody did.
- **Arrows, not drag handles,** in Order & sets: a forced edit mode makes a row's other controls unreliable,
  and arrows are testable. Long-press drag still works.
- **A structured protocol's count is not editable there** (it runs once; its sets are inside it — prompt 139).
- **From a session, the saved routine is updated by default** ("in the original routine"), with the switch
  visible; a block removed in the session keeps its place, an exercise added there is not added.

## Output

- `ios/App/Snappet/Features/WorkoutTracker/RoutineFocus.swift`, `RoutineQuickEdit.swift`, `RoutineFocusView.swift`
- Changes: `FreeformPlayerView.swift`, `HoldTimerCover.swift` (a set that logs nothing resets the timer),
  `RoutineDetailView.swift`, `WorkoutSettingsView.swift`, `SnappetApp.swift`
- Unit: `SnappetTests/RoutineFocusTests.swift`, `SnappetTests/RoutineQuickEditTests.swift`
- UI: `SnappetUITests/WorkoutRoutineFocusUITests.swift`
- `docs/knowledge-graph/data.js`, `pdd/context/decisions.md`, `pdd/context/project.md`

## Acceptance criteria

- [ ] Starting a routine opens focus mode: one drill, no rail, no dock. "Normal view" shows the pager on the
      same drill; the nav's focus button returns.
- [ ] In focus mode a simple timed drill shows the ring timer inline; other drills show their usual card.
- [ ] After a set the prescribed rest runs; when it ends focus is on the next set or the next drill.
- [ ] With the setting off, or for a Quick Session, the player opens on the pager.
- [ ] Order & sets on a routine's detail reorders blocks and changes set counts, and they stay changed.
- [ ] Order & sets in a running session reorders the session and, with the switch on, the saved routine.
- [ ] The existing workout UI tests pass unchanged (a test launch opens routines on the pager).

## Constraints

- On-device only. No model change.
- State verification honestly: written without a Swift toolchain; CI's results are in the PR.

## Test plan

1. `SnappetTests/RoutineFocusTests`, `SnappetTests/RoutineQuickEditTests`.
2. `SnappetUITests/WorkoutRoutineFocusUITests` (four tests).
3. By hand: a three-drill routine with 10 s holds and 10 s rests, start to finish in focus mode.
