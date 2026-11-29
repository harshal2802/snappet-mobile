# Prompt: The Studio timeline's ruler scrubs, and the leading trim handle trims under the playhead

**File**: pdd/prompts/features/studio-review/324-ios-studio-timeline-touch.md
**Created**: 2026-11-28
**Project type**: iOS
**Chain**: two faults found by the device test pass (prompt 319, PR #504, Found 4 and Found 5); the
first was also seen on the simulator in prompt 306 (Found 3). Built on `studio-v2` (82b6c5f2, after #501).
**Context**: `pdd/context/project.md`, `pdd/context/conventions.md`, `pdd/context/decisions.md`

## What changes for the user

In the Studio editor's timeline:

- A drag that starts in the ruler (the row of seconds above the clips) moves the playhead, the same
  way a drag on the clips does. So does a drag that starts on the selected clip.
- With the playhead at the start of the selected clip, a drag on the leading trim handle trims the
  clip. Before, a drag that started on the white playhead line, which crosses the handle there,
  could scrub instead.
- A trim handle is easier to grab: its touch area is 44 points wide (centred on the clip's edge) and
  as tall as the clip strip (56 points). The handle drawn is still 12 × 44 points.
- The selected clip's handle areas reach 22 points over the clips next to it. A drag that starts
  there trims the selected clip (intended: that is where the finger reaches for the handle), and a
  drag from further in scrubs.
- A tap on a clip still selects it. A short drag (3 points or more) is never also a tap, so a small
  trim nudge that starts over the next clip never selects that clip.
- A tap on the ruler (or the lane under the clips) no longer selects a clip. Before, a tap on the
  part of the ruler just above a clip could select it (the clip's button reached up into the ruler).
- VoiceOver is unchanged: a clip is a button with its trim actions, and the playhead is the
  adjustable scrubber.

## Problem

1. **The ruler doesn't scrub.** Repro: open the Studio on a clip, drag sideways on the seconds row.
   The playhead does not move. A drag in the lane under the clips scrubs exactly.
2. **The leading trim handle sits under the playhead line.** With the playhead at the clip's start,
   the 2-point playhead line is over the middle of the leading handle. A drag there scrubs instead of
   trimming.

## Cause

Seen on the simulator (iPhone 17 Pro, iOS 26.5) with probe drags before the fix — 40-point drags
from points along each row, at the HR timing seed's 10 s clip, selected, 50 points a second:

1. **The clip strip was a `Button`, and it took drags.** The timeline's scrub was a plain `.gesture`
   on the whole timeline. A drag that starts on a view with its own gesture goes to that gesture,
   not to the timeline's. So no drag that started on the selected clip's strip scrubbed, anywhere
   along it (0 of 7 points). The button's touch area also reaches about 13 points above the strip,
   into the 18-point ruler: in the middle of the ruler a band from about 60 points left to 75 points
   right of the playhead did not scrub (4 of 7 points), while 17 points above the strip (the top of
   the ruler) and in the lane under it every drag did. Making the strip a plain tap gesture instead
   of a button did not help (same result: the tap gesture took the drag too).
2. **The playhead line was drawn over the handle and took the touch.** The handle had its own drag;
   the line (drawn over everything) had none, so a drag that started on the line went to the only
   gesture above it, the timeline's scrub. On the simulator a drag on the line 15 points above or
   below the handle's middle did not trim (x −1 and 0 from the line). In the middle of the handle it
   did, and so did drags up to 15 points left of it — which control got a touch near the handle
   depended on which view was drawn on top there and how far the system reaches for a touch target.
   On the phone (iPhone 13 Pro Max, iOS 27.2.1) a drag 4 points left of the line scrubbed.

## Change

The timeline has **one gesture**, on the timeline itself (`DragGesture(minimumDistance: 0)`). The
ruler, trim handles and playhead line take no touches (`allowsHitTesting(false)`); the clip strips
have no gesture (they stay hit-testable so VoiceOver can find them by touch). Each touch has one
outcome: once it has moved 3 points it is a drag, and where it started decides, once, what the drag
does; a touch that never moved that far is a tap and selects the strip under it:

- `StudioTimelineTouch` (new, pure, CoreGraphics only):
  - `target(at:selectedStrip:)` → `.scrub`, `.trimLeading` or `.trimTrailing`. On the selected clip,
    when it can be trimmed, a drag that starts within 22 points of an edge (44 points wide, centred
    on it) and inside the strip's height trims that edge. On a clip narrower than 44 points the two
    areas meet in its middle. Everywhere else it scrubs.
  - `stripFrame(...)`: where a clip's strip is for a playhead time and zoom (the same placement the
    view draws).
  - `clip(tappedAt:strips:)`: the strip a tap selects (the later one where a transition overlaps two).
  - `claims(translation:)` and `outcome(claimed:translation:)`: tap, drag or nothing. A claimed
    drag is never a tap (the first version ran a separate simultaneous tap gesture, and a short drag
    also fired it — review of #506).
  - `scrubTime(...)`: the playhead during a scrub — back by the drag's width at the zoom, held inside
    the timeline. `trimDeltaSeconds(...)`: a handle drag in source seconds at the clip's speed.
- `StudioTimelineView`: the gesture claims a drag after 3 points, asks `target` at its start location
  and keeps the answer, with that start location, in `@State` for the whole drag. `onEnded` reads
  what this touch claimed and clears it itself, so a trim commit never depends on the order in which
  a `@GestureState` resets (`@GestureState` only draws the handle's live offset). A drag the system
  cancels leaves its claim behind; the next touch starts elsewhere and replaces it. A scrub pauses and seeks through `vm.seek` (the same seek gate and
  clamping as before, from any row). A trim moves the handle live and is committed once on drag-end
  (one undo entry), as before. A tap selects the clip under it (`clip(tappedAt:strips:)`). The clip strip
  is no longer a `Button`; it is one accessibility element with the button trait and the select
  action, and keeps its label and VoiceOver trim actions. The playhead line keeps its label and
  adjustable action. The overlay bars in the lane keep their own drags and taps, which still win
  over the timeline's.

## Tests

- `StudioTimelineTouchTests` (new, SnappetTests, 23): the strip frame; the line at the clip's start
  is the leading handle; each handle's area is 44 points wide (in at ±22, out at ±23) and as tall as
  the strip (exact top and bottom edges); a handle area reaching 22 pt into the neighbouring strip;
  tap or drag (3 pt claims; a claimed short drag is never a tap; a still touch is a tap); the middle of the clip, the ruler (across its whole width, over the handles too) and the
  lane scrub; no trimmable selection → scrub; narrow clips; tap → strip (none on the ruler or lane,
  the later strip on an overlap); scrub mapping and clamping; trim delta at 1×, 2×, 0.5×.
- `StudioTimelineTouchUITests` (new, SnappetUITests, the HR timing seed's clip A):
  - `testADragInTheRulerScrubsAndSettles`: 150 points from the ruler moves the playhead 3 s, and it
    is unchanged a second later; then 25-point drags from 7 points along the ruler and 6 along the
    selected clip each move it half a second; a drag back from the ruler returns to 0 and stays;
    nothing is trimmed.
  - `testTheLeadingHandleTrimsWithThePlayheadAtTheClipStart`: at time 0, a 100-point drag starting on
    the playhead line 15 points above the strip's middle trims 2 s off the start (total 10 → 8 s) and
    the playhead stays at 0; undo brings it back. Then 50-point drags on the line at the middle and
    15 points below, and 15 points left and right of the line, each trim 1 s.
  - `testATapSelectsAndAShortDragNeverChangesTheSelection` (the whole session's Studio, three
    clips): a tap selects the first clip; a 6-point drag that starts 12 points over the second clip,
    inside the first clip's trailing handle area, trims 0.12 s off the first clip and leaves it
    selected (the second is not); the trailing handle trims 1 s; a tap selects the second clip; a
    6-point drag on the first clip scrubs and does not select it.
  - The playhead "settles" checks wait until the read-out has stopped changing (three equal reads
    0.3 s apart) instead of a fixed `sleep`.
- `LiveWorkoutStudioWalkthroughTests` step 11d now finds the clip by its label, taps it, checks it is
  selected, moves the playhead 2 s in, splits (one more clip) and undoes (back to the count before).
  Before, it looked for `timelineClip`, which the timeline's identifier hid, so the step never ran.
- Before the fix, with these tests: the ruler test failed (`a 25-point drag from the ruler at -100
  points … moves it half a second`: it moved 0). The trim test's first drag (on the line, 15 points
  above the middle) did not trim in the probe run.

### Runs (own simulator, iPhone 17 Pro, iOS 26.5)

- `StudioTimelineTouchUITests` + `StudioTimelineTouchTests` after the fix: all passed. The probe
  (removed before commit) after the fix: every drag from the ruler, the top of the ruler, the selected
  clip and the lane scrubbed (28 of 28).
- Gates: see the PR description (full unit suite; `StudioTimelineTouchUITests`,
  `StudioHRTimingUITests`, `LiveWorkoutStudioWalkthroughTests`, `StudioSelfCheckUITests`; device
  compile).

## Not done

- No phone run (this prompt is simulator-only). The phone's Found 5 was at 4 points left of the line;
  on the simulator the old code trimmed there, so the phone's exact hit is not reproduced — the fix
  removes the reason (the result no longer depends on which view is on top).
- `studioTimeline` was set on the plain timeline view, so XCUITest saw it on every element inside
  (`timelineClip`, `timelineTrimLeading` never matched). It is now on a container element
  (`accessibilityElement(children: .contain)`), so the children keep their own identifiers. The tests
  still find clips by label (`BEGINSWITH 'Video clip'`), which also tells which one is selected.

## Owed on device

1. Install this build on the phone. Studio → a clip.
2. **Drag the ruler**: drag sideways on the seconds row, from the middle and from near the ends.
   The playhead moves with the finger and stays where you let go. Do the same on the selected clip.
3. **Trim with the playhead at the start**: with the playhead at 0:00, drag the leading handle (on
   the white line, and just left of it) to the right. The clip's start is trimmed; the playhead
   does not move. Undo brings it back.
4. Tap a clip: it is selected. With a clip selected, a small drag (a few points) on its trailing
   handle where it hangs over the next clip trims the selected clip and does not select the next one.
   Tap the ruler: nothing is selected. Tap an overlay bar in the lane and drag it: the overlay moves,
   the playhead does not.
5. **VoiceOver**: explore the timeline by touch — each clip strip is found and read ("Video clip,
   10.0 seconds"), and the playhead is found. Double-tap a clip: it is selected ("…, selected").
   On the selected clip, the rotor's actions "Trim start / end half a second later / earlier" trim
   it. On the playhead, swipe up / down moves it ±1 s.
