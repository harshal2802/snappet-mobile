# Studio overlay reference (prompts 307, 310, 311, 319)

What the Studio export draws for text, stickers, climb tags and the heart-rate tile, captured on
a phone. In this capture text, stickers and climb tags were drawn by the Studio compositor
(prompt 310) and the heart-rate tile by the Core Animation tool. Since prompt 311 the compositor
draws the tile too, so the six heart-rate frames here are the "before" pictures of that move. The
compositor's output on the simulator is compared with these frames, loosely (a phone and the
simulator do not agree pixel for pixel).

- **Captured** 2026-12-03 (04:30 UTC) on an iPhone 13 Pro Max (iPhone14,3, iOS 27.2.1), Debug
  build of `studio-v2` at `0693ea27` (with prompt 310), by the device UI test
  `StudioSelfCheckDeviceUITests.testCaptureOverlayReference` (prompt 319's fourth pass), which
  taps Settings → Developer → Studio render check → "Capture overlay reference" (prompt 304).
  This replaces the capture of 2026-11-29 (Core Animation tool for everything), as prompt 307's
  plan asked once the compositor draws the overlays.
- **Renderer** (the manifest's `renderer`): "StudioCompositor for text, stickers and climb tags
  (prompt 310); AVVideoCompositionCoreAnimationTool for the heart-rate tile".
- **Files**: 11 frames (540×960 PNG) and `manifest.json`, exactly as the phone wrote them. The
  scenes are defined in `ios/App/Snappet/Features/WorkoutTracker/StudioOverlayReference.swift`.

| Scene | Frames | Shows | Drawn by |
|---|---|---|---|
| `ref-text` | 5, 15, 27 | Bold "REP PR"; at frame 15 "Second go" italic on a yellow highlight, turned 10° clockwise (falls to the right, as the editor shows it), at 80 %, from 0.3 s to 0.8 s | compositor |
| `ref-sticker` | 10 | A white star and an orange flame leaning left (−20°), as the editor shows them. Correct: real symbols in their colours (the 2026-11-26 capture had black boxes, fixed by 308) | compositor |
| `ref-climb-tag` | 10 | "Pinch Me · V5 · 40°" on a dark chip. One line only: the capture passes the tag's raw text, while the editor adds an "Attempt 2" line before a real export, so a two-line chip has no reference (the golden scene `climb-tags` has one) | compositor |
| `ref-hr-tile` | 3, 15, 27 | Glass hero tile, "152 BPM", zone-coloured chart | Core Animation tool |
| `ref-hr-tile-transition` | 10, 21, 35 | The tile across a 0.6 s dissolve between two clips: one tile on every frame. Frame 21 is 0.7 s, exactly where the first clip's tile hands over to the second's | Core Animation tool |

## What changed from the 2026-11-29 capture

- **The six heart-rate frames are byte-identical**: the same tool drew them.
- **Text, sticker and climb-tag frames**: every element is in the same place, at the same size,
  turn and colour (white text 255,254,255 and the orange flame 255,165,0 in both). What changed is
  the video under them: **4–11 levels lighter** in every channel (the red quarter 207,73,67 →
  212,83,77; green 61,172,85 → 72,180,97; blue 70,105,207 → 78,113,211; yellow 220,187,70 →
  224,195,78), so about 90–97 % of the pixels differ, by 9–10 on average. A see-through plate
  over the video (the climb tag's) changes with it.
- **Why**: the compositor converts the source to the output the same way with or without
  overlays: the simulator's golden frames `cut-f010` (no overlay) and `text-f015` /
  `stickers-f010` have the lighter base too, and the phone's render check passes them. The
  darker base is the Core Animation tool's export (an `AVVideoCompositionCoreAnimationTool`
  export converts the video differently). So until prompt 311, an export with the heart-rate tile
  (tool) has a slightly darker video than one without; prompt 311 must make them the same
  (its acceptance criterion in `pdd/prompts/features/studio-review/PLAN.md`).

## No known-wrong frames

`StudioOverlayReference.knownWrongFrames` is empty. Frame 21 of the transition shows one tile
(since prompt 325 a tile's opacity window ends just before its end time), and so does the
compositor (prompt 311: a tile is shown over `[start, end)`, `StudioRenderPlan.hrTileShown`).

The heart-rate frames' video is the Core Animation tool's darker base (see above). The compositor
draws the same base with and without a tile (`StudioHRTileCompositorTests`), so the comparison
below measures the tile's own pixels, not the video under it.

## How it is used

`StudioOverlayReferenceComparisonTests` renders `ref-text`, `ref-sticker` and `ref-climb-tag`
through the compositor on the simulator (export and preview) and compares each element with these
frames: present or not, centre, bounding box, turn and colour (`StudioOverlayElementCompare`; the
tolerances are in prompt 310). The climb tag is rendered with its raw text for this, as captured.
`StudioHRTileReferenceComparisonTests` (prompt 311) does the same for `ref-hr-tile` and
`ref-hr-tile-transition`, with four elements: the card, the number's glyphs, the curve and the
chart's dot (the tolerances and measured numbers are in prompt 311).

**Owed (prompt 311):** a new phone capture. The tile is now the compositor's, and a new capture's
manifest says so (`StudioOverlayReference.renderer`). When it replaces these files, the six
heart-rate frames change (the compositor's tile, the lighter base) and the frozen `renderer` in
`testTheCommittedReferenceIsAWholePhoneCapture` changes with them.

## Replacing the reference

Capture on a phone (the simulator draws no letters, and its manifest says it is not a
reference): run `StudioSelfCheckDeviceUITests/testCaptureOverlayReference` with
`TEST_RUNNER_SNAPPET_DEVICE_STUDIO=1`, pull the 12 files with
`xcrun devicectl device copy from --device <udid> --domain-type appDataContainer --domain-identifier com.snappet.app --source tmp/studio-overlay-reference --destination <dir>`,
copy them here, look at every PNG before committing, and say in the prompt why they changed.
`StudioOverlayReferenceCaptureTests` checks the folder is one whole phone capture, and freezes the
manifest's `renderer` string: change it there with the capture.
