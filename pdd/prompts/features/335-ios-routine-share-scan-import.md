# Prompt: A routine code scanned from a routine's share sheet shows its import preview

**File**: pdd/prompts/features/335-ios-routine-share-scan-import.md
**Created**: 2026-12-12
**Project type**: Native iOS fix (Swift / SwiftUI) — code lands in this repo.
**Chain**: follow-up to workout-redesign E6 (routine sharing), prompts 138 and 201 (scan sheet, Choose from Photos)
**Context**: `pdd/context/project.md`, `pdd/context/conventions.md`, `pdd/context/decisions.md`
(2026-07-19 "Festival QR scan → import-confirm", and the prompt 124 push-with-dismissal entry)

## Report

"An issue with importing a QR code."

## Goal

Scanning a routine code from a routine's Share → Scan tab ends on the Gym Tracker's Routines section with the
import preview showing, on a phone too. Confirm the defect first; if it is not one, stop and say why.

## Cause (confirmed before the fix)

`RoutineDetailView` handled a scan with `router.popToRoot(); router.pendingRoutineImport = scanned`.
`SuiteRouter.popToRoot()` set `path = NavigationPath()`. The routine's detail is a
`navigationDestination(for: Routine.self)` inside the shared Apps stack, so this emptied the stack including
the Gym Tracker's `ModuleRoute` at its base. The person landed on the App Library; `WorkoutHomeView`, the only
consumer of `pendingRoutineImport`, was gone, and the preview appeared the next time the Gym Tracker was
opened. `popToRoot()` had this one caller.

Second defect at the same place: `RoutineShareView` calls `onScan(decoded); dismiss()` in one update, so the
import preview was asked for while the share sheet was still closing. A sheet presented in the same update as
another's dismissal is dropped on a phone and not on the simulator (decisions 2026-07-19).

## Approach

- `SuiteRouter`: remove `popToRoot()`. Add `popToModuleRoot()` (pop every screen above the mini-app's first,
  keep the first) and `showRoot(ofModule:)` (inside that mini-app: pop; anywhere else: `open(module:)`).
  `rootModule` stays correct. Unit-tested.
- `RoutineDetailView`: `onScan` only stores the routine in `@State scannedRoutine`. The share sheet's
  `onDismiss` sets `pendingRoutineImport` and calls `showRoot(ofModule:)`.
- `RoutineShareView`: add `PhotoCodePickerRow` to the Scan tab (prompt 201 said every scanner; this tab was
  missed). Same routing as a camera scan. Add a canned-scan button for UI tests
  (`-uiTestRoutineScanSample`, test store only), the shape of Festival's `-uiTestFestivalScanSample`.
- Read the other scan → import hand-offs for the same two defects and fix the small, clear ones:
  - `FestivalScheduleView`, `FestivalRecapView` (share sheet → Scan tab): routed inside `onScan` → now in
    `onDismiss`. `FestivalShareView`'s Scan tab gets `PhotoCodePickerRow` too.
  - `KilterRootView` scanner: `open(link:)` (a push or an alert) inside `onScan` → now in `onDismiss`.
  - Household, Routines ＋ → Import from Photos, the share extension: read, not changed (decisions.md says why).

## Output

- `ios/App/Snappet/Core/SuiteRouter.swift`
- `ios/App/Snappet/Features/WorkoutTracker/RoutineDetailView.swift`, `RoutineShareView.swift`
- `ios/App/Snappet/Features/Festival/FestivalScheduleView.swift`, `FestivalRecapView.swift`, `FestivalShareView.swift`
- `ios/App/Snappet/Features/Kilter/KilterRootView.swift`
- `ios/App/SnappetTests/RoutineImportRouteTests.swift`, `ios/App/SnappetUITests/RoutineScheduleUITests.swift`
- `pdd/context/decisions.md`, `docs/knowledge-graph/data.js`

## Acceptance criteria

- [x] Before the fix, a unit test on the router and a simulator UI test fail for the reported reason.
- [x] After a scan from a routine's Share → Scan tab the import preview shows over the Gym Tracker's Routines;
      "Add to my routines" lists the routine; the App Library is not shown.
- [x] `showRoot(ofModule:)` keeps the first screen and `rootModule`; from another mini-app or the App Library it
      opens the module.
- [x] The share sheets' Scan tabs offer Choose from Photos.
- [x] No scanner host routes, pushes or presents inside `onScan` (routine share, Festival share ×2, Kilter).
- [x] `decisions.md` and the knowledge graph updated.
- [ ] Phone: a camera scan from a routine's share sheet shows the preview (see "Not verified").

## Tests

Simulator: iPhone 17 Pro Max (`SIM_ID=0293041F-CF36-47CB-889A-8C31092F397A`). `xcodebuild test` with the
Makefile's arguments plus `-skipPackageUpdates -disableAutomaticPackageResolution` (the onnxruntime package can
no longer be downloaded; the package checkouts were copied in).

**Before the fix** (the canned-scan button and the tests added, the routing untouched):

- Unit, a temporary test of the old call (`push(ModuleRoute)`, push a detail, `popToRoot()`): failed —
  `path.count` 0, not 1; `rootModule` nil, not `workout-log`.
- UI, `RoutineScheduleUITests.testScanningFromARoutinesShareSheetShowsTheImportPreview`: failed after 30 s at
  "the import preview shows once the share sheet has gone" (`routine.import.confirm` never existed).

**After the fix:**

- `SnappetTests` (the whole unit suite): 4070 tests, 0 failures, 12 skipped. `RoutineImportRouteTests` is 9
  tests (6 new: the scan path, `showRoot(ofModule:)` ×3, `popToModuleRoot()`, the canned-scan gate).
- UI, 7 tests, 0 failures, 0 skipped: `RoutineScheduleUITests` (5, with the new test) and
  `FestivalUITests.testShareSheetRendersAPlanCodeAndOffersScan` (now also checks `festival.share.photos`) and
  `testScanningAFriendsCodePresentsTheImportConfirm`.
- `scripts/ci-ui-shard.py --check`: ok. The whole UI suite was not run.

## Not verified

- A camera scan on a phone. The simulator has no camera; the UI test uses the canned-scan button, which runs
  the same decoder and the same `onScan` → `onDismiss` path.
- That the import preview is never dropped on a phone. The dropped-sheet race does not reproduce on the
  simulator before or after the fix; the fix is the repo's `onDismiss` pattern, not a measured one.
- The Kilter scanner and the Festival share sheets' scans on a phone (same reason). The Kilter change has no
  simulator test: its scanner has no canned-scan button, and one was not added here.
- Choose from Photos in the two share sheets with a real photo (the picker is not driven by the UI tests; the
  test only checks the button is there).

## Phone test list

1. Gym Tracker → Routines → a routine → QR button → Scan → point at another phone's routine code. Expect: the
   share sheet closes, the routine's detail goes back to Routines, the import preview is up. Add it; it is in
   the list.
2. Same tab → Choose from Photos → a screenshot of a routine code. Same result.
3. Same tab → Choose from Photos → a screenshot of a Kilter climb code. Expect: Kilter opens on the climb.
4. Kilter → More → Scan QR → a climb code: the climb opens. A climb not on this phone: the "not in your
   catalog" message shows.
5. Festival → a lineup → ⋯ → Scan a code → a friend's plan code: the import confirm shows. Same from
   Recap → Share my plan → Scan.
