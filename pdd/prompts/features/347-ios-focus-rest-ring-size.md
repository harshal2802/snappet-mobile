# Prompt: The rest ring in focus mode is the hold timer's size (prompt 347)

**File**: pdd/prompts/features/347-ios-focus-rest-ring-size.md
**Created**: 2026-12-25
**Project type**: Native iOS feature (Swift / SwiftUI): code lands in this repo.
**Chain**: after 342–346 on `feat/routine-play-upgrades`. First of three fixes from the owner's phone test.
**Context**: `pdd/context/project.md`, `pdd/context/conventions.md`, `pdd/context/decisions.md`
**Schema**: none.

## Goal

On the phone test (2026-12-25) the owner asked: "why does rest timer ring looks smaler then rest of the
exercises". In focus mode the hold timer's ring is 260 pt with a 14 pt stroke, and a rest shows the pager's
rest ring, 150 pt with an 8 pt stroke. The ring shrinks when a rest starts and grows back for the next set.
Make the rest ring in focus mode the size of the hold timer's.

## Context the implementer needs

- `FreeformPlayerView.focusHero` shows `HoldTimerPanel(ringSize: 260)` for a simple timed drill, and the
  pager's own hero otherwise. During a rest that hero is `RestHeroView` (`QuickSessionPagerViews.swift`),
  whose ring is a fixed 150 pt.
- `HoldTimerPanel` draws a 14 pt stroke and digits at 0.26 of the diameter.
- The pager's rest ring must not change: it shares its page with the media shelf, record button and ledger.

## Approach

- `RestRing` (pure, in `RoutineFocus.swift`): `pagerSize` 150, `focusSize` 260, `size(focusOn:)`,
  `stroke(forSize:)` (8 pt at 150, 14 pt at 260) and `digitSize(forSize:)` (38 pt at 150, 0.26 of the diameter
  above it).
- `RestHeroView` takes `ringSize` (default `RestRing.pagerSize`) and draws its frame, stroke and digits from it.
- `FreeformPlayerView.restHero` passes `RestRing.size(focusOn: focusOn)`; `focusHero` passes
  `RestRing.focusSize` to `HoldTimerPanel` in place of the literal 260, so the two cannot drift.

## Output

- Change: `RoutineFocus.swift` (`RestRing`), `QuickSessionPagerViews.swift` (`RestHeroView`),
  `FreeformPlayerView.swift`
- Unit: `SnappetTests/RoutineFocusTests.swift` (three tests on `RestRing`)
- `docs/knowledge-graph/data.js`, `pdd/context/decisions.md`, `pdd/context/project.md`

## Acceptance

- [ ] In focus mode a rest's ring is as large as the hold timer's, with the same stroke.
- [ ] On the normal view the rest ring is as it was (150 pt, 8 pt stroke, 38 pt digits).
- [ ] Phone: run a ramped drill with a rest in focus mode; the ring does not change size between set and rest.
