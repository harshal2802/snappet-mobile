# Prompt: Racket camera — recording lag, and one video per recording

**File**: pdd/prompts/features/racket-sports/350-ios-racket-recording-lag-and-one-video.md
**Created**: 2026-12-21
**Project type**: Native iOS fix (Swift / SwiftUI) — code lands in this repo.
**Chain**: racket recording (prompts 244, 255, 256, 263), temp files (prompt 332)
**Source**: User reports. 2026-12-02: "camera recording laggy in the racket sports and drill section".
2026-12-21: "videos get splitted when I was recording during the game, even though I ask it to record
everything."
**Context**: `pdd/context/project.md`, `pdd/context/conventions.md`, `pdd/context/decisions.md`

(Numbered 350, not 342: another branch, `feat/routine-play-upgrades`, was taking 342 and up at the same time.)

## Goal

Two things a player sees on the racket camera (match game by game, match recording everything, drills):

1. **The camera screens hitch.** The timer and the buttons freeze for a moment every few seconds while the
   camera is open, and there is heavy disk work each time a video is saved.
2. **"Record everything" is not one video.** The recording arrives in Photos and in Clips as a 10-minute
   video, then another, with a short gap between them.

## Context the implementer needs

Found by reading the code. Nothing here was measured on a phone: this was written on a Linux machine with
no Xcode, simulator or device.

**Lag, cause 1: free space asked on the main thread.** `RacketRecorder.storage()` reads
`volumeAvailableCapacityForImportantUsage`. The system answers by adding up what it could purge, which can
take a noticeable time, more on a full phone with a large Photos library. Every racket camera screen
called it on the main actor in a loop: the pro camera view every 15 s, the record-everything cover every
5 s, the drill cover and the game-by-game cover every 10 s (two of these loops run at once while
recording). Nothing else in the app's cameras does this, which fits "laggy in the racket section".

**Lag, cause 2: every saved video was written twice.** `MediaLibraryService.saveVideoToPhotos` added the
file to Photos without `shouldMoveFile`, so Photos copied it (prompt 332's table says so). A 10-minute part
is about 0.6 GB at 1080p30, 1.7 GB at 4K30, 4 GB at 4K60, copied while the camera was already writing the
next part, and needing twice its size free until the copy finished.

**The split is by design** (prompt 244): `maxRecordedDuration` was 10 minutes "so a crash or full storage
loses minutes, not the recording". The storage sheet says so and the recording screen read "saves every
10 min". Each rollover drops a short stretch of video (the next file starts from the finished-file
callback) and triggers cause 2.

**What already protects a long file.** A QuickTime movie is unreadable without its sample table, which is
normally written when recording ends. `AVCaptureMovieFileOutput.movieFragmentInterval` (default 10 s)
writes the table in pieces, so a file that was never closed still plays up to its last fragment. So one
long file loses at most about 10 seconds to a crash, PROVIDED something picks the file up afterwards.
Nothing did: an unsaved part stayed in `tmp/` and the launch sweep (prompt 332) deleted it after 24 hours.

**The session's own crash recovery** (`RacketRecordingRecovery`, prompt 263) closes an open run "at the
end of the last part saved during it" when the session is next opened. With no part saved it closes the run
where it began. A rescue has to end the same whether it runs before or after that.

## Approach

1. **Free space off the main thread.** `RacketRecorder.storageInBackground()` (a detached utility task).
   The four screens read it in their own `.task`; a UI test's fixed value (`-uiTestCameraFreeGB`,
   `RacketRecorder.testStorage`) is still there at once, so no test waits on it.
2. **Move, don't copy.** `saveVideoToPhotos(…, moveFile:)` / `saveRecording(…, moveFile:)`; the racket
   recorder passes `true`. Other callers are unchanged.
3. **One file per run.** No part limit (`RacketRecorder.partSec` is `nil`; Debug builds keep
   `-racketPartSeconds N` so the rollover path can still be exercised). `movieFragmentInterval` is set to
   10 s explicitly, because the rescue depends on it. A call, leaving the app, heat or a pause still ends
   the file, as before; resuming starts another.
4. **Rescue at launch.** `RacketRecordingRescuePlanner` (pure) and `RacketRecordingRescuer` (edge): a
   `snappet-racket-<UUID>.mov` still in `tmp/` at launch is moved into Photos and attached to the recording
   whose run starts closest to the file's creation (its log, plus a clip row). The launch sweep now starts
   after the rescue. It never asks for Photos access at launch.
5. **Copy.** "Match · saves every 10 min" → "Match · saves when you stop"; "Saves every 10 min" → "Saves
   when you stop"; "saving a part" → "saving the video"; the storage sheet's line → "Saved to Photos as one video when you stop. If Snappet closes
   while recording, the video is recovered the next time you open it."

## Output

- Changed: `Services/RacketRecorder.swift`, `Services/MediaLibraryService.swift`, `SnappetApp.swift`,
  `Features/WorkoutTracker/RacketRecording.swift` (the part constant is gone),
  `RacketProCameraRecording.swift` (copy), `RacketProCameraViews.swift`, `RacketRecordingViews.swift`,
  `RacketDrillViews.swift`, `RacketMatchViews.swift`.
- New: `Features/WorkoutTracker/RacketRecordingRescue.swift`, `Services/RacketRecordingRescuer.swift`,
  `SnappetTests/RacketRecordingRescueTests.swift`.
- Tests updated for the new copy: `RacketProCameraRecordingTests`, `RacketProCameraRecordingUITests`.
- `docs/knowledge-graph/data.js`, `pdd/context/decisions.md`, `pdd/context/project.md`.

## Acceptance criteria

- [ ] On a phone, the timer and buttons on the racket camera screens no longer freeze every few seconds
      (before / after, same phone, same free space).
- [ ] A match recorded with Everything for more than 10 minutes is ONE video in Photos and one clip on the
      match (plus one per interruption or pause).
- [ ] The video appears in Photos within a moment of Stop, also at 4K, and no `snappet-racket-*.mov` stays
      in `tmp/`.
- [ ] Force-quit Snappet while recording, open it again: the video (up to about its last 10 seconds) is in
      Photos and on the match, and the recording shows as stopped where the video ends.
- [ ] `RacketRecordingRescueTests` pass; the unit suite and the racket UI classes stay green.
- [ ] App changes type-check against the iOS 18 SDK (Swift 6, 0 warnings).

## Constraints

- On-device only. The rescue opens no permission prompt and touches only the recorder's own file shape.
- State verification honestly: none of this was compiled or run where it was written. CI's unit suite is
  the first compile; AVFoundation / Photos behaviour is a phone check.

## Test plan

1. CI: `SnappetTests` (includes `RacketRecordingRescueTests`), the racket UI classes.
2. Phone, Debug build: the four checks under Acceptance criteria. Read the `com.snappet` /
   `racket.camera` log and `com.snappet.app` / `RacketRecordingRescue` with
   `xcrun devicectl device process launch --console`.
3. Phone, optional: `-racketPartSeconds 20` still rolls parts (the kept Debug path).

## Not done, and open

- **Not measured.** How long the free-space read really takes on the phone, and whether it was the whole of
  the lag. If the screens still hitch after this, the next step is a main-thread hitch log while recording.
- **Photos taking an unclosed file** is unverified; the rescuer falls back to a passthrough rewrite, also
  unverified on a phone.
- **A rescued recording has no in-app notice.** It is simply there on the match.
- Not touched: lens switching on the virtual multi-camera device while recording, and
  `RacketVideoViews`' delete sheet, which still reads free space in `body` (not a recording screen).
