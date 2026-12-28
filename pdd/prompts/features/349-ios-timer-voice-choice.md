# Prompt: Choose the timer's voice and speed (prompt 349)

**File**: pdd/prompts/features/349-ios-timer-voice-choice.md
**Created**: 2026-12-25
**Project type**: Native iOS feature (Swift / SwiftUI): code lands in this repo.
**Chain**: after 348 on `feat/routine-play-upgrades`. Third of three fixes from the owner's phone test.
**Context**: `pdd/context/project.md`, `pdd/context/conventions.md`, `pdd/context/decisions.md`
**Schema**: none (two `UserDefaults` keys).

## Goal

After hearing the spoken cue on the phone the owner asked: "do you think we can have multiple options for this
voice and user can choose it later". The line is spoken with whatever `AVSpeechSynthesizer` picks, which is
the phone's compact default voice. Let the person choose the voice and how fast it speaks, and hear a sample.

## Context the implementer needs

- `SpokenCueService.say` builds a bare `AVSpeechUtterance`. `TimerCue` decides the words.
- `AVSpeechSynthesisVoice.speechVoices()` lists the voices on the phone, each with an identifier, a name
  (sometimes ending "(Enhanced)" / "(Premium)"), a language ("en-US") and a quality. Enhanced and Premium
  voices are downloads the person makes in the iPhone's Settings; an app cannot download them and cannot use
  the Siri voice. `voiceTraits` marks novelty and personal voices (iOS 17+; the app targets iOS 18).
- `AVSpeechSynthesisVoice(identifier:)` is `nil` for a voice that is not installed.
- Workout Settings → Timers has the one switch, "Speak when a timer ends" (`TimerCue.enabledKey`).
- A UI-test launch resets the workout preferences in `SnappetApp.init`.

## Approach

- `CueVoice` (new, pure, Foundation only):
  - keys `workout.spokenCue.voiceID` (empty ⇒ the phone's default) and `workout.spokenCue.speed`;
  - `Option` (id, name, language, quality) and `options(from:preferredLanguage:)`: the phone's language
    only, the most natural first, then the phone's region, then by name, one row per id;
  - `selection(saved:available:)`: the saved id while installed, else "System default" (the saved value stays);
  - `plainName` / `title`: "Ava · Premium · English (United States)";
  - `Speed` slower / normal / faster = 0.85 / 1 / 1.15 × the system rate, `rate(...)` clamped to the
    synthesizer's range;
  - `Choice.load(defaults)`, and `sampleLine` ("Time's up. Next up, Cat stretch.").
- `SpokenCueService`: `utterance(_:choice:)` sets the voice and the rate from `CueVoice.Choice.load()` as each
  line is spoken; `installedVoices()` maps the phone's voices to `Option`s without novelty and personal
  voices; `phoneLanguage`.
- `WorkoutSettingsView`, under the switch and only while it is on: **Voice** (a pushed list, "System default"
  first), **Speed**, **Play a sample**. The footer says where the more natural voices are downloaded. The
  voices are listed off the main actor when the screen opens.
- `SnappetApp.init`: a UI-test launch clears the two keys with the other workout preferences.

### Decisions

- **The phone's language only.** The lines are English text; a French voice would read them badly.
- **Three speeds, not a slider**, and a sample button to hear the choice.
- **A missing voice falls back silently** to the phone's default, in the service and in the picker.
- **Read at speak time**, not cached in the service: a change in Settings applies to the next line.

## Output

- `ios/App/Snappet/Features/WorkoutTracker/CueVoice.swift` (new)
- Change: `Services/SpokenCueService.swift`, `WorkoutSettingsView.swift`, `SnappetApp.swift`
- Unit: `SnappetTests/CueVoiceTests.swift` (new)
- `docs/knowledge-graph/data.js`, `pdd/context/decisions.md`, `pdd/context/project.md`,
  `docs/testing/routine-play-upgrades-checklist.md`

## Acceptance

- [ ] Workout Settings → Timers shows Voice, Speed and Play a sample while "Speak when a timer ends" is on.
- [ ] Voice lists the phone's voices for its language, the most natural first, with "System default" on top.
- [ ] Play a sample speaks "Time's up. Next up, Cat stretch." in the chosen voice at the chosen speed.
- [ ] The timer's line and the rest-over line use the same choice.
- [ ] Phone: by ear. No test listens to the speaker.
