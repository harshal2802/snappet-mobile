# Prompt: The Studio's heart-rate tile starts as the Clips feed draws it

**File**: pdd/prompts/features/studio-review/331-ios-studio-tile-from-feed-style.md
**Created**: 2026-12-07
**Project type**: Native iOS feature (Swift / SwiftUI): code lands in this repo.
**Chain**: `studio-review/PLAN.md`, a follow-up to prompt 163 (the Clips overlay style) and 311 (the
compositor's tile). Built on `studio-v2` (e9d0cc42, after #515).
**Context**: `pdd/context/project.md`, `pdd/context/conventions.md`, `pdd/context/decisions.md`

## Goal

The user saw that the heart-rate tile looks different in the Clips feed than in the Studio. Their
rule (2026-12-07): "by default use the feed's look, but it should be overwritable by Studio edits."

When the Studio's tile is switched on for a project with no tile, it starts from the user's Clips
feed default (`ClipOverlayStyle.hrTile`: design, stats, chart, zone colouring, transparency) at the
place a post draws it. After that the Studio's edits are the session's tile and win everywhere by
the existing precedence.

## Context the implementer needs

- `ClipOverlayStyle` (`Features/Feed/ClipOverlayStyle.swift`) is the feed default, saved as one
  `ClipOverlayDefaults` row from the Clips toolbar's ✎ sheet; with no row the feed uses
  `.builtIn` (Broadcast scorebug at the bottom). Posts place a design by `posterSize` / `hAlign`
  and the edge with the poster's inset (`placed` is the share's copy of that).
- `StudioEditorViewModel.toggleHROverlay` made `HRTile.make(template: .hero)` with
  `HROverlayConfig.default` and ignored the feed default.
- The editor gets its `ModelContext` in its initializer (the view passes the environment's;
  tests pass an in-memory one). That is the dependency path for the default: no singleton.

### Precedence, checked (no change needed)

- **Feed posts, inline player, fullscreen, "Share with heart rate":** `ClipsFeedView.payloads` and
  the fullscreen closure call `style.tile(sessionTile: sessionHRTile[sessionID], restHR:)`;
  `sessionHRTile` is each Studio project's `hrOverlay?.tile`, so a session styled in the Studio
  wins, then the default, then (inside `ClipHROverlay.make`) the built-in when nothing would draw.
  The share renders from the same payload, placed by `ClipOverlayStyle.placed`. The Studio tile's
  design and stats win; its place in the Studio does not (posts place by design, prompt 163).
- **Baked clips:** `ClipHROverlay.make` returns nil for `isBaked` (and for reels), so the feed,
  fullscreen and share draw no live tile over a video whose tile is in its pixels. No double tile.
- **Highlight reels: the precedence does NOT hold.** `ReelViewModel.styleTile` calls
  `style.tile(sessionTile: nil, …)`: the reel preview and burn always use the feed default and
  never the session's Studio tile. Left as it is in this prompt (see Open).

## Decided behaviour

- `ClipOverlayStyle.studioFrame(_:edge:canvasAspect:)` (pure): the post's placement of a design
  on a canvas of the Studio's aspect, as the tile's normalized centre + size. The size is held to
  the Studio tile's legibility floor (`HRTile.minWidth` / `minHeight`) before it is placed, so a
  floored design (HUD pill on 9:16: 44 pt is under 0.09 of the height) still hugs its edge and
  side. Where nothing is floored it equals `placed` exactly (tested for every design, both edges,
  9:16, 1:1, 16:9).
- `ClipOverlayStyle.studioStartTile(canvasAspect:restHR:)` (pure): `tile(sessionTile: nil,
  restHR:)` (the feed's tile, HRR off with no resting HR) with a new id, at `studioFrame`.
- `toggleHROverlay`, switching on: `ClipOverlayDefaults.style(in: context)
  .studioStartTile(canvasAspect: previewRatio, restHR: hrRestHR)`. Switching off clears the tile as
  before; on again reads the default again. A project that already has a tile is never touched.
- **No defaults row: the feed's own fallback, the built-in Broadcast scorebug at the bottom**, not
  the old hero card. The user's rule is "use the feed's look", and with no row the feed shows
  Broadcast. Recorded in `decisions.md`.
- The UI-test seeds (`StudioHRTimingSeed`, and `StudioDevicePhotosSeed`'s Studio session) save a
  feed default of the hero card at the top. It differs from the built-in in design and edge, so
  the UI test sees the tile start from the feed default; hero is also the tile the timing and
  drag/resize tests were written for, so they keep it.

### Review of #519 (2026-12-07)

- **Important: the climb tag landed inside the default band.** With no feed default the tile is the
  Broadcast band against the bottom edge, and `addClimbNameOverlay` put the tag at y 0.85, inside it, in
  the preview and the export. Fixed with the pure `StudioTileTagLayout`, which both add paths call: the
  one being added moves clear of the other, vertically (a tag above a lower tile or below an upper one;
  a tile above the tags in the lower half or below them in the upper half). The tag's height is
  estimated from its font share, scale and lines, and the attempt line is counted while it is off.
  Tested on 9:16, 1:1 and 16:9 in both orders (`StudioTileTagLayoutTests`).
- A tile whose chart is on starts at least `minHeightWithChart` tall (no jump on the first chart toggle).
- `testAProjectsOwnTileIsUntouched` now reopens the editor after the default changes, then checks that
  off and on takes the newest default.
- Recorded: HRR off is frozen into the tile when there is no resting HR at switch-on.

## Output

- `ClipOverlayStyle.studioFrame`, `studioStartTile`.
- `StudioEditorViewModel.toggleHROverlay` starts from the feed default.
- `StudioHRTimingSeed.feedOverlayStyle` / `insertFeedOverlayStyle(into:)`; both seeds save it;
  `StudioHRTimingDebugView` gains `studioDebug.tile` ("hero 0.29,0.12" / "none").
- Comments in `HRTile.swift` no longer call hero the default.
- `docs/knowledge-graph/data.js`: `clips-overlay-style`, `clips-overlay-defaults`, `hr-tile`, and a
  `studio-editor → clips-overlay-defaults` edge.

## Acceptance criteria

- [x] With no feed default, the Studio's new tile is Broadcast at the bottom band, the feed's look.
- [x] With a feed default, the new tile has its design, stats, zone colouring, transparency, and
  the post's place on the project's aspect.
- [x] A project's own tile is not changed by the default (before or after the default changes).
- [x] The mapping is pure and unit-tested; it matches `placed` where no floor applies.
- [x] Simulator UI test: the seed's hero-at-top default → the tile starts as hero in the top half.
- [x] No golden image changes: the golden scenes build their tiles directly and do not use the toggle.

## Test plan

1. `ClipOverlayStyleTests` (pure): `testStudioFrameIsWhereThePostDrawsItForEveryDesign`,
   `testStudioFrameOfTheBuiltInBandOnAPortraitCanvas`, `testAFlooredDesignStillHugsItsEdge`,
   `testStudioStartTileIsTheFeedsTileAtThePostsPlace`.
2. `StudioTileFromFeedStyleTests` (view model, in-memory store): no row → Broadcast band; a saved
   hudPill-at-top default on a square project → its design, opacity, zone colouring, stats and
   frame, and again after off/on; HRR follows the loaded resting HR; a project's own tile stays.
   `StudioTileTagLayoutTests`: the pure rule, and the editor in both orders on 9:16, 1:1, 16:9.
3. `StudioHRTimingSeedTests.testTheSeedsFeedDefaultIsAHeroCardAtTheTop`.
4. `StudioHRTimingUITests` (simulator): `unbakedClipReadsOffsetPlusTime` asserts
   `studioDebug.tile` is hero with a centre in the top half; the drag/resize test runs on that tile.
5. The other suites that switch the tile on (`StudioHRTileCompositorTests`, `ClipBakePlanTests`,
   `BakedClipHRTimeTests`, `ClipHRStudioHarness` users) now get Broadcast; they assert bpm and
   windows, not the design.

## Open

- **Highlight reels ignore the Studio tile** (`ReelViewModel.styleTile` passes `sessionTile: nil`),
  against the precedence comment in `ClipOverlayStyle`. Making the reel read the session's Studio
  tile is a separate change (reel preview + burn, and which project when a session has several
  scoped ones); left for the lead to decide.
- The feed places a Studio-styled tile by its design, not where it was dragged in the Studio
  (prompt 163). Unchanged here.

## Results

See the PR.
