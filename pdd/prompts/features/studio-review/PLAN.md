# PLAN: Studio — clip edits, reels, one renderer

**Created**: 2026-11-23 (decisions updated 2026-11-24)
**Follows**: prompts 294–302 (the Studio code-review fixes, PRs #483–#491)
**Wireframes**: https://claude.ai/artifact/3RYh8wXPKKHEyLbfM2yiuT (review screens; the screens this
plan adds are not drawn yet)

## Why

Prompts 294–302 fixed the review's findings one at a time. Three causes are still in place, and
most of the remaining doubt about the Studio comes from them.

1. **Two drawings of every overlay.** The video is drawn by one compositor (prompt 300). Text,
   climb tags and the heart-rate tile are still drawn twice: SwiftUI in the preview, a Core
   Animation layer in the export. The simulator cannot draw that layer's text, so no test has seen
   an HR tile or a climb tag in a file from the new compositor.
2. **One project shared by a whole session.** "Edit this clip" is a filtered view of the session's
   project. Items that are not bound to a clip (HR tile, plain text, music, picture-in-picture,
   base frame) mean something different in each view. A bake burns whatever was in view, and the
   app then has to remember what it burned (prompts 294, 295). A timeline with baked and unbaked
   clips still renders those items twice.
3. **More than one "burn heart rate into a video".** The Clips feed overlay, "Share with heart
   rate", the Studio, and the reel maker (`Features/Reel`, `Services/ReelExporter.swift`) each
   decide which HR samples belong to a clip and draw them. The reel maker has no reference to
   Studio edits or to baked clips.

## What exists today (checked in the code, 2026-11-23)

- Every edit entry in the Clips feed (Sessions, Activities, Exercises), the session detail, the
  Quick Session player and Kilter opens the session's `StudioProject`, scoped to a clip or a post.
- The progress reel (Exercises) and the weekly / monthly highlight reels are built by a separate
  reel maker: `ReelView` + `ReelViewModel` + `ReelExporter`, planned by `HighlightEngine`
  (`ReelPlan`), with its own trim (`ReelTrim`), its own captions and its own HR scorebug. A posted
  reel is a `SessionMedia` row with `isReel`.
- Not checked on a device: whether a progress reel ignores a clip's Studio trim and filter (the
  code suggests it does), and whether it draws its scorebug over a baked clip's own tile.

## The model

Three layers. Each owns what only it can know.

| Layer | Owns | Edited in |
|---|---|---|
| **Session style** | The default look for the session's clips: HR tile design and position, climb-tag style, text font | Either editor ("apply to all clips") |
| **Clip edit** (one per video) | Trim, speed, crop, filter, volume, its climb tag, its text and stickers, its own music, and any override of the session style | "Edit this clip", and inside a reel |
| **Reel** (any number; may span sessions) | An ordered list of **clip uses**, transitions, reel music, titles, picture-in-picture, canvas shape and base frame | The reel editor ("Edit all clips", progress reel, highlight reel) |

A **clip use** is one appearance of a clip in a reel. It points at the clip; it does not copy it.
It may carry:

- an **override set**: optional values used **in this reel only** (absent = follow the clip).
  Trim, speed and volume are the first entries. The set is general, so filter and crop can be
  added later as two more optional fields with no migration;
- an on/off switch for each thing that comes from the clip (climb tag, HR tile, each text, the
  clip's music).

The same clip may be used twice in one reel with different trims. This replaces split parts.

Three rules that keep later additions from changing the model:

- **One function gives "the clip as this reel sees it"** (the clip edit with the override set laid
  over it). The render plan, the HR window and the timeline read only that result, so none of
  them knows which properties can be overridden.
- **A clip's items are positioned on the output frame, not on the source video.** A different crop
  in a reel changes the picture behind a tag; the tag stays where it was put. A filter applies to
  the video only, never to the items on top.
- **A reel is its own object.** It is owned by neither a session nor an activity. It is listed in
  one "Reels" list, and also under every session and every activity it uses a clip from (the same
  reel, not copies). A reel made by a rule remembers where it was made, so "Progress reel" under
  an exercise finds the existing one.

In a reel that mixes sessions, each clip keeps its own session's heart rate, zones and maximum,
and arrives with its own session's style. One reel switch, "Use one style for this reel", makes
them match. A clip whose session or video was deleted is a missing clip use (the "clip missing"
state from prompt 302, with a remove action).

## Decisions (user, 2026-11-23 and 2026-11-24)

1. **Both editors, with full features.** A per-clip editor and a reel editor. The reel editor can
   edit a clip in place; that changes the clip everywhere.
2. **Trims are shared by default, with a per-reel override.** Dragging a trim handle in the reel
   editor asks once: "Trim just in this reel" or "Trim the clip everywhere". A reel trim shows a
   badge and can be reset to the clip's trim. Speed and volume follow the same rule. Filter and
   crop will get a per-reel override too, later; the override set is built to take them.
3. **Reel items may overlap clip items, as long as they are easy to see and switch.** Each clip in
   a reel has a "From this clip" list with one plain on/off switch per item (off = off in this
   reel only). Reel items and clip items sit in separate rows on the timeline.
4. **Several reels per session.** A reel list with new, duplicate, rename and delete.
5. **Music in both.** A clip may have its own music; a reel may have its own. When a reel has
   music, each clip's music is off in that reel by default, with a "Play this clip's music"
   switch in "From this clip". The clip's original sound is separate and keeps its own volume.
6. **Session style is inherited.** Changing the HR tile in the session style changes every clip
   that has not overridden it.
7. **Progress reels and highlight reels are reels in this model.** They are created automatically
   (by rule, or by the highlight engine's picks) and can then be opened in the reel editor. The
   separate exporter is retired. This means a reel may point at clips from other sessions and
   other activities from the start.
8. **A reel belongs to no single session or activity.** It appears in a "Reels" list and under
   everything it contains.

## What the user sees

- **No change** from the phases that move drawing into the compositor and unify heart rate,
  except: text and the HR tile in the preview may shift slightly to match the exported file, and
  one of feed / share / Studio may change an HR number if they disagree today.
- **Visible change, once**, when the editors move to the new model: "Edit this clip" edits that
  clip only; "Edit all clips" opens a reel; music, transitions and titles are reel items; the
  "From this clip" list and the reel list appear.
- The editor's states stay as prompt 301 left them: loading, ready, rendering (locked, with
  progress), finished, clip missing.
- A bake burns one clip edit plus the style it inherits, clears the edit, and marks the clip
  "style already burned". The per-item record and the stand-down from prompts 294–295 go away.

## Phases (one prompt = one PR)

| # | Prompt | What | Visible? |
|---|---|---|---|
| P0 | — | Verify and merge #483–#491: affected UI suites, the phone checks each prompt lists, a review of #489–#491 | — |
| — | 303 | Review fixes for prompts 300–302 (`303-ios-studio-review-fixes-300-302.md`). Done before P1; the prompt numbers below are provisional and moved up by one for it | Small fixes |
| — | 305 | **305 = baked clips keep their heart-rate timing** (`305-ios-studio-baked-clip-hr-time-map.md`). A user-reported priority, done with P0–P1: a baked clip carries a map from its video's time back to the recording, and every heart-rate reader uses it. Adds one optional `SessionMedia` field. The prompt numbers of P2–P11 moved up by one more for it | An HR tile added to a baked clip is on the right seconds |
| — | 306 | **306 = heart-rate timing checked end to end** (`306-ios-studio-hr-timing-end-to-end.md`). Part of P0's verification: a UI test opens an unbaked clip, a clip baked with a start trim and a clip baked at 2× in the running Studio, reads the preview tile's bpm against a ramp, and exports. A DEBUG-only seed and read-out; no model change. The prompt numbers of P2–P11 moved up by one more for it | Debug only |
| — | 307 | **307 = the phone's overlay reference committed** (`307-ios-studio-overlay-reference.md`). The 11 frames and manifest from "Capture overlay reference" on the phone, 2026-11-26, are the "before" pictures for P2 and P3. The sticker frame shows a bug in today's export (black boxes) and is marked wrong | No |
| — | 308 | **308 = stickers burn as black boxes in an export** (`308-ios-studio-sticker-export.md`). Found by the capture above; fixed in the export, then the sticker frame is captured again. The prompt numbers moved again for 307 and 308: P2 and P3 to 310 and 311 (309 was already P4), P5–P11 up by two | Stickers appear in exported videos |
| — | 319 | **319 = the Studio phone checks as device UI tests** (`319-ios-studio-device-test-pass.md`). The steps of the phone list that a test can do, run on the phone: the render check with the timed export, Save to / Replace original, a revert in Photos, export cancel, scrubbing, and the reel heart rate of 309, on test videos the test writes into Photos and deletes. A screenshot after every action and an HTML report of each run. DEBUG-only seeds and read-outs; no model change | Debug only |
| — | 320 | **320 = a UI-test launch touches nothing outside its test store** (`320-ios-test-launch-isolation.md`). A seeded device run backed its test store up to the person's Google Drive and deleted their settings: one test-launch gate for every side effect, settings saved and put back on a phone, a read-out device tests check before their first tap | Test-only |
| — | 323 | **323 = a reel is ready in seconds with highlight feedback** (`323-ios-reel-build-speed.md`). Found by 319: with the person's feedback log the Vision scene scorer read every second of every clip, and a reel waited over 7 minutes on the phone. Now at most 6 frames a clip and 36 a reel, a 3 s limit, a per-asset cache, no iCloud download | Reels build in seconds |
| — | 326 | **326 = a trim made on a baked video keeps its moment after a revert** (`326-ios-trim-after-revert.md`). Found on the phone (prompt 319, item 10): after "Revert to Original" a start trim set on the baked video pointed at other seconds of the recording. The revert check now keeps both edges of a clip trimmed after its bake at the same moments, through the bake's map; an untrimmed baked clip gets the whole restored video; a trim the restored video cannot hold is cleared, with a note | A trim made after a save keeps its seconds after a revert |
| — | 328 | **328 = UI tests that failed on a busy Mac wait for what they expect** (`328-ios-ui-test-waits.md`). Ten tests that failed at load 200–330 and passed alone now wait on the state they expect, with a 30 s ceiling; the tagging test pauses the rally loop it is not testing (5–11 min → 2–3 min) | Test-only |
| — | 319e | **319e = the fifth phone pass (prompt 311) and its follow-ups** (`319e-ios-studio-fifth-pass-follow-ups.md`). HR scenes gated on the phone, the compositor's overlay reference, a settings restore written through to the file, accessible tile resize handles, and the base test's phone limit. **Follow-up candidate (fixed by 332):** the in-app camera never deletes its `tmp/` recording after handing it to Photos (`CameraController`, `snappet-<uuid>.mov`), about 6 GB on the phone | Test-only (plus handle labels) |
| — | 330 | **330 = one-tap Fade in / Fade out, keyframes you can see** (`330-ios-studio-overlay-fades.md`). The user's phone check: "fade doesn't work / the diamond doesn't seem to be working" (the keyframes rendered; the UI hid them). Fade switches in the overlay panel (a length relative to the window that multiplies the opacity, one optional `OverlayItem` field each), keyframe diamonds and fade wedges on the timeline bar, a notice + haptic per tap, a diamond that says why with nothing selected, Clear keyframes, one undo step per tap | A text fades in one tap |
| — | 329 | **329 = text, stickers and climb tags resize from their corners** (`329-ios-studio-overlay-corner-handles.md`). The person's request after a phone check (2026-12-07): a small text was hard to pinch. A selected overlay shows the heart-rate tile's four corner handles (one shared handle, 44-point targets reaching outside the box, adjustable for VoiceOver); a corner drag scales it about its centre in one undo step; pinch still works. Also the #515 review's leftovers (tile handle actions, a test comment, the 319e restore wording) | Overlays resize from their corners |
| — | 332 | **332 = the app removes its own leftover temporary videos** (`332-ios-temp-file-cleanup.md`). The follow-up from 319e: 6–8 GB of leftover videos in the app's `tmp/` on the phone. The camera recording is deleted once it is saved to Photos (one whose save failed is kept for the sweep's 24 hours); failed exports and part-read originals leave no partial file; a reel export deletes its photo clips. At launch, off the main thread, a pure planner picks the app's own temp shapes (prefix + UUID + extension) older than 24 hours and the edge deletes them; never on a test launch. Files handed to a share sheet wait for that sweep | The app stops filling the phone's storage |
| — | 333 | **333 = review leftovers of #515 and #517** (`333-ios-studio-review-nits.md`). The tile is selected at touch-down (was a point into a drag); the tile and each text have a VoiceOver "Select" action (their handles were already adjustable since 329; each adjust is one undo step, now tested); a chip's live sizes are pure and worked out once a body pass; the unused linear box model moved to the tests as the solver's oracle; tests for a text at the 50 % minimum; two comments on the settings-restore flush corrected; the 319g tour finds its text after the person edits it. Still open: the handle lags the finger on text under 24 points; #519's "HRR off frozen into the Studio tile" | A touch selects the tile; VoiceOver can select |
| — | 334 | **334 = "Share with heart rate" renders through the Studio compositor** (`334-ios-share-with-hr-in-compositor.md`). The feed's burned share built its own video composition and drew the tile and the title with the Core Animation tool. Now a pure `ClipShareScene` maps the share's plan to one trimmed clip, the tile as that clip's heart-rate content where a post draws it, and the title as one overlay layer, and `StudioComposer.assemble` + `StudioCompositor` render it; the title block is a new picture (`StudioClipTitleRaster`). Two golden scenes (`share-hr`, `share-hr-top`), measured but not gated on a phone yet. **Still separate:** the reel scorebug and captions (`ReelExporter`, retired at P10) and the shared rally video's captions (`RacketVideoLibrary`) keep the Core Animation tool | A shared video has the Studio export's tile and picture (SDR BT.709, and not 4–11 levels darker as the Core Animation tool's export was) |
| — | 336 | **336 = a third guided phone tour, for the follow-ups** (`336-ios-guided-follow-ups-tour.md`). Two opt-in device tests held like 319f / 319g: part 1 on the Photos seed (the tile tapped with a text selected; "Share with heart rate" on an upright and on a new landscape seed clip, looked at in a test-only in-app preview in place of the share sheet; opt-in "Choose from Photos" with a code photo the seed adds and deletes), part 2 on the plain test store (the routine, Festival and Kilter scanners on the real camera, reading codes the app's encoders made, shown on the Mac). A dry run on the simulator drives both without a person. No production scan code changed | The phone checks of 333, 334 and 335 can be run with the person in one sitting |
| — | 338 | **338 = the third tour's test code, fixed after its first phone run** (`338-ios-tour-test-fixes.md`). The clean-up answers iOS's delete prompt for videos and photos together ("delete 5 items"), still only Snappet's own; the clean-up launch deletes the code photo whatever its age and runs after a run that finds an earlier run's record; a resumed tour leaves an answered stop out whole; a code already in front of the camera is a pass with a note. The decisions are pure (`DeviceTourRules`) and unit-tested. Test code and the Debug-only seed only | The tour can be rerun and resumed, and it removes its own Photos assets without the person |
| P1 | 304 | **Golden frames + device self-check.** A small fixture video and HR series in the repo; unit tests render frames and compare them with stored images. A debug screen renders the same fixture on the phone and reports pass / fail and export time | Debug only |
| P2 | 310 | **Text, stickers and climb tags drawn by the compositor.** The render plan lists them per moment; the canvas keeps only the handles and draws the item being dragged. The Core Animation tool is no longer used for them | Preview matches export |
| P3 | 311 | **HR tile drawn by the compositor** (`311-ios-studio-hr-tile-in-compositor.md`), with its values per moment in the render plan (the face per reading, the chart's dot per frame). Golden frames cover the tile across a transition (one tile on the handover frame). **Acceptance (found by 319's fourth pass):** an export with an HR tile has the same base brightness as one without — the Core Animation tool's export drew the video 4–11 levels darker than the compositor's (overlay reference README, "What changed"). No Studio composition uses the Core Animation tool any more; reels and the shared rally video keep it ("Share with heart rate" kept it until prompt 334) | Preview matches export; an export with a tile is not darker |
| P4 | 309 | **One heart-rate resolver** (`309-ios-one-heart-rate-resolver.md`) for the feed overlay, "Share with heart rate", the Studio and reels, and a test that one clip gives the same numbers on all of them. Done before P2 and P3 (it does not depend on them). The Recap poster chip, the activity pages' average and the reel scorebug changed; a Studio edit is now read on Recap, activity and festival screens too; feed, share and Studio changed only for footage more than 90 s outside the recording (no tile) and where a window reaches past the recording's first or last sample (AVG counts it once) | A number may change |
| P5 | 312 | **The model and the migration**, behind the existing screens. Session style, clip edit, reel, clip use; `StudioProject` rows migrated (clip-bound items → the clip; unbound text, music, picture-in-picture, transitions → a reel; HR tile → session style); backup round-trip | No |
| P6 | 313 | **Clip editor on clip edits.** "Edit this clip" everywhere (feed tabs, session detail, Quick Session, Kilter); feed, share and bake read the clip edit; the bake becomes one flag; scope filters, the baked record and the stand-down are removed | Yes |
| P7 | 314 | **Reel editor.** Clip uses, per-reel trim / speed / volume, "From this clip" switches, the music rule, the reel list. Split parts become clip uses | Yes |
| P8 | 315 | **Session style controls**: apply to all clips, override on one clip, reset | Yes |
| P9 | 316 | **Progress reels as reels.** The Exercises rule (PRs only / one per month / all) creates a reel; the date and set captions are reel text; listed under the activity it was made from | Yes |
| P10 | 317 | **Highlight reels as reels.** The engine's picks become clip uses with reel-only trims; the quick reel builder stays as the front door, with "Open in editor"; `ReelExporter` is retired; posted reels (`isReel`) keep working | Yes |
| P11 | 318+ | The review's remaining items on the new base: controls for photos, stickers, background; photo clips, picture-in-picture sound and music fades in the render; timeline polish (thumbnails, waveform, drag-reorder, snapping, transition length); the "Save to original" sheet | Yes |

P1–P5 change nothing the user has to learn. The visible change arrives at P6–P7, on a base the
golden frames already cover.

## Verification

- **Golden frames** (P1) are the gate for every later phase: a change to how a frame looks must
  change a stored image in the same PR.
- **The device self-check** (P1) is how Photos, real footage and performance are checked: one tap
  on the phone, with export time shown. Run before each merge from P2 on.
- **Migration tests** (P5): fixture stores made by the current build (a scoped bake, split parts,
  a project with music and picture-in-picture, a baked clip with a record) are migrated in unit
  tests and compared with the expected clip edits and reels. The phone must never get a build
  missing the new fields (`phone build = schema superset`).
- **Cross-surface HR test** (P4): same clip, same numbers, on every surface.

## How the plan is run (user, 2026-11-24)

- All work lands on the integration branch `studio-v2`; `main` is not touched until the end.
- Each phase is one PR into `studio-v2`. It is merged without asking when all of these pass: the
  full unit suite (golden frames included, from P1); the affected UI suites on the simulator for a
  phase that changes screens; an independent review with no important finding left open;
  migration fixtures (from P5); no golden image changed without the prompt saying why.
- One checkpoint: the wireframes for the new screens are shown to the user before P6.
- At the end the user gets one list of steps to check on the phone, covering prompt 294 onward,
  riskiest first. `studio-v2` merges to `main` after that pass.

## Settled questions (user accepted the suggested answers, 2026-11-24)

1. A feed post with several clips opens a "pick a clip" step, not a reel (first version).
2. The quick reel builder (`ReelView`) stays for one-tap reels, with "Open in editor" for anything
   more.
3. Per-reel filter and crop overrides are wanted, after the first version.
4. A clip baked before prompt 295 (no record of what was burned) is treated as "style already
   burned". Re-check when the migration fixtures exist.

## Still open

1. How a reel made of clips from several sessions is posted to the feed. Today a posted reel is a
   `SessionMedia` row on one session. Check how the weekly reel does it before P5; the model may
   need a post that is not tied to one session.
