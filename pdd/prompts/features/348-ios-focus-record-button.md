# Prompt: Record a set without leaving focus mode (prompt 348)

**File**: pdd/prompts/features/348-ios-focus-record-button.md
**Created**: 2026-12-25
**Project type**: Native iOS feature (Swift / SwiftUI): code lands in this repo.
**Chain**: after 347 on `feat/routine-play-upgrades`. Second of three fixes from the owner's phone test.
**Context**: `pdd/context/project.md`, `pdd/context/conventions.md`, `pdd/context/decisions.md`
**Schema**: none.

## Goal

On the phone test the owner asked "why is record option missing?" and "what if i want to record a video
during focus mode", then agreed: "record button in focus mode itself is worth adding". Focus mode (prompt
343) left the record button out with the rail, dock, shelf and ledger; filming a set meant Normal view, record,
and the focus button back. Put the record button in focus mode.

## Context the implementer needs

- The pager's page has `RecordClipButton` ("Record a set / an attempt / a leg"). Its camera's "Stop & log"
  runs `logRecordedEffort`, which logs a set as long as the clip and lets the set claim the clip. Clips
  queue per exercise in `pageClips`.
- Focus mode's simple timed drill has an inline `HoldTimerPanel`. Its run logs a set at zero and speaks the
  cue. `HoldTimerControl.runSeconds` is non-nil while a run is on or paused. It is not observable.
- A racket drill's hero carries its own camera controls (`racketRecordingControl` on the pager).

## Approach

- `FreeformPlayerView.recordButton(_:idPrefix:blockedNotice:)`: the one builder of the record button, used by
  the pager's page (`freeform.page`) and by focus mode (`focus`). Same queue, same log path.
- `focusShell`'s hero is `focusHero(ex)` followed by that button when `RoutineFocus.showsRecord(for:)` (every
  discipline but racket). `.id` per drill, so a notice does not carry to the next drill.
- `RecordClipButton.blockedNotice: (() -> String?)?`, asked on each tap before the camera opens; a line from it
  is shown in the button's existing notice and the camera stays closed.
- `RoutineFocus.recordBlockedNotice(timerRunSeconds:)` (pure): "The timer is running. Stop it first: a
  recording times the set by itself." while the inline timer has a run; `nil` otherwise.

### Decisions

- **The pager's button, not a new one**: one way to film and log a set, in both shells.
- **It waits for the timer instead of stopping or discarding the run.** Both the timer and the camera log a
  set; with both going there would be two sets for one effort, and the cue would speak over the recording.
  Ending the run is the person's call, so the button says why it waits. Asked on tap because the timer's
  control is not observable; a tap that does nothing visible would be worse than a line of text.
- **No media shelf in focus mode.** The clip is on the set; Normal view and the session page show it.

## Output

- Change: `FreeformPlayerView.swift`, `RecordClipButton.swift`, `RoutineFocus.swift`,
  `RoutineFocusView.swift` (header comment)
- Unit: `SnappetTests/RoutineFocusTests.swift` (two tests)
- UI: `SnappetUITests/WorkoutRoutineFocusUITests.swift`
  (`testFocusModeOffersRecordAndHoldsItWhileTheTimerRuns`)
- `docs/knowledge-graph/data.js`, `pdd/context/decisions.md`, `pdd/context/project.md`,
  `docs/testing/routine-play-upgrades-checklist.md`

## Acceptance

- [ ] Focus mode shows **Record a set** under the drill (not on a racket drill).
- [ ] Record → film → **Stop & log set** logs one set with the clip, and focus moves on as after any set.
- [ ] With a run on the inline timer, Record shows the "timer is running" line and no camera.
- [ ] The pager's record button behaves as before.
- [ ] Phone: film a set in focus mode; the clip is on that set in Normal view and on the session's page.
