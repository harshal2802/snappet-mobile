# Prompt: A note after each session, said out loud, kept per routine (prompt 345)

**File**: pdd/prompts/features/345-ios-session-feedback-by-voice.md
**Created**: 2026-12-22
**Project type**: Native iOS feature (Swift / SwiftUI) — code lands in this repo.
**Chain**: the owner's routine-play asks of 2026-12-20/21, part 4 of 4 on `feat/routine-play-upgrades` (after
342 timer, 343 focus mode, 344 progressive sets).
**Context**: `pdd/context/project.md`, `pdd/context/conventions.md`, `pdd/context/decisions.md`
**Schema**: one additive Optional column, `WorkoutSession.feedbackText`, mirrored in the backup row.

## Goal

The owner's words (2026-12-20, called a to-do for later; asked for with the rest on 2026-12-21): end-of-session
feedback after each workout/routine, **recorded by voice and turned into text**, **kept per routine over
time**, **shareable with the AI later**.

## Context the implementer needs

- The finish screen is `FreeformDoneSummaryView` (`@Bindable var session`); Done saves, Discard deletes.
- A session knows its routine by `routineID` (and `routineName`). There is no note field on a session.
- A new column on a backed-up `@Model` needs an Optional mirror in its `SnappetBackup` row and a
  restored-model assertion (the prompt-07 rule).
- The app has never used speech recognition. Its promise is that nothing leaves the device.
- Swift 6: the recognizer's and the microphone tap's callbacks run on their own queues, so the closures must be
  made outside the main actor.

## Approach

- `WorkoutSession.feedbackText: String?` + `SnappetBackup.WorkoutSessionRow.feedbackText`.
- **Pure** `SessionFeedback.swift`: `cleaned` (trim, cut at 4000, nil when empty), `appended(base:dictated:)`
  (a dictated take follows what is already written), `entries(routineID:routineName:sessions:)` (a routine's
  notes, newest first; a session with no routine id belongs by name), `exportText` (heading, then each note
  under `yyyy-MM-dd · N min · N sets`).
- `Services/SpeechDictation.swift`: `SpeechDictation` (`@MainActor @Observable`: `state`, `heard`, `start()`,
  `stop()`) over `DictationPipeline` (not on the main actor: `SFSpeechRecognizer` + `AVAudioEngine`).
  **On-device recognition only** (`requiresOnDeviceRecognition`); where the device or language has none it
  reports itself unavailable and the note is typed. No audio is kept. The audio session is put back as it was.
- `SessionFeedbackCard` on the finish screen: "How did it go?", a text field, a **Record / Stop** button, a
  status line. The text is the note; the host stores it on the session as it changes.
- `RoutineDetailView`: a **Session notes** section (date + text, newest first) with a **Share** link that
  shares `exportText` as plain text (paste it into an AI assistant, Notes, a message).
- `SessionDetailView`: the note, read-only ("Your note").
- `Info.plist`: `NSSpeechRecognitionUsageDescription`; the microphone string now also names dictation.

### Decisions

- **The note is one text per session**, not a list of takes and not an audio file. The owner asked for voice
  turned into text; keeping audio would be a new kind of stored data nobody asked for.
- **On the device or not at all.** No server recognition, even where the device has no on-device model.
- **Sharing is the system share sheet with plain text.** The app does not send the notes to an AI itself.
- **Every session gets the card** (a Quick Session too); the per-routine list shows only routine sessions.
- **The note is written on the finish screen only**, for now; the session's detail shows it read-only.

## Output

- `ios/App/Snappet/Features/WorkoutTracker/SessionFeedback.swift`, `SessionFeedbackCard.swift`
- `ios/App/Snappet/Services/SpeechDictation.swift`
- Changes: `WorkoutModels.swift`, `Core/SnappetBackup.swift`, `FreeformDoneSummaryView.swift`,
  `RoutineDetailView.swift`, `SessionDetailView.swift`, `Resources/Info.plist`
- Unit: `SnappetTests/SessionFeedbackTests.swift`, a restore test in `SnappetBackupTests.swift`
- UI: `SnappetUITests/WorkoutSessionFeedbackUITests.swift` (a typed note; dictation is not driven)
- `docs/knowledge-graph/data.js`, `pdd/context/decisions.md`, `pdd/context/project.md`

## Acceptance criteria

- [ ] The finish screen shows "How did it go?" with a text field and a Record button.
- [ ] A typed note is on the session after Done and on the session's detail.
- [ ] Record asks for Speech Recognition and Microphone once, then the words appear in the field while the
      person talks; Stop ends the take; a second take is added after the first.
- [ ] Where on-device dictation isn't available the card says so and typing still works.
- [ ] A routine's page lists the notes of its sessions, newest first, and Share gives them as plain text.
- [ ] A backup made before this change still restores; a note survives a backup and restore.

## Constraints

- On-device only. No audio stored. Additive Optional only.
- State verification honestly: written without a Swift toolchain, and CI has no microphone, so **dictation
  itself is device-pending** until it is tried on a phone.

## Test plan

1. `SnappetTests/SessionFeedbackTests`, `SnappetBackupTests.testSessionFeedbackSurvivesRestore`.
2. `SnappetUITests/WorkoutSessionFeedbackUITests`.
3. On an iPhone: finish a routine, tap Record, talk, Stop, Done; open the routine → Session notes → Share.
