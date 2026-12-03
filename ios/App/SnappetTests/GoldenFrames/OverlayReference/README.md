# Studio overlay reference (prompts 307, 319)

What today's Studio export draws for text, stickers, climb tags and the heart-rate tile, captured
on a phone. Prompts 310 and 311 move that drawing into the Studio compositor; their output is
compared with these frames, loosely (the two renderers will not agree pixel for pixel).

- **Captured** 2026-11-29 (01:14 UTC) on an iPhone 13 Pro Max (iPhone14,3, iOS 27.2.1), Debug
  build of `studio-v2` with prompts 307, 308, 320, 321 and 322, by the device UI test
  `StudioSelfCheckDeviceUITests.testCaptureOverlayReference` (prompt 319), which taps Settings →
  Developer → Studio render check → "Capture overlay reference" (prompt 304). It replaces the first
  capture of 2026-11-26 (prompt 307), whose sticker frame showed black boxes (fixed by prompt 308)
  and whose turned text went the wrong way (fixed by prompt 321).
- **Renderer**: `AVVideoCompositionCoreAnimationTool`, the export path before prompt 310 (the
  manifest's `renderer` string, "before prompt 305", was written when that move was planned as 305).
- **Files**: 11 frames (540×960 PNG) and `manifest.json`, exactly as the phone wrote them. The
  scenes are defined in `ios/App/Snappet/Features/WorkoutTracker/StudioOverlayReference.swift`.

| Scene | Frames | Shows |
|---|---|---|
| `ref-text` | 5, 15, 27 | Bold "REP PR"; at frame 15 "Second go" italic on a yellow highlight, turned 10° clockwise (falls to the right, as the editor shows it), at 80 %, from 0.3 s to 0.8 s |
| `ref-sticker` | 10 | A white star and an orange flame leaning left (−20°), as the editor shows them |
| `ref-climb-tag` | 10 | "Pinch Me · V5 · 40°" on a dark chip. One line only: the capture passes the tag's raw text, while the editor adds an "Attempt 2" line before a real export, so a two-line chip has no reference |
| `ref-hr-tile` | 3, 15, 27 | Glass hero tile, "152 BPM", zone-coloured chart |
| `ref-hr-tile-transition` | 10, 21, 35 | The tile across a 0.6 s dissolve between two clips; frame 21 is **wrong, see below** |

## Known wrong: `ref-hr-tile-transition-f021.png`

Frame 21 is 0.7 s, exactly where the first clip's tile hands over to the second's. Both tiles'
time windows include that instant, so both are drawn: the glass is darker and the chart has two
markers. Any other frame shows one tile; in a real export this is one frame at most. Since
prompt 325 the Core Animation export draws one tile on that frame as well (a tile's opacity
window ends just before its end time, not after it). The committed file was captured before that,
so it stays listed in `StudioOverlayReference.knownWrongFrames`: the next phone capture should
replace it, and then it comes off the list. Prompt 311's compositor must also draw exactly one
tile there. Frames 10 and 35 are the reference for the tile through a dissolve.

## How it is used (prompt 310)

`StudioOverlayReferenceComparisonTests` renders `ref-text`, `ref-sticker` and `ref-climb-tag`
through the compositor on the simulator (export and preview) and compares each element with these
frames: present or not, centre, bounding box, turn and colour (`StudioOverlayElementCompare`; the
tolerances and the measured numbers are in prompt 310). The climb tag is rendered with its raw text
for this, as captured. Since prompt 310 a new capture draws text, stickers and climb tags with the
compositor, so it is no longer a "before" picture for them: keep these files as the reference.

## Replacing the reference

Capture on a phone (the simulator draws no letters, and its manifest says it is not a
reference): run `StudioSelfCheckDeviceUITests/testCaptureOverlayReference` with
`TEST_RUNNER_SNAPPET_DEVICE_STUDIO=1`, pull the 12 files with
`xcrun devicectl device copy from --device <udid> --domain-type appDataContainer --domain-identifier com.snappet.app --source tmp/studio-overlay-reference --destination <dir>`,
copy them here, look at every PNG before committing, and say in the prompt why they changed.
`StudioOverlayReferenceCaptureTests` checks the folder is one whole phone capture.
