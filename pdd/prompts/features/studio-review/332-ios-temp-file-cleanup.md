# Prompt: The app removes its own leftover temporary videos

**File**: pdd/prompts/features/studio-review/332-ios-temp-file-cleanup.md
**Created**: 2026-12-12
**Project type**: Native iOS fix (Swift): code lands in this repo.
**Chain**: `studio-review/PLAN.md`, a follow-up found on the phone during the Studio review. Built on
`studio-v2` (4b70dd8c, after #520).
**Context**: `pdd/context/project.md`, `pdd/context/conventions.md`, `pdd/context/decisions.md`

## Goal

**What a user notices: the app stops filling the phone's storage.** On the user's phone the app's
`tmp/` folder held 6–8 GB of leftover videos: camera recordings that were already in Photos, originals
read out of Photos for a Drive copy, exports made for a share sheet. iOS does not empty an app's
`tmp/` on any schedule, so they stayed until the app was deleted.

Two parts: each writer deletes its file when it is done with it, and at launch the app deletes its
own old leftovers as a safety net.

## Context the implementer needs

A listing of the phone's `tmp/` (2026-12-12) showed `snappet-<UUID>.mov` (24), `vault-<UUID>.mov`
(11), `snappet-racket-<UUID>.mov` (5), and `racket-<UUID>.mp4`, `snappet-studio-<UUID>.mp4`,
`snappet-clip-<UUID>.mp4`, `gpick-…`, and empty `racket-frames-<UUID>/` folders.

### Each writer, traced

| Writer (name in `tmp/`) | Read by | Before this prompt | Now |
|---|---|---|---|
| `CameraController.startRecording` (`snappet-<UUID>.mov`) | `RecordClipButton.handleRecorded` → `MediaLibraryService.saveRecording` (Photos **copies** the file) | **Leaked every recording**: never deleted after the save, after a failed save, or when the recording did not finish | Deleted after a SUCCESSFUL save. A recording whose save failed is the only copy: it is kept for the sweep's 24 hours, not deleted at once. An unfinished recording, or one with no receiver, is deleted in the delegate |
| `RacketRecorder.beginPart` (`snappet-racket-<UUID>.mov`) | `save` → `saveRecording` | Deleted after the save, **also after a failed save (the only copy)**; **an unusable part was left** | Deleted after a successful save only; a part whose save failed is kept for the sweep's 24 hours. The unusable part is deleted |
| `PhotosMediaVaultExporter.export` (`vault-<UUID>.<ext>`) | the Drive copy pass, "free up space", the device date check | Every reader deletes it. **A read that stopped part-way left the partial file**; an app killed during an upload leaves the whole file | The partial file is deleted; the kill case is the sweep's |
| `MediaVaultService.importFromGoogle` (`gpick-<UUID>.<ext>`) | uploaded to Drive | Deleted by `defer` in every case | No change; a kill is the sweep's |
| `StudioComposer.export` (`snappet-studio-<UUID>.mp4`) | Studio share sheet / bake | Deleted: the composer on failure or cancel, `ExportShareState.fileToDelete` when the share sheet closes or a new export starts, `bake` by `defer`, the render check by `defer` | No change; a kill is the sweep's |
| `ClipShareService.export` (`snappet-clip-<UUID>.mp4/.mov`) | the Clips share sheets (`ClipPostCard`, `ClipsGridView`) | **Never deleted**, and a failed passthrough attempt left a partial `.mov` before the re-encode | The failed attempt's file is deleted. The shared file is left for the sweep (see below) |
| `RacketVideoLibrary.export` (`racket-<UUID>.mp4`) | share sheets (`RacketShareViews`, `RacketPlayerViews`), `saveToPhotos`, the AI send | Deleted on failure or cancel, after `saveToPhotos`, and after the AI send's share sheet. **Left after the two plain share sheets** | The shared file is left for the sweep |
| `RacketVideoLibrary.frames` (`racket-frames-<UUID>/`) | the AI send's share sheet | The stills were deleted after the sheet; **the empty folder stayed**, and a failure left the folder | The folder goes with its stills, and on failure |
| `PhotoClipRenderer.write` (`snappet-photo-<UUID>.mp4`) | `ReelExporter.makePlacedComposition` (preview and export) | **Never deleted**; a failed write left its file | A failed write and a failed build delete their files; `ReelExporter.export` deletes them when the export ends. A preview's are read by the player for as long as the reel screen is open: left for the sweep |
| `ReelExporter.export` | — | Not in `tmp/`: `Application Support/Reels`, swept by `ReelFlowPolicy` | No change |
| Kilter catalog files (`kilter-dl-`, `kilter-raw-`, `kilter-import-`) | the catalog installer | `defer` deletes them | No change, and the sweep does not touch them |
| Test and developer files (`uitest-*`, `studio-self-check`, `studio-hr-timing`, `studio-golden-*`, `studio-device-*`, `reel-debug`, `snappet-date-test-*`) | tests, the render check | Their own clean-up | No change, and the sweep does not touch them |

**A recording whose save to Photos failed is kept for the sweep's 24 hours, not deleted at once.**
It is the only copy (review of #521). The app has no retry for it; that is out of scope here.

**Files handed to a share sheet are not deleted when the sheet closes.** Another app may still be
reading the file then (a copy to the clipboard, a slow receiver), and the Clips and racket sheets
have no state machine like the Studio's that knows the file is finished. They are deleted by the
sweep once they are a day old.

## Approach

- `Core/TempFileSweep.swift`: `TempFileSweepPlanner`, pure (Foundation, no `FileManager`).
  - `Entry(name, isDirectory, modifiedAt, size)`, `plan(_:now:minimumAge:) -> Plan(names, bytes)`.
  - A name is the app's own only when it is EXACTLY `<prefix><UUID>.<extension>` for a listed
    writer (table in `filePatterns`), or the folder `racket-frames-<UUID>`. The UUID is parsed;
    the extension must be the writer's (`vault-` and `gpick-` keep the original's: any 1–5 letters
    or digits). A file shape never matches a folder and a folder shape never matches a file.
  - Deleted only when last written MORE than 24 hours before `now`. No date, or a date in the
    future: kept.
  - `runsAtLaunch(isTestLaunch:isUnitTestHost:)`: false for either.
- `Services/TempFileSweeper.swift`: the edge. `startAtLaunch` checks the gate and runs `sweep` on a
  utility queue; `sweep(directory:now:minimumAge:)` lists the top level of `tmp/`, asks the
  planner, deletes, and returns the count and bytes (logged). Called from `SnappetApp.init`.
- The source fixes in the table.

## Output

- New: `Core/TempFileSweep.swift`, `Services/TempFileSweeper.swift`, `SnappetTests/TempFileSweepTests.swift`.
- Changed: `SnappetApp.swift`, `CameraController.swift`, `RecordClipButton.swift`, `RacketRecorder.swift`,
  `MediaVaultService.swift`, `ClipShareService.swift`, `PhotoClipRenderer.swift`, `ReelExporter.swift`
  (`PlacedComposition.temporaryFiles`), `RacketVideoLibrary.swift`, `RacketAIViews.swift`.
- `pdd/context/decisions.md`, `studio-review/PLAN.md` (the 332 row; 319e's follow-up marked fixed),
  `docs/knowledge-graph/data.js`.

## Acceptance criteria

- [x] A recording whose Photos save failed stays in `tmp/` until the sweep (a day).
- [x] After a clip is recorded with the in-app camera and saved, its `snappet-<UUID>.mov` is gone
      from `tmp/` (device-only; by reading the code here).
- [x] At a normal launch, files of the listed shapes older than 24 hours are deleted off the main
      thread; nothing else in `tmp/` is touched.
- [x] A test launch (`UITestStore.isTestLaunch`) and the unit-test host do not sweep.
- [x] The planner is unit-tested with no device: every writer's name, names it must keep, the age
      boundary, folders.
- [x] `decisions.md` and the knowledge graph are updated.
- [ ] On the phone: `tmp/` is back to a small size the day after the build is installed
      (not run; see the test plan).

## Constraints

- Never delete by a loose match (a prefix alone, an extension alone). An unknown name is kept.
- Do not delete a file a share sheet or a player may still be reading.
- No rendering change: no golden image changes.

## Test plan

1. `xcodebuild test -scheme Snappet -only-testing:SnappetTests` on the simulator:
   `TempFileSweepTests` and the rest of the unit suite.
2. Device (owed, the lead's run): list the app's `tmp/` before installing, install, open the app
   once, list again: the old `snappet-*`, `vault-*`, `racket-*`, `gpick-*` files and
   `racket-frames-*` folders are gone and `uitest-*`, `studio-self-check`, `reel-debug` are still
   there. Record a clip with the in-app camera: no new `snappet-<UUID>.mov` stays after "saved".
   Share a clip to Messages and to Files from the Clips tab: both arrive whole.

## Open

- A shared file stays up to a day (longer if the app is not opened). If that proves too much on the
  phone, the Clips and racket share sheets can delete on completion as the Studio's does.
- `tmp/uitest-*` scratch from device test runs is not swept here; it is the test launches' own.
