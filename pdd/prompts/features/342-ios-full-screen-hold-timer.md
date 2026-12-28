# Prompt: A full-screen timer for timed sets, with pause and a spoken "Time's up" (prompt 342)

**File**: pdd/prompts/features/342-ios-full-screen-hold-timer.md
**Created**: 2026-12-22
**Project type**: Native iOS feature (Swift / SwiftUI) — code lands in this repo.
**Chain**: the owner's routine-play asks of 2026-12-20/21 (voice notes during timed table tennis ball-bounce
drills), part 1 of 4 on `feat/routine-play-upgrades` (342 timer → 343 focus mode and quick edit → 344
progression → 345 session feedback).
**Context**: `pdd/context/project.md`, `pdd/context/conventions.md`, `pdd/context/decisions.md`
**Schema**: `pdd/context/snappet-core-schema.md` (one additive Optional on `SessionExercise`; no new raw value)

## Goal

Three asks about the timer a simple timed set runs on (a plank, a ball-bounce drill, a free hold):

1. **When the timer finishes, say so out loud**, as a voice line like "Time's up. Next up, <next drill's
   name>", not a beep. Both hands are busy in a drill; the phone is on the floor.
2. **Show the timer full screen with a better visualization**, not the half-height pop-up.
3. **A pause button** (today the timer only starts and stops).

## Context the implementer needs

- A simple timed exercise (`TimedExerciseSpec.Mode` `.openCountUp` / `.maxHang` / `.countDown`, and the dance /
  other open efforts) logs a set from `FreeformPlayerView.timedHero` → "Add set" → `LogSetSheet`, a sheet at the
  `.medium` detent holding `StopwatchView` (Start / Stop, then Add). That sheet is the "half-screen pop-up".
- Structured protocols (repeaters / tabata / EMOM) already run full screen in `StructuredTimedRunner`, with
  Pause, and tones for cues. They are not touched here.
- `StopwatchViewModel` already folds a stopped run into `accumulated` and resumes on `start()`: pause exists in
  the clock, only no screen offers it.
- A routine block's hold target typed in the routine editor is `RoutineExercise.targetDurationSec`.
  `RoutineSessionBuilder` did not carry it into the session, so a block with an open count-up spec and
  "Hold 30" counted up.
- Seven UI test classes drive `freeform.addSet` → the log sheet. They must keep passing unchanged.

## Approach

- **Pure** `HoldTimer.swift`: the phase (ready / running / paused / finished), which exercises use the hold
  timer, the count-down target (the block's own target, else the spec's `workSec`, else none), what a set logs,
  the ring fraction and the digits.
- **Pure** `TimerCue.swift`: what is next after a logged set (more sets of this drill / the next unfinished
  drill / nothing left / unknown for a drill with no plan) and the lines for it.
- `Services/SpokenCueService.swift`: `AVSpeechSynthesizer`, owned by `AppModel`. `.playback` + `.voicePrompt` +
  `.duckOthers` for the length of a line, then released.
- `HoldTimerCover.swift`: `HoldTimerPanel` (a 280 pt ring, the time inside it, Start → Pause / Resume · Stop &
  log) and `HoldTimerCover` (name, "Set 2 of 3", the panel, "Next up: …", Close).
- `FreeformPlayerView`: the timed hero's main button for a simple timed exercise is **Start timer**
  (`freeform.startTimer`) → the cover. **Add set** (`freeform.addSet`) stays, as an outline button, and still
  opens the log sheet (Timer | Manual) for typing a time by hand. The cover is attached in `body`, outside
  `loggingContent`'s long modifier chain.
- `SessionExercise.targetDurationSec` (additive Optional), set by `RoutineSessionBuilder` for a timed block.
- Workout Settings → Timers → "Speak when a timer ends" (`workout.spokenTimerCues`, on by default).

### Decisions

- **A count-down that runs out ends the set by itself**: it logs exactly the target, speaks, and closes. The
  cue says what is next, so the set has to be over when it is said. Stop & log before zero logs the time held.
- **The cue is spoken only when a count-down ran out**, not on Stop & log (the person is at the phone then).
- **The voice plays over the silent switch and ducks music.** It is a setting, on by default.
- **The half-height sheet is kept** as the manual path rather than removed: seven UI test classes and the
  Manual entry depend on it, and the ask was about where the timer runs, not about typing a time.

## Output

- `ios/App/Snappet/Features/WorkoutTracker/HoldTimer.swift`, `TimerCue.swift`, `HoldTimerCover.swift`
- `ios/App/Snappet/Services/SpokenCueService.swift`
- Changes: `FreeformPlayerView.swift`, `WorkoutModels.swift`, `RoutineSessionBuilder.swift`,
  `WorkoutSettingsView.swift`, `Core/AppModel.swift`
- Unit: `SnappetTests/HoldTimerTests.swift`, `SnappetTests/TimerCueTests.swift`
- UI: `SnappetUITests/WorkoutRoutineFocusUITests.swift` (added with prompt 343; its timer test is this prompt's)
- `docs/knowledge-graph/data.js`, `pdd/context/decisions.md`, `pdd/context/project.md`

## Acceptance criteria

- [ ] A simple timed exercise's page shows **Start timer**; it opens a full-screen timer with a ring.
- [ ] Start, then **Pause** freezes the time; **Resume** continues from it; **Stop & log** logs the time held.
- [ ] A count-down reaching zero logs the target as the set and closes; with the setting on, a voice says
      "Time's up. Next up, …" (the next set of this drill, the next drill, or that it was the last one).
- [ ] A routine block with "Hold 30" counts down from 30 even when its spec is an open count-up.
- [ ] "Add set" still opens the log sheet; the existing timed-set UI tests pass unchanged.
- [ ] Pure rules are covered by `HoldTimerTests` and `TimerCueTests`.
- [ ] `decisions.md` updated; knowledge graph updated.

## Constraints

- On-device only. No new permission (speech synthesis needs none).
- State verification honestly: this was written on a Linux machine with no Swift toolchain. What CI built and
  ran is in the PR; the voice itself needs ears (simulator or phone).

## Test plan

1. `SnappetTests/HoldTimerTests`, `SnappetTests/TimerCueTests` (CI unit leg).
2. `WorkoutRoutineFocusUITests.testFullScreenTimerPausesResumesAndLogs` (CI workout legs).
3. By ear on the simulator or a phone: a 10 s hold in a two-drill routine says "Time's up. Next up, set 2 of 2",
   then "…Next up, <second drill>", then "…That was the last one."
