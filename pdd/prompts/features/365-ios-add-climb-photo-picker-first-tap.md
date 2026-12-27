# Prompt: Add a climb opens the photo picker on the first tap

**File**: pdd/prompts/features/365-ios-add-climb-photo-picker-first-tap.md
**Created**: 2026-12-26
**Project type**: Native iOS bug fix (Swift / SwiftUI) — code lands in this repo.
**Chain**: follow-up to quick-session prompt 81 (Add a climb: re-log · setter · photos)
**Source**: the owner's report of 2026-12-26: "When I clicked add photo on add new climb page. It flickers and
I need to end up clicking it again"
**Context**: `pdd/context/project.md`, `pdd/context/conventions.md`, `pdd/context/decisions.md`

(Numbered 365 because 342–346, 350 and 360 are taken on branches that are not on `main` yet.)

## Goal

In the Add-a-climb sheet (Quick Session → Climbing, and the Library's ＋ → Climb), **Attach photos** opens the
Photos picker on the first tap and the picker stays open. Today the first tap makes the picker flash and go
away; the second tap opens it.

## Context the implementer needs

- `AddClimbSheet.photosSection` is a `Section` of the sheet's `Form`. The picker's
  `.sheet(isPresented: $showingPhotoPicker)` was attached to that `Section`.
- Likely why (not shown): a modifier on a `Section` goes to the section's parts, which a form builds lazily, so
  more than one of them tried to present the picker on the same flag.
- XCUITest cannot drive the system Photos picker (it runs outside the app), and a UI leg on CI has no Photos
  access, so the tap would first raise the system's access dialog.
- The same file is on `main` and on every open branch (`feat/routine-play-upgrades`,
  `feat/racket-drill-diagrams`, `fix/racket-recording-lag-one-video`), so every build has the bug.

## Approach

1. **Reproduce first.** A stand-in for the picker, `ClimbPhotoPickerStub`, under `-uiTestClimbPhotoStub` on the
   in-memory test store only (the `-uiTestKilterScanSample` pattern). It is presented by the SAME `.sheet` as
   the real picker and shows how many times it has appeared in this launch, so a test can tell "opened once and
   stayed" from "opened, closed, opened again". With the stand-in the sheet asks for no Photos access.
2. UI tests in `PreviousClimbSetterPhotosTests` tap the attach control ONCE and check the picker is up, still up
   three seconds later, and has appeared exactly once: for the first photo, for "Attach more photos" (a second
   row in the section), and straight after typing with the keyboard up. They also check that closing the picker
   leaves the form as it was. Run them on the unfixed sheet and see them fail.
3. **Fix:** present the picker from the sheet's root (`NavigationStack`), not from the `Section`. Nothing else
   about the picker, the access request or what is done with the picks changes.

## Output

- `ios/App/Snappet/Features/WorkoutTracker/AddClimbSheet.swift`
- `ios/App/SnappetUITests/PreviousClimbSetterPhotosTests.swift`
- `ios/App/SnappetTests/AddClimbPhotoPickerStubTests.swift`
- `docs/knowledge-graph/data.js` (the sheet's entry), `pdd/context/decisions.md`

## Acceptance criteria

- [ ] One tap on Attach photos opens the picker and it stays open, with no photo yet and with photos in the strip.
- [ ] The same straight after typing a name or setter.
- [ ] Closing the picker (pick or Cancel) leaves the grade, the typed text and the photos already picked.
- [ ] The stand-in cannot show on the real store (unit-tested).
- [ ] The one-tap tests fail on the unfixed sheet and pass on the fixed one.

## Constraints

- No change to the form's layout, to Photos access, or to how picked photos are filed on the climb.
- Type-check and simulator ≠ a phone: the real Photos picker on a phone is on the phone list below.

## Tests

Results are in `pdd/context/decisions.md` (2026-12-26, prompt 365).

## Phone list (not run here)

1. Quick Session → Climbing → scroll to Photos → tap **Attach photos** once: the Photos picker opens and stays.
2. Pick a photo: it shows in the strip. Tap **Attach more photos** once: the picker opens again.
3. Library → ＋ → Climb → **Attach photos** once: the picker opens the same way. (On this path the picked photos
   are not kept when the climb is added: an older gap, noted in decisions.md, not part of this prompt.)
