# Prompt: One-tap Fade in / Fade out for Studio overlays, and keyframes you can see

**File**: pdd/prompts/features/studio-review/330-ios-studio-overlay-fades.md
**Created**: 2026-12-07
**Project type**: Native iOS feature (Swift / SwiftUI): code lands in this repo.
**Chain**: `studio-review/PLAN.md`, after the fifth phone pass (319e). Built on `studio-v2`
(e9d0cc42, after #515). Runs beside prompt 329 (corner resize handles on text/stickers), so the
edits stay in the overlay panel, the timeline's overlay bar, the view model and the editor.
**Context**: `pdd/context/project.md`, `pdd/context/conventions.md`, `pdd/context/decisions.md`

## Goal

The user's phone check (2026-12-07): they tried to make a text fade in and concluded "fade doesn't
work / the diamond icon doesn't seem to be working". The engine works: opacity keyframes render in
the preview and the export (prompts 300, 310). The UI did not:

- the diamond in the transport bar (`studioKeyframe`) and the "Keyframe" button by the opacity
  slider only work with an overlay selected; with none the diamond was disabled with no reason;
- a tap silently captured the overlay's CURRENT opacity at the playhead, with no feedback, and the
  only trace was "1 kf" in the panel;
- a fade took about six steps (move the playhead, set the opacity, tap, move, set, tap).

Make a fade one tap, make keyframes visible, and keep manual keyframes for advanced use.

## What to build

1. **Fade in / Fade out** switches in the selected text / sticker / climb tag's panel. Fade in =
   from nothing at the overlay's start to its opacity after 0.5 s; Fade out = from its opacity to
   nothing at its end. A second tap turns that fade off. Shown on/off (filled capsule, a11y value
   "On"/"Off"). Not for a picture-in-picture (it keeps keyframes).
2. **Visible keyframes**: the selected overlay's opacity keyframes are diamonds on its timeline bar
   at their times; fades are dark wedges over the bar's ends. Adding a keyframe, turning a fade on or
   off and clearing keyframes show a short notice over the preview with a success haptic (and a
   VoiceOver announcement). The transport diamond looks disabled with nothing selected; a tap says
   "Select a text, sticker or tag first…", and its a11y value/hint say the same.
3. **Manual keyframes stay**, with clearer copy: "Add opacity keyframe here" (hint: two keyframes with
   different opacity make a custom fade), a keyframe count, and **Clear keyframes**.
4. **Undo/redo**: each tap (fade on, fade off, keyframe, clear) is one undo step.

## Decided behaviour (recorded in decisions.md, 2026-12-07)

- **A fade is a stored length, not keyframes.** `OverlayItem.fadeInSec` / `fadeOutSec` (optional,
  migration-safe), relative to the overlay's window. Keyframes are absolute output times and do not
  move with a window (a lane drag, a trim, a climb tag's clip slot); a fade must.
- **The fade multiplies the overlay's own opacity** (its keyframes, or its fixed opacity):
  `StudioRenderPlan.overlayOpacity = keyframed-or-fixed × StudioOverlayFade.envelope`. The fade
  buttons never add, change or remove keyframes, and keyframes never turn a fade off. That is the
  coexistence rule.
- **Fitted to the window it is drawn in** (resolved, cut to the timeline): each fade at most the
  window; both longer than the window are shortened in proportion so they meet. A window cut by the
  end of the timeline fades out at the cut.
- **Linear ramp**, so the golden "text" scene's linear keyframed fade is reproduced exactly by the
  button (the golden test compares with the stored images, no new image).

## Verify

- Unit (no device): `StudioOverlayFadeTests` (rule, editor toggle, render-plan opacity, multiply
  rule, window-following, the golden keyframed fade reproduced on every frame, decoding without the
  keys, one undo step per tap in the view model, the diamond with nothing selected).
- Pixels: `StudioGoldenFrameTests.testTheFadeInButtonDrawsTheKeyframedFade` (the text scene with its
  "Fade in" line made by the button, compared with the stored `text-*.png` in the export and the
  preview) and `testTheFadeOutButtonDrawsWhatTwoKeyframesDraw` (fade-out vs two keyframes, both
  paths, and not drawn at full strength). No golden image changes: existing scenes have no fades.
- UI (simulator): `StudioOverlayFadeUITests` — add a text, tap Fade in / again / Fade in + Fade out,
  undo, redo, Keyframe, undo, read through the debug read-out `studioDebug.selectedOverlay`.

## Phone check owed

Add a text, tap Fade in and Fade out, play: it fades in and out in the preview and in the saved
video. The wedges and a keyframe diamond show on the bar; the notice and haptic appear; the
transport diamond with nothing selected explains itself.

## Review of #518 (2026-12-07)

- The timeline's fade wedges and keyframe marks use the window the overlay is drawn in (cut to the
  timeline's end, a climb tag's clip slot), not the stored one.
- The fade notice says the fitted length (0.3 s on a short overlay with both fades).
- A keyframe with the playhead outside the overlay's time is refused with the reason (no edit, no
  haptic); unit-tested (`testAKeyframeOutsideTheOverlaysTimeIsRefusedWithTheReason`).
- The UI test taps the diamond with nothing selected and checks it made no edit.
