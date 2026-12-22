# Prompt: Drill diagrams — the pattern on the table, random counts, short / long

**File**: pdd/prompts/features/racket-sports/360-ios-racket-drill-diagrams.md
**Created**: 2026-12-22
**Project type**: Native iOS feature (Swift / SwiftUI) — code lands in this repo.
**Chain**: racket sports (203, 250) → drill visuals
**Source**: user request by voice, 2026-12-21 and 2026-12-22; design mockup "Snappet drill diagrams: add and play"
**Context**: `pdd/context/project.md`, `pdd/context/conventions.md`, `pdd/context/decisions.md`

## Goal

A table tennis drill is a pattern: where the ball lands, shot by shot, and where the player stands. Today a drill
carries a pattern chip and a From / To zone pair, which cannot show Falkenberg or an irregular drill. This prompt
adds a diagram of the table from above that the user draws by tapping, that standard drills ship with, and that plays
full screen one shot at a time. It also covers two things the user asked for after seeing the mockup: random drills
("a maximum of 2 shots on each side, so it could be 0, 1, 2, and alternate between backhand and forehand") and ball
length (short or long). The user's bar for the screens: friendly, and not cluttered. One accent colour, one action
per screen, a lot of empty space.

## Context the implementer needs

- Drill details is `RacketSetupSheet.customizeStep` in `Features/WorkoutTracker/RacketViews.swift`; its Pattern
  section holds the pattern chips and `RacketCourtZones` (From / To on a 6 × 3 grid).
- `RacketDrillViews.swift` is being changed by the camera fix (prompt 350) and the routine player by prompts
  342–345. Keep out of both: new files, and one small hook in `RacketViews.swift`.
- Drills have no row of their own (a drill is a name plus the session's `SessionExercise`), so there is no natural
  SwiftData home for a diagram yet.
- The app's timers already use `AudioServicesPlaySystemSound` tones and `Haptics`.

## Approach

- Pure `RacketDrillDiagram.swift` (Foundation only): `RacketDiagramPoint` (0…1 across, 0…1 from the far end line to
  the player's), `RacketDiagramSpot` (point, stroke, `RacketDiagramCount` = exactly N or 0 to N, short-or-long),
  `RacketDrillDiagram` (spots in order + footwork points; add / undo rules; short / long from the tap's depth;
  `cycle(using:)` = one pass with every random pick made now), `RacketDiagramRun` (one shot per beat; the caption is
  the player's own stroke), `RacketDrillDiagramLibrary` (Falkenberg; backhand, forehand; random up to 2 each side)
  and `RacketDrillDiagramStore` (UserDefaults, per sport and drill name).
- `RacketDrillDiagramViews.swift`: one `Canvas` painter (`RacketDiagramPainter`) for the table, arrows (each a few
  points to the side of its line so a return does not cover the ball that came in), dots (solid = long, small hollow
  = short), shaded blocks with a badge for counted spots, a curved two-headed arrow between two counted blocks, and
  the footwork rings and dashed line. `RacketDrillDiagramRow`, `RacketDrillDiagramEditor`,
  `RacketDrillDiagramPlayer`.
- Editor: tap = next landing spot; the newest arrow draws itself and the dot pops, with a light haptic; under the
  table one thing at a time (hint → stroke chips and, for a ball to the player's side, − count + · Random · Short or
  long → a one-line caption); swipe left on the table = undo, no button; Ball / Footwork switch; Start from a
  standard drill while empty.
- Player: full screen, pattern faded, the shot in flight bright with the ball travelling along it, a tone and a haptic
  per shot, the player's marker gliding between footwork points, the player's stroke as the one caption; tap anywhere
  to start or pause; seconds per shot cycles through five values. Reduce Motion: no travel, no glide.
- Table tennis only. Random placement is not part of this prompt.

## Output

- `ios/App/Snappet/Features/WorkoutTracker/RacketDrillDiagram.swift` (new)
- `ios/App/Snappet/Features/WorkoutTracker/RacketDrillDiagramViews.swift` (new)
- `ios/App/Snappet/Features/WorkoutTracker/RacketViews.swift` (the row in Pattern)
- `ios/App/SnappetTests/RacketDrillDiagramTests.swift` (new)
- `ios/App/SnappetUITests/RacketDrillUITests.swift` (`testShotDiagramPlaysAndEdits`)
- `docs/knowledge-graph/data.js`, `pdd/context/decisions.md`, `pdd/context/project.md`

## Acceptance criteria

- [ ] Drill details for a table tennis drill shows a Shot diagram row; Falkenberg footwork and Forehand–backhand
      switch show their standard diagram; other drills offer Draw.
- [ ] In the editor a tap adds one shot, a swipe left on the table removes the last one, a stroke chip names the
      shot, and a ball to the player's side can be set to ×N or 0 to N and to Short or long. Done saves for that
      drill; Cancel changes nothing; saving an empty diagram brings the standard one back.
- [ ] A tap near the net draws a small hollow dot (short), near the end line a solid dot (long).
- [ ] Play runs one shot per beat with a tone; a "0 to 2" spot gets 0, 1 or 2 balls per pass, picked live; the
      pattern never stalls on an all-zero pass.
- [ ] `RacketDrillDiagramTests` pass; existing accessibility ids and UI tests unchanged.
- [ ] App changes type-check against the iOS 18 SDK (Swift 6, 0 warnings). No `HighlightEngine` change.
- [ ] `decisions.md` updated.

## Constraints

- On-device only. No SwiftData change. No edits to `RacketDrillViews.swift` or the routine player.
- One accent colour (`SnappetColor.brand`), the design-system type styles, 44 pt touch targets.
- State verification honestly: this was written without a build; say what ran and what did not.

## Test plan

1. `xcodebuild test` for `SnappetTests` (the new unit tests) and `RacketDrillUITests/testShotDiagramPlaysAndEdits`.
2. On a phone: Quick Start → Racket → Table tennis → Drill → Footwork → Falkenberg footwork → any setup row →
   Pattern → Shot diagram. Play it; Edit it (tap, chips, count, Random, Short or long, swipe left); draw one from
   empty on another drill; check sound with the ring switch on.
