# Studio overlay reference (prompts 307, 319)

What today's Studio export draws for text, stickers, climb tags and the heart-rate tile, captured
on a phone. Prompts 310 and 311 move that drawing into the Studio compositor; their output is
compared with these frames, loosely (the two renderers will not agree pixel for pixel).

- **Captured** 2026-11-29 (19:34 UTC) on an iPhone 13 Pro Max (iPhone14,3, iOS 27.2.1), Debug
  build of `studio-v2` at `33418cad` (prompts 307, 308, 319–328), by the device UI test
  `StudioSelfCheckDeviceUITests.testCaptureOverlayReference` (prompt 319), which taps Settings →
  Developer → Studio render check → "Capture overlay reference" (prompt 304). Ten of its eleven
  frames are pixel-identical to the capture made earlier that day (01:14 UTC, with 308 and 321);
  frame 21 of the transition changed, now one tile (prompt 325). The first capture, of 2026-11-26
  (prompt 307), had black boxes for stickers (fixed by 308) and turned text the wrong way (321).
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
| `ref-hr-tile-transition` | 10, 21, 35 | The tile across a 0.6 s dissolve between two clips: one tile on every frame. Frame 21 is 0.7 s, exactly where the first clip's tile hands over to the second's |

## No known-wrong frames

`StudioOverlayReference.knownWrongFrames` is empty. Frame 21 of the transition used to show two
tiles (both time windows included the handover instant: darker glass, two chart markers). Since
prompt 325 a tile's opacity window ends just before its end time, and this capture shows one tile
there: the glass at frame 21 has the same pixels as at frame 10. Prompt 311's compositor must also
draw exactly one tile there.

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
