# Prompt: Record while timing: the camera runs the set's timer and stops at zero (prompt 350)

**File**: pdd/prompts/features/350-ios-record-while-timing.md
**Created**: 2026-12-25
**Project type**: Native iOS feature (Swift / SwiftUI): code lands in this repo.
**Chain**: after 347–349 on `feat/routine-play-upgrades`. Asked for during the phone check of 348.
**Context**: `pdd/context/project.md`, `pdd/context/conventions.md`, `pdd/context/decisions.md`
**Schema**: none (one `UserDefaults` key; one optional field in the stored camera settings).

## Goal

Prompt 348 put Record in focus mode but kept it apart from the timer: with a run on the inline timer it said
"Stop it first". The owner asked why, and then (2026-12-25): "i like record while timing and stop once timer is
off. but what happens when timer is count up? also is there a way we can make it configurable?", and to the
proposal below, "yes build it this way".

On a timed drill, **Record a set** times the set on the camera:

- **Count-down:** the count-down starts when the recording starts and shows over the preview. At zero the
  recording stops by itself, ONE set is logged with the clip, and the voice speaks after the recording has
  ended, so it is not in the video. Stopping early logs the seconds done, without the voice.
- **Count-up:** the time runs up with the recording; Stop & log (or the shutter) ends the set and logs the
  seconds on the clock with the clip. No voice.
- **Two plain switches:** the camera's tray has "Stop recording when the timer ends" (on); Workout Settings →
  Timers has "Record a set times it" (on).

## Context the implementer needs

- `SnappetCameraView` already has a hands-free delay before a recording (`settings.countdown`: "Recording
  starts in 3…"). `camera.recordingStartedAt` is set when the recording really starts, after that delay: the
  set's timer runs off it.
- The camera's "Stop & log" stops the clip, waits for the movie file, closes, and the host's `logAction` runs
  once the Photos save has landed (`RecordClipButton.runPendingLog`). `logRecordedEffort` then logs a set as
  long as the clip.
- The UI-test stand-in camera (`-uiTestFakeCamera`) sets `isRecording` and `recordingStartedAt` and records
  nothing, so the timer and the auto-stop can be driven on a simulator.
- `CameraSettings` is stored as JSON with synthesized `Codable`: a new non-optional field would make every
  remembered setting fail to decode and fall back to the defaults.
- The spoken cue takes the audio session as `.playback`. Doing that while the camera records would break the
  recording's sound.
- `HoldTimer.usesHoldTimer` / `targetSeconds(for:setIndex:)` / `loggedSeconds` / `speaksCue` are the inline
  timer's rules (prompt 342), ramp included (344).

## Approach

- `RecordedSetTimer` (new, pure): `enabledKey`; `Plan(targetSec:)`; `plan(for:enabled:)` (a hold-timer drill
  with the switch on; the target of the set about to be filmed); `digits`, `caption`; `reachedZero`;
  `stopsRecordingAtZero(plan:setting:)`; `result(elapsed:plan:)` → `Result(seconds, speakCue)`.
- `CameraContext.setTimer: RecordedSetTimer.Plan?`. `CameraSettings.stopAtZero: Bool?` (`nil` ⇒ on) with
  `stopsAtZero`.
- `SnappetCameraView`: the digits and a caption over the preview; `.task(id: recordingStartedAt)` sleeps to
  zero and calls `stopAndLog()` when the tray switch is on (off: a green frame for a moment and a green timer); with a set timer the shutter ends
  the set (as Stop & log) and the Stop & log button is always shown; `stopAndLog()` hands the reading up
  through `onTimedSet` before the clip lands; the tray row "Stop recording when the timer ends".
- `RecordClipButton.timedLogAction`: holds the reading and logs it, in place of `logAction`, once the clip has
  been saved.
- `FreeformPlayerView.recordButton` passes the plan and `logTimedRecording`, which files the queued clips to
  the exercise and logs through `logHold` (so the set claims the clip, the rest starts, focus moves on, and
  "Time's up" is said when `speakCue`).
- `WorkoutSettingsView`: "Record a set times it". `SnappetApp.init`: a UI-test launch clears the key.

### Decisions

- **One set per effort, logged when the recording ends**, never at zero with the camera still running. With
  "Stop recording when the timer ends" off the camera goes on past zero (a green frame, a green timer and "Time's up. Stop to log
  0:20" on screen), and stopping it logs the time recorded. Logging mid-recording would have needed a second way to
  tie the clip to a set already logged, and focus mode would have moved to the next drill under the camera.
- **No voice while the camera records.** With the tray switch on, the line is spoken once the recording has
  ended. With it off there is no voice at zero, only the green frame and the caption: the voice would need the
  audio session the recording is using. This differs from what was first told to the owner ("the voice will be
  in the video"); they are told.
- **Zero is shown, not felt** (phone check, 2026-12-28: "phone did not vibrate"). iOS silences haptics while an
  app records sound; allowing them would put the buzz in the clip. The owner chose the visual cue.
- **A camera left running past zero logs the whole time recorded** (phone check, 2026-12-28: "video recorded is
  20 sec but in history previous set shows 15 sec", then "fix"). The first version logged the target; a set
  shorter than its own clip read as wrong. Past zero the digits count up and the caption reads "Past 0:15. Stop
  to log the set". A recording that ends within a second of zero (the camera's own stop) still logs exactly the
  target.
- **The shutter ends a timed set.** While a set is being timed, stopping the recording IS ending the set; a
  clip stopped but not logged would leave the timer with nothing to time.
- **`stopAtZero` is optional in the stored settings** so the owner's remembered camera settings survive.
- **Record still waits while the inline timer has a run** (348): two timers for one set. Record is now the
  way to start a filmed, timed set.
- **After the review (2026-12-28):** no spoken cue while a camera is open, and focus mode neither ends a rest
  nor moves on while the record button is busy; a recording that ends without a file finishes a pending Stop &
  log; under half a second logs nothing; "Time's up" only for a set that ended at zero. See `decisions.md`.
- **After the review of those fixes (2026-12-28):** the record button is busy until its clip and set have landed,
  also under its own camera; leaving the drill meanwhile waits for them; a clip ended by a phone call can still
  be logged.

## Output

- `ios/App/Snappet/Features/WorkoutTracker/RecordedSetTimer.swift` (new)
- Change: `Camera/CameraSettings.swift`, `Camera/SnappetCameraView.swift`, `RecordClipButton.swift`,
  `FreeformPlayerView.swift`, `WorkoutSettingsView.swift`, `SnappetApp.swift`
- Unit: `SnappetTests/RecordedSetTimerTests.swift` (new)
- UI: `SnappetUITests/WorkoutRoutineFocusUITests.swift` (count-up logs one set; count-down stops at zero)
- `docs/knowledge-graph/data.js`, `pdd/context/decisions.md`, `pdd/context/project.md`,
  `docs/testing/routine-play-upgrades-checklist.md`

## Acceptance

- [ ] On a timed drill the camera shows the set's time: the target before recording, then counting.
- [ ] A count-down reaching zero stops the recording, closes the camera and logs one set at the target, with
      the clip on it; the voice speaks after.
- [ ] Stop & log (or the shutter) before zero logs the seconds done, with the clip, no voice.
- [ ] A count-up drill logs the seconds on the clock when stopped.
- [ ] "Stop recording when the timer ends" off: the camera records past zero; stopping logs the time recorded.
- [ ] "Record a set times it" off: Record is a plain clip, as before.
- [ ] A lift, a climb, a run and a racket drill are unchanged.
- [ ] Remembered camera settings from an earlier build still load.
- [ ] Phone: the clip is on the set, the voice is not in the video, and the recording's sound is intact.
