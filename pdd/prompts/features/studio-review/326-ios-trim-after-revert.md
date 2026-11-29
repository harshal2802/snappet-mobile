# Prompt: A trim made on a baked video keeps its moment after "Revert to Original"

**File**: pdd/prompts/features/studio-review/326-ios-trim-after-revert.md
**Created**: 2026-11-29
**Project type**: Native iOS feature (Swift / SwiftUI): code lands in this repo.
**Chain**: `studio-review/PLAN.md`, a follow-up to prompt 305 (the bake's time map) and 319 (the
device pass that found it). Built on `studio-v2` (92f1e545, after #505).
**Context**: `pdd/context/project.md`, `pdd/context/conventions.md`, `pdd/context/decisions.md`

## Goal

On the phone (prompt 319, item 10): a 40 s clip had 10 s trimmed off its start and was saved to
the original. The baked video starts at second 10 of the recording. A start trim was then made on
the baked video. After "Revert to Original" in Photos the app noticed ("This clip was reverted in
Photos. Check it and save again.", prompt 305 → `backToRecording`), and the restored video was 40 s
again, but the clip kept its trim as a number: seconds of a video that started 10 s later. The kept
range now pointed at other seconds of the recording, and the HR tile with it.

When a revert is found, the clip's trim must move onto the restored video so it covers the same
moments of the recording.

## Context the implementer needs

- `BakedTimeMap` (rendition time → source time), `ClipCaptureClock`, `ClipBakePlan.revertFinding`
  (`nothingToRevert` / `backToReplaced(map)` / `backToRecording`).
- `StudioEditorViewModel.reconcile(_:)` applies a finding: for `backToRecording` it clears
  `isBaked` and the map, for `backToReplaced` it puts the replaced video's map back, and in both it
  sets the recorded length to the asset's. Then it clears the clips' `baked` records
  (`clearingBakeRecords`) as an undo barrier. The clips' trims were not touched.
- After a bake the clip is neutral (`neutralizedClips`: trim 0, to the end, speed 1). Any trim on
  it afterwards is in seconds of the baked video.
- Clip-bound items: only climb tags have a `clipID`, and their window comes from the clip's slot.
  Text, stickers and picture-in-picture store output times that no trim changes (prompt 297). The
  HR window's lead and tail are seconds before and after the kept footage, not positions.

## Decided behaviour

One edge of the kept range at a time (`ClipBakePlan.trimAfterRevert`):

- **An edge the user trimmed** (a start after the baked video's first frame, an end before its last)
  stays at the same moment of the recording. It is read through the bake's map and found again in
  the restored video (`BakedTimeMap.renditionTime(sourceTime:asEnd:)`; for `backToRecording` the
  restored video is the recording itself, for `backToReplaced` the replaced video's map). The
  phone's case: 5 s on a video baked from second 10 → 15 s into the recording.
- **An edge at the baked video's start or end** goes to the restored video's start or end. The
  revert is how the user undoes the bake, so what the bake cut comes back. A clip never trimmed
  after its bake keeps the whole restored video, as before this prompt (and as prompt 305's test
  of an untouched baked clip expects).
- **Speed and cuts.** The bake's speed is not kept: the two edges keep their moments and the clip
  plays them at the restored video's rate (2…10 of a 2× bake → 4…20). Footage the bake left out
  between the two edges is inside the range again. Both are the bake, undone. The clip's own
  speed (set after the bake) stays.
- **Cleared, with a note.** An edge whose moment the restored video does not hold (cut from a
  replaced video, or past the end of a restored video that is shorter than recorded), or two edges
  that end up less than 0.1 s apart: the trim is cleared (the whole video) and the user is told.
  With a render waiting for the check, the stop message says it ("This clip was reverted in
  Photos. Its trim was made on the saved video and could not be kept, so the whole clip is back.
  Check it and save again."); otherwise a "Reverted in Photos" alert does.
- **Not changed:** overlays' stored times, transitions, the HR window, the clip's speed. With the
  kept range at the restored video's rate and nothing cut inside it (the common case: a start trim
  bake) the clip's length and slot are the same, so every overlay is over the same moment.
- Like clearing the `baked` records, moving the trims is part of the revert's undo barrier.
- A row with no map (a "Save to original" that changed no timing, or one from before prompt 305) is
  left alone: its trims already name the restored video's seconds.

Recorded in `decisions.md` (2026-11-29).

## Output

- `BakedTimeMap.renditionTime(sourceTime:asEnd:)`: source time → rendition time, `nil` for a
  moment the rendition left out; a start at a join belongs to the part after it, an end to the
  part before.
- `ClipBakePlan.RevertedTrim` (`whole` / `kept` / `cleared`, `needsNote`), `trimAfterRevert`,
  `RevertedRow`, `revertingTrims(_:rows:)` (the project with the reverted videos' parts retrimmed,
  and the clips that need the note).
- `StudioEditorViewModel.reconcile`: records each reverted row's map and length BEFORE changing the
  row, then applies `revertingTrims` before `clearingBakeRecords`, in the same undo barrier; sends
  `.revertMovedTrim` when a trim was cleared. `dismissRevertNote()`.
- `StudioEditorState`: `revertMovedTrim`, `showsRevertNote`, events `.revertMovedTrim` /
  `.revertNoteDismissed`; `checkFoundRevert` uses `revertedInPhotosMovedTrimMessage` when set.
- `StudioEditorView`: the "Reverted in Photos" alert.
- DEBUG: seed clip D in `StudioHRTimingSeed` (offset 30, the generated 10 s video baked with its
  first 4 s cut), `StudioHRTimingDebug.simulateRevert` / `simulatedRevert(of:)` (the probe says "no
  edited video" for a seeded clip the test reverted) and `StudioHRTimingRevertControl`
  (`studioDebug.simulateRevert`, simulator seed only, then runs the check).

## Acceptance criteria

- [x] After a revert, a start trim made on a start-trimmed baked video is the same second of the
  recording; the HR tile at the start reads the same bpm (unit test of the view model, simulator UI
  test, device item 10).
- [x] An untrimmed baked clip gets the whole restored video (prompt 305's test unchanged).
- [x] 2× bake, joined parts, edges on a join, edges at and past the ends, a replaced video, a
  moment the replaced video cut: pure tests.
- [x] Overlays, transitions, the HR window and the clip's speed are not changed.
- [x] A cleared trim tells the user, in the stop message or a note.

## Test plan

1. `SnappetTests/ClipRevertTrimTests` (pure): the phone's case, untrimmed clips, 2× and slow
   motion, joined parts and edges on the join, split parts that still meet, edges at/past the
   ends and unknown lengths, back to a replaced video, a moment the replaced video cut, source →
   rendition time, and the project (only the reverted video's clips and only their trims change;
   slots unchanged; the frame under a text that starts before the clip and ends inside it is the
   same moment).
2. `BakedClipHRTimeTests.testATrimMadeOnTheBakedVideoKeepsItsMomentAfterARevert` (view model):
   bake a 10 s start trim, trim 5 s on the baked video, tile reads bpm 125; reopen after the revert:
   trim 15, tile 125, no note; with a restored video of 12 s the trim is cleared and the note shows.
   `testABakeAsksPhotosBeforeItComposesTheRowsMap` now expects the 5 s trim to become 25 s.
3. `StudioEditorStateTests.testARevertThatClearedATrimSaysSo`; `StudioHRTimingSeedTests` for clip D.
4. `StudioHRTimingUITests.testATrimOnABakedClipKeepsItsMomentAfterARevert` (simulator): open D,
   tile on, trim about 2 s, read the tile at the start, tap the revert stand-in; the row is not
   baked, the trim is 4 s later, no alert, the tile at the start reads the same bpm. The existing
   test counts three baked rows now (B, C, D).
5. Device, opt-in: `StudioPhotosDeviceUITests` step 3 (item 10) now trims about 5 s on the baked
   video before the revert, reads the tile, and after the revert is noticed checks the trim
   (`trim + trimOnBaked`) and that the tile at the start reads the same bpm. Not run here (no phone
   run in this job); the next phone run checks it.

## Open

- A render tapped while an earlier check that has already asked Photos is still running waits for
  that check and then runs a new one, which finds nothing: the render then goes on with the moved
  trim before the user has seen it (the note shows during the render). The same was already true
  of the cleared `baked` records.
- When Photos does not give the restored video's length, an end trimmed on the baked video keeps
  the moment it found, and an end at the edge stays "to the end"; nothing is clamped to a length.

## Results (2026-11-29, simulator iPhone 17 Pro, iOS 26.5)

- Full `SnappetTests`: 3833 tests, all pass except the two view-model tests of this prompt on the
  first run (the row's read length in the test fixture is the 1 s stand-in render; the baked
  length is now the longer of the read and the planned length). After that fix the five affected
  classes (BakedClipHRTimeTests, ClipRevertTrimTests, StudioHRTimingSeedTests,
  StudioEditorStateTests, ClipBakePlanTests): 115 tests, 0 failures.
- UI: StudioHRTimingUITests (2, incl. the new revert test: trim 2.0 on the baked video → 6.0 on
  the recording, same start bpm), LiveWorkoutStudioWalkthroughTests, StudioSelfCheckUITests: 4
  tests, 0 failures. `scripts/ci-ui-shard.py --check` ok (no new class).
- Device compile (generic iOS, fresh derived data): TEST BUILD SUCCEEDED. No phone run.
