# Prompt: Festival's "Scan a code" opens the share sheet on Scan

**File**: pdd/prompts/features/festival/337-ios-festival-scan-a-code-tab.md
**Created**: 2026-12-13
**Project type**: Native iOS fix (Swift / SwiftUI) — code lands in this repo.
**Chain**: follow-up to festival prompt 05 (QR sharing), prompt 232 (the where picker) and prompts 335 / 336
(the scan hand-off; the tour that saw this)
**Context**: `pdd/context/project.md`, `pdd/context/conventions.md`, `pdd/context/decisions.md`
(2026-12-12 prompt 335, 2026-12-13 prompt 336)

## Report

Seen on a phone and on the simulator (2026-12-13): Festival → a lineup → ⋯ → "Scan a code" opens the share
sheet on **My Code**, not on **Scan**, at least the first time in a launch. The guided tour of prompt 336 notes
it and taps Scan itself.

## Goal

"Scan a code" opens the share sheet on its Scan tab every time, the first time included. "Share my plan" and
"Share this lineup" open on My Code with their own subject. Confirm the cause before the fix; look for the same
defect in the other Festival sheets that are opened with a starting value.

## Cause (confirmed before the fix)

`FestivalScheduleView` kept the start in `@State shareStart` and the presentation in `@State showingShare`. A
menu item set both in one update. `shareStart` was read **only** inside the sheet's content closure, never in
`body`, so the view did not depend on it: changing it did not re-evaluate `body`, and the first presentation
built `FestivalShareView` with the value from the last `body` evaluation (`.plan`). `FestivalShareView` copies
`start` into its own `@State` in `init`, which is correct; it was handed the old value.

Confirmed two ways on the simulator, with the tests below and nothing else changed:

1. The two share tests fail: "Scan a code" shows My Code; "Share this lineup" shows "My plan" selected.
2. With one added line in `body` (`let _ = shareStart`, so `body` depends on it) both pass. That line was an
   experiment and is not the fix.

The same shape, found by reading the other Festival sheets:

- **`FestivalNightCard` (the Festival home card), confirmed by a failing test:** the button set `whereTitle`
  and `showingWhere` in one update; the first picker of a launch opened from "I'm here now" / "Back on the
  floor" / "Pick where" was titled "Where are you now?" instead of "What's next?".
- **`FestivalScheduleView`'s where picker (`whereTitle`, `whereSubtitle`, `showingWhere`), not reproduced:**
  from the live sheet the title is set in an earlier update than the presentation (the `onDismiss` hand-off),
  and a test of End this set as the first picker of a launch passes before the fix. `askWhere(subtitle:)` sets
  them in one update: the bar asks with the default values, so nothing shows there; the automatic ask after a
  set ends carries "<artist> ended at <time>", which by the same reasoning is lost when it is the first picker
  of a launch. That needs a set to end while the screen is open and has no simulator test.

Read and not affected: `FestivalRecapView` (always `.plan`, a constant), `FestivalTagReviewView(initialDay:)`
(from `selectedDay`, which `body` reads, or from the set), `FestivalRootView` and `FestivalLineupEditView`
(already `.sheet(item:)`), the live sheet (from the attendance query, which `body` reads).

## Approach

Present with the value, not beside it: `.sheet(item:)`.

- `FestivalShareView.Start` is `Identifiable`. `FestivalScheduleView` has one `@State share: Start?` in place
  of `showingShare` + `shareStart`; the menu items set it; the sheet builds `FestivalShareView(start:)` from
  the item. The `onDismiss` hand-off of a scanned code (`scannedShare`, prompt 335) is not changed.
- `FestivalWhereSheet.Ask` (title, line; `Identifiable`). `FestivalScheduleView` has `whereAsk: Ask?` and
  `pendingWhere: Ask?` (kept while the live sheet closes, promoted in its `onDismiss` as before) in place of
  `showingWhere`, `whereTitle`, `whereSubtitle` and the `pendingWhere` flag. `FestivalNightCard` has
  `whereAsk: Ask?` in place of `showingWhere` + `whereTitle`.
- `FestivalShareView` and `FestivalWhereSheet` themselves do not change beyond the two small types.

## Output

- `ios/App/Snappet/Features/Festival/FestivalScheduleView.swift`, `FestivalShareView.swift`,
  `FestivalNightViews.swift`, `FestivalWhereSheet.swift`
- `ios/App/Snappet/Core/SnappetShareable.swift` (`QRCodeImage.make`, after the first CI run — see below)
- `ios/App/SnappetUITests/FestivalUITests.swift`, `ios/App/SnappetTests/RoutineQRScheduleTests.swift`
- `pdd/context/decisions.md`, `docs/knowledge-graph/data.js` (two descriptions)

Not touched: `StudioPhotosDeviceUITests.swift` (the tour). Its stop 6 taps Scan only when
`festival.share.photos` is not there after 3 s, so with this fix it does not tap and writes no note. Removing
those lines is left to a later change of that file (it is being edited elsewhere).

## Acceptance criteria

- [x] Before the fix a simulator UI test fails because "Scan a code" opens on My Code, and one because
      "Share this lineup" opens on "My plan".
- [x] After it: the first "Scan a code" of a launch shows the Scan tab (Scan selected, the scanner or its
      permission view, `festival.share.photos`, no subject picker); "Share this lineup" then opens on My Code
      with "Whole lineup"; "Share my plan" then opens on My Code with "My plan" and a code.
- [x] The home card's first picker of a launch has the title of the button that opened it.
- [x] A code scanned in the share sheet is still handed on in the sheet's `onDismiss` only (prompt 335).
- [x] QR import still works (owner's rule of 2026-12-13 for any change to scan / share): the canned-scan
      tests pass.
- [x] `decisions.md` and the knowledge graph updated.
- [ ] Phone: see "Phone test list".

## Tests

Simulator: a new iPhone 17 Pro on iOS 26.5 made for this work (the shared one was in use by another run).
`xcodebuild test` with the Makefile's arguments plus `-skipPackageUpdates -disableAutomaticPackageResolution`
(the package checkouts were copied in).

**Before the fix** (tests added, app sources untouched):

- `testScanACodeOpensTheShareSheetOnItsScanTab`: failed at "\"Scan a code\" opens on the Scan tab: Choose from
  Photos is showing".
- `testShareThisLineupOpensOnTheWholeLineup`: failed at "with the whole lineup as the subject".
- `testHomeCardImHereNowOpensThePickerAsWhatsNext`: failed at "the picker is titled \"What's next?\"".
- `testScheduleStarsClashAndTheLiveSheet` with its new title / line checks, and
  `testEndThisSetFirstOpensThePickerAsWhatsNext`: passed. They are guards, not reproductions.

**After the fix:**

- UI, 20 tests, 0 failures, 0 skipped: all of `FestivalUITests` (15: the 4 new tests,
  `testShareSheetRendersAPlanCodeAndOffersScan`, `testScanningAFriendsCodePresentsTheImportConfirm`, the night
  flows) and all of `RoutineScheduleUITests` (5, with `testScanningFromARoutinesShareSheetShowsTheImportPreview`).
- `SnappetTests` (the whole unit suite): 4081 tests, 0 failures, 12 skipped. The first attempt did not start
  ("the test runner hung before establishing connection", 0 tests run, the disk was at 1 GB free); the second
  ran whole.
- `scripts/ci-ui-shard.py --check`: ok (109 classes, 339 tests).

## After the first CI run: a share sheet showing a code kept the app busy on the runner

The PR's first CI run failed `testScanACodeOpensTheShareSheetOnItsScanTab` three times (204–225 s each,
"Failed to get matching snapshots: Timed out while evaluating UI query"). The Scan part had passed each time;
the app stopped answering after the test's next step, ⋯ → "Share this lineup" (the menu half closed, no sheet,
in the run's screen recording).

**Cause, found by three CI runs of a temporary test class on a separate branch** (`studio/337-ci-diag`, not
merged; each test opens the share sheet twice, with launch arguments switching parts off). On the runner's
simulator (iOS 26.4.1, no GPU):

- It is the QR image, not the Scan tab and not `.sheet(item:)`. plan → Done → lineup hangs with no Scan tab
  involved; scan → scan and lineup → scan pass. With the QR image left out the same path takes 40 s; with the
  old `isPresented` presentation and the image it takes 205 s.
- It is older than this PR. Prompt 335's CI run shows 22 s between "Share my plan" and the code
  (`testShareSheetRendersAPlanCodeAndOffersScan`); prompt 267 had already met it and added a shared software
  `CIContext` and a cache. No test before this one opened the sheet twice in a launch.
- The cache did not help: the same code shown twice stalls the second time too. Asking Core Image for an
  undeferred render did not help either (2 of 4 runs still timed out; the others took 180 s).
- What fixes it: Core Image renders only the generator's output (one pixel per module) and Core Graphics
  enlarges it into a plain bitmap. With that, plan → lineup takes 53 s and lineup → lineup 44 s on the runner,
  with no wait at either sheet; the 22 s first wait is gone too.

So `QRCodeImage.make` (`ios/App/Snappet/Core/SnappetShareable.swift`) now does that. The image has the same
pixel size as before (modules × `scale`, scale 1), black on white. It is the one renderer for every code in
the app (routine, climb, Festival, household invite, the tour's code photo), so the unit tests that read a
code back from the image and the canned-scan UI tests were rerun (numbers below), and
`RoutineQRScheduleTests.testTheCodeImageIsAPlainEnlargedBitmapThatReadsBack` was added.

Why the enlarged Core Image render is that slow on the runner, and not on this Mac's simulator, was not
established: the runs show which change removes the wait, not what Core Image was doing. Nothing here says
the old render was slow on a phone.

The test itself was not weakened: it still opens the sheet three times in one launch.

**Tests after this change** (with `origin/studio-v2` at 1a413115 merged in; a temporary iPhone 17 Pro
simulator, iOS 26.5):

- UI, 20 tests, 0 failures, 0 skipped: all of `FestivalUITests` (15) and all of `RoutineScheduleUITests` (5).
- `SnappetTests` (the whole unit suite): 4096 tests, 0 failures, 13 skipped, with the new
  `testTheCodeImageIsAPlainEnlargedBitmapThatReadsBack`. The first attempt again did not start ("the test
  runner hung before establishing connection", 0 tests run, straight after the UI run); the second ran whole.
- On the CI runner, from the temporary class with this renderer switched on by a launch argument: plan → Done
  → lineup 53 s, lineup → Done → lineup 44 s, both passed first time. The PR's own CI run with this commit is
  the check of the real test there.

## Not verified

- Anything on a phone. The defect and the fix were seen on the simulator only in this prompt.
- The schedule's automatic "Where are you now?" after a set ends, with its "ended at" line, as the first picker
  of a launch (see Cause). Changed to the same shape; not reproduced and not tested.
- A camera scan. The simulator has no camera; QR import is covered by the canned-scan tests, which run the
  same decoder and the same `onScan` → `onDismiss` path.
- Recap → Share my plan → Scan: not changed, no test.
- The new code image on a phone's screen, scanned by another phone (phone test list, 9). The unit tests read
  it back with Vision from a PNG; no camera was involved.
- Kilter's and Household's share sheets have no UI test run here; they use the same `QRCodeImage.make`.
- The whole UI suite was not run.

## Phone test list

1. Close Snappet and open it again. Festival → a lineup → ⋯ → "Scan a code". Expect: the sheet opens on
   **Scan** with the camera running and "Choose from Photos" under it. Not on My Code.
2. Done. ⋯ → "Share this lineup". Expect: My Code, "Whole lineup" selected, the lineup's name over the code.
3. Done. ⋯ → "Share my plan". Expect: My Code, "My plan" selected (a code if a set is starred, else "No plan
   yet").
4. Close and reopen the app. ⋯ → "Share this lineup" first. Expect: "Whole lineup" selected.
5. ⋯ → "Scan a code" → point at a friend's lineup code (or `festival.png` of the tour on the Mac). Expect: the
   sheet closes, Festival's first screen shows the import confirm "Add a lineup". Add it; it is in the list.
6. Gym Tracker → a routine → QR button → Scan → a routine code. Expect: the import preview, as before.
7. On a festival day: close and reopen the app, Festival → Start the night → "I'm here now" on the home card.
   Expect: the picker's title is "What's next?".
8. In a lineup: I'm here → End this set. Expect: "What's next?" with "You left <artist>". Then the bar's
   "Where are you now?": that title, and no "You left" line.
9. The codes are drawn a new way (same look expected). Show a routine's code (Gym Tracker → a routine → QR
   button), a Festival plan's code and a Kilter climb's code, and scan each with another phone's Snappet or
   camera. Expect: each reads as before, sharp edges, no blur.
