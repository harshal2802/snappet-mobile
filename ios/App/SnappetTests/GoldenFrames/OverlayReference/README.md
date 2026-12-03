# Studio overlay reference (prompts 307, 310, 311, 319)

What the Studio export draws for text, stickers, climb tags and the heart-rate tile, captured on
a phone. Since prompt 311 the Studio compositor draws all of them; no Core Animation tool is left in
a Studio export. The compositor's output on the simulator is compared with these frames, loosely (a
phone and the simulator do not agree pixel for pixel).

- **Captured** 2026-12-03 (22:07 UTC) on an iPhone 13 Pro Max (iPhone14,3, iOS 27.2.1), Debug
  build of `studio-v2` at `d3d0e145` (with prompt 311), by the device UI test
  `StudioSelfCheckDeviceUITests.testCaptureOverlayReference` (prompt 319's fifth pass), which taps
  Settings → Developer → Studio render check → "Capture overlay reference" (prompt 304). It
  replaces the capture of the same day's 04:30 UTC (fourth pass), whose heart-rate frames were
  still the Core Animation tool's, as that capture's README said was owed.
- **Renderer** (the manifest's `renderer`): "StudioCompositor for text, stickers, climb tags and
  the heart-rate tile (prompt 311)".
- **Files**: 11 frames (540×960 PNG) and `manifest.json`, exactly as the phone wrote them. The
  scenes are defined in `ios/App/Snappet/Features/WorkoutTracker/StudioOverlayReference.swift`.

| Scene | Frames | Shows | Drawn by |
|---|---|---|---|
| `ref-text` | 5, 15, 27 | Bold "REP PR"; at frame 15 "Second go" italic on a yellow highlight, turned 10° clockwise (falls to the right, as the editor shows it), at 80 %, from 0.3 s to 0.8 s | compositor |
| `ref-sticker` | 10 | A white star and an orange flame leaning left (−20°), as the editor shows them. Correct: real symbols in their colours (the 2026-11-26 capture had black boxes, fixed by 308) | compositor |
| `ref-climb-tag` | 10 | "Pinch Me · V5 · 40°" on a dark chip. One line only: the capture passes the tag's raw text, while the editor adds an "Attempt 2" line before a real export, so a two-line chip has no reference (the golden scene `climb-tags` has one) | compositor |
| `ref-hr-tile` | 3, 15, 27 | Glass hero tile, "152 BPM", zone-coloured chart; the chart's dot moves along the curve (left at 3, middle at 15, right at 27) | compositor |
| `ref-hr-tile-transition` | 10, 21, 35 | The tile across a 0.6 s dissolve between two clips: one tile on every frame. Frame 21 is 0.7 s, exactly where the first clip's tile hands over to the second's | compositor |

## What changed from the 04:30 UTC capture

- **Text, sticker and climb-tag frames: byte-identical** (the same compositor drew them).
- **The six heart-rate frames**: the tile is the compositor's now. By eye it has the same place,
  size, number, curve and dot position, and frame 21 still shows exactly one tile. The video under
  it is **4–12 levels lighter** in every channel (the red quarter 207,73,67 → 212,83,77; yellow
  220,187,70 → 224,195,78; blue 70,105,207 → 78,113,211; green 61,172,85 → 72,180,97), so about
  95 % of the pixels differ, by about 10 on average; the glass over it is 8–14 levels lighter with
  it. That is the compositor's base, the same as in the text frames: the Core Animation tool's
  export drew the video darker (prompt 319's fourth pass). Prompt 311's acceptance criterion holds
  on the phone: the base is the same with and without a tile (`StudioHRTileCompositorTests`, phone:
  brightness 119.55 / 119.54, mean difference 0.064).

## No known-wrong frames

`StudioOverlayReference.knownWrongFrames` is empty. Frame 21 of the transition shows one tile
(since prompt 325 a tile's opacity window ends just before its end time), and so does the
compositor (prompt 311: a tile is shown over `[start, end)`, `StudioRenderPlan.hrTileShown`).

## How it is used

`StudioOverlayReferenceComparisonTests` renders `ref-text`, `ref-sticker` and `ref-climb-tag`
through the compositor on the simulator (export and preview) and compares each element with these
frames: present or not, centre, bounding box, turn and colour (`StudioOverlayElementCompare`; the
tolerances are in prompt 310). The climb tag is rendered with its raw text for this, as captured.
`StudioHRTileReferenceComparisonTests` (prompt 311) does the same for `ref-hr-tile` and
`ref-hr-tile-transition`, with four elements: the card, the number's glyphs, the curve and the
chart's dot (the tolerances are in prompt 311).

## Replacing the reference

Capture on a phone (the simulator draws no letters, and its manifest says it is not a
reference): run `StudioSelfCheckDeviceUITests/testCaptureOverlayReference` with
`TEST_RUNNER_SNAPPET_DEVICE_STUDIO=1`, pull the 12 files with
`xcrun devicectl device copy from --device <udid> --domain-type appDataContainer --domain-identifier com.snappet.app --source tmp/studio-overlay-reference --destination <dir>`,
copy them here, look at every PNG before committing, and say in the prompt why they changed.
`StudioOverlayReferenceCaptureTests` checks the folder is one whole phone capture, and freezes the
manifest's `renderer` string: change it there with the capture.
