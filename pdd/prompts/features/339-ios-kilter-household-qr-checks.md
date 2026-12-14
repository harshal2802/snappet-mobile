# Prompt: Kilter's and Household's codes are read back and scanned in tests

**File**: pdd/prompts/features/339-ios-kilter-household-qr-checks.md
**Created**: 2026-12-14
**Project type**: Native iOS tests (Swift / SwiftUI / XCTest) — code lands in this repo.
**Chain**: follow-up to prompts 335 (the scan hand-off), 337 (the code is a plain bitmap) and the 2026-12-13 rule
that anything touching scan / share checks QR import in the same change
**Context**: `pdd/context/project.md`, `pdd/context/conventions.md`, `pdd/context/decisions.md`
(2026-12-12 prompt 335, 2026-12-13 prompt 337)

## Report

Before `studio-v2` goes to `main` the owner asked that the Kilter and Household codes work as well. Prompts 335
and 337 changed what both rely on (Kilter's scan hand-off; the drawing of every code), and neither surface had a
test of its own code:

- **Kilter:** one unit test read a climb code back, as "another kind" in the routine scanner. Nothing ran the
  climb scanner's own path (scan → sheet closes → the climb opens, or the "not in your catalog" alert) without
  a camera; the third guided tour ran the alert branch once on a phone (prompt 336, stop 7).
- **Household:** the invite link's round trip was tested as text. Nothing drew the invite's code and read it
  back, and nothing ran the join sheet's scanner path (a scan inside a sheet over a sheet).

## Goal

Tests that fail if either code stops reading back, stops parsing in its own scanner, stops routing from the
phone's Camera, or stops opening its landing after a scan. No behaviour change in the app.

## Approach

1. **Unit, no device (`KilterHouseholdQRTests`):** draw exactly what each sheet draws (`KilterShareView`: the
   https form of the climb link; `HouseholdInviteSheet`: `invite.url`, the `snappet://` form), read the picture
   with `QRImageDecoder` (bare, inside a screenshot-like picture, and for the invite at the sheet's on-screen
   size), parse with the scanner's decoder through `SnappetCodeImport.pick`, and route with
   `SnappetDeepLink.route`. The invite carries a long name with percent-encoded characters and a 32-byte token,
   the largest code the app draws for Household.
2. **A canned scan for each scanner**, the pattern of `-uiTestRoutineScanSample` (prompt 335): a "Sample" toolbar
   button shown only on the in-memory test store AND with its own launch argument, feeding a real encoded value
   through the real decoder and the same lines a camera scan runs.
   - `-uiTestKilterScanSample` → `kilter.scan.sample` in `KilterScannerView`: the test catalog's first climb at 40°.
   - `-uiTestHouseholdScanSample` → `household.join.scan.sample` in `HouseholdJoinSheet`'s scanner: an invite to
     "Sample House".
3. **UI tests on the simulator:** Kilter with the test catalog (the climb's screen opens) and without it (the
   alert); Household (the scanner closes and "Join Sample House?" shows); a pasted invite link reaches the same
   question.

## Output

- `ios/App/SnappetTests/KilterHouseholdQRTests.swift` (new)
- `ios/App/Snappet/Features/Kilter/KilterScannerView.swift`, `ios/App/Snappet/Features/Household/HouseholdJoinFlow.swift`
  (the two seams)
- `ios/App/SnappetUITests/KilterUITests.swift`, `ios/App/SnappetUITests/HouseholdUITests.swift`
- `pdd/context/decisions.md`

The knowledge graph is unchanged: nothing a person sees changes.

## Acceptance criteria

- [ ] A climb's code and an invite's code, drawn by `QRCodeImage` as their sheets draw them, read back to the
      same text, parse to the same value in their own scanner, and route to `.kilterClimb` / `.householdJoin`.
- [ ] Each is "another kind of Snappet code" in the other's scanner and is handed on to the right route.
- [ ] A canned scan in Kilter opens the climb when it is installed and the alert when it is not.
- [ ] A canned scan in Household's join sheet closes the scanner and shows the join question for that household.
- [ ] Neither Sample button can show on the real store (pure rule, unit-tested).

## Constraints

- No change to what the app does for a person; the seams are inert without `-uiTestFreshStore`.
- Joining itself (two phones on one Wi-Fi) stays with `HouseholdE2ETests`; this prompt stops at the question.

## Tests

See the PR for the run. Unit: `SnappetTests/KilterHouseholdQRTests` (7). UI: `KilterUITests/
testScanningAClimbCodeOpensThatClimb`, `…/testScanningAClimbThatIsNotInTheCatalogSaysSo`, `HouseholdUITests/
testScanningAnInviteShowsTheJoinQuestion`, `…/testAPastedInviteLinkShowsTheJoinQuestion`.

## Not verified

- A real camera reading either code from a real screen: the simulator has none. See the phone list.
- A scan of **another kind** of code inside Household's join scanner (a sheet over a sheet): the hand-off closes
  the scanner only, and the link opens its own module 650 ms later with the join sheet still up. Read, not run.
- Household's join scanner has no "Choose from Photos" row (it predates prompt 201's rule being applied to it).
  Not added here.

## Phone test list

1. Kilter → a climb → Share: take a screenshot of the code. Kilter → More → Scan QR code → Choose from Photos →
   that screenshot: the climb opens.
2. Household → Household → Invite someone: point another phone's Camera at the code: it offers to open Snappet
   and lands on "Join <your household>?". Cancel there. Without a second phone: Copy invite link, then Join a
   household → paste → Use link: the same question. Cancel.
