# Prompt: Household's join scanner offers Choose from Photos

**File**: pdd/prompts/features/household/340-ios-household-join-choose-from-photos.md
**Created**: 2026-12-14
**Project type**: Native iOS feature (Swift / SwiftUI) — code lands in this repo.
**Chain**: follow-up to household prompt 02 (invite and join), prompt 201 (Choose from Photos under every
scanner) and prompt 339 (which noted this scanner as the one without it)
**Context**: `pdd/context/project.md`, `pdd/context/conventions.md`, `pdd/context/decisions.md`
(2026-12-14 prompt 339)

## Goal

Household → Join a household → "Scan an invite code" offers **Choose from Photos** under the camera, as the
routine, Festival and Kilter scanners do: a screenshot or photo of an invite code reaches the same
"Join <household>?" question as a camera scan. Asked for by the owner on 2026-12-14.

## Context the implementer needs

- `HouseholdJoinSheet` (`HouseholdJoinFlow.swift`) presents the scanner as its own sheet over the join sheet. A
  scan sets `invite` and closes the scanner; the join sheet then shows its confirm step. That is a change of
  the join sheet's content, not a second presentation, so the rule of prompt 335 (present only in `onDismiss`)
  does not apply here.
- `PhotoCodePickerRow` (`Core/SnappetScannerView.swift`) is the shared row: its own kind → `onFound`; another
  kind of Snappet code → `SnappetLinkHandoff` (closes the sheet it is in, opens the link 650 ms later); else an
  inline reason.
- An invite expires five minutes after it is made and works once. A screenshot of one is useful only inside
  that time; the join step already names an expired or used invite.

## Approach

1. Move the scanner sheet's content into its own view, `HouseholdInviteScanView` (the shape of
   `KilterScannerView`): the camera, then `PhotoCodePickerRow(idPrefix: "household.join.scanner", …)` with the
   same decoder and the same `onScan`. Its `dismiss` is the scanner sheet's own.
2. The canned-scan seam of prompt 339 moves with it, and gains a second button, "Other"
   (`household.join.scan.other`), which hands on a routine code exactly as the scanner does. It answers what
   prompt 339 left open: what is on screen after another kind of code is read in a sheet over a sheet.
3. No change to the join question, to joining, or to the invite.

## Output

- `ios/App/Snappet/Features/Household/HouseholdJoinFlow.swift`
- `ios/App/SnappetUITests/HouseholdUITests.swift`, `ios/App/SnappetTests/KilterHouseholdQRTests.swift`
- `docs/knowledge-graph/data.js` (the join sheet's entry and a link to `QRImageDecoder`)
- `pdd/context/decisions.md`

## Acceptance criteria

- [ ] The join scanner shows "Choose from Photos" (`household.join.scanner.photos`) under the camera.
- [ ] A canned invite still closes the scanner and shows "Join Sample House?".
- [ ] Another kind of Snappet code read there opens where it belongs (a routine: the import preview), with the
      join sheet gone and nothing covering the preview.
- [ ] The Sample / Other buttons cannot show on the real store.

## Constraints

- The decoder, the pick rule and the picture reader are the shared ones; nothing new is written for Household.
- QR import is checked in this change (the 2026-12-13 rule): the read-back tests of prompt 339 and the Kilter
  and Household UI suites.

## Tests (simulator, 2026-12-14)

One run: `KilterHouseholdQRTests` 7 tests, `HouseholdUITests` 8, `KilterUITests` 6 — 0 failures.
`testTheJoinScannerOffersPhotosAndHandsOnAnotherKindOfCode` is new; it passed on its first run, so the hand-off
needed no fix: the join sheet goes away when the link opens its own module.

## Not verified

- Picking a real picture in the system photo picker on this screen (no UI test picks from Photos on the
  simulator; the row's code is the shared one, exercised on a phone in the third tour at stop 4 for routines).
- A real camera on an invite's code.

## Phone test list

1. Phone A: Household → Household → Invite someone; take a screenshot of the code. Send it to phone B within
   five minutes. Phone B: Join a household → Scan an invite code → Choose from Photos → that screenshot:
   "Join <household>?" shows.
2. One phone only: the same with your own invite's screenshot ends on the same question; tap Cancel.
3. In that scanner, choose a screenshot of a routine's code: the routine's import preview opens and Household's
   join sheet is gone.
