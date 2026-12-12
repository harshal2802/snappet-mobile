import SwiftUI

/// The **WYSIWYG overlay editing layer** drawn on top of the studio preview — the edits/CapCut
/// pattern. Since prompt 310 the preview's VIDEO shows the text, stickers and climb tags: the Studio
/// compositor draws them into the frame, the same pixels the export gets. So each text / sticker /
/// climb-name overlay is here only as its **hit box** (the size of that drawing), its selection
/// outline and its drag + pinch gestures; the chip draws the overlay itself only while it is being
/// dragged or pinched (from the same picture the compositor uses, so it looks the same) or when no
/// compositor is drawing (see `TextOverlayChip`). A `.video` (picture-in-picture) overlay is
/// composited into the player underneath too, so its chip is a draggable + corner-resizable **frame
/// outline** (you see the real PiP through it). The **base video** can likewise be framed into a
/// collage cell, shown here as a labelled "Main" frame. While any frame moves/resizes,
/// rule-of-thirds **alignment guides** are drawn and the frame **snaps** to them (when enabled).
///
/// Correctness: a chip/frame is placed against the **displayed video rect** (the aspect-fit area
/// inside the player, via `ClipEditGeometry.displayRect`) using the SAME normalized values the export
/// reads — so what you place is what renders.
struct StudioOverlayCanvas<Tile: View>: View {
    let overlays: [OverlayItem]
    /// Canvas width:height (e.g. 9/16) — the preview video rect this layer aligns to.
    let ratio: CGFloat
    let selectedID: UUID?
    /// The playhead in output seconds — TIME-GATES the overlay chips like the compositor (each
    /// overlay's hit box is there only while `startSec ≤ currentTime ≤ endSec`); the SELECTED overlay
    /// always is, so a just-added / off-segment tag stays draggable (prompt 12 STEP 4).
    let currentTime: Double
    /// The composition's canvas in pixels (`StudioEditorViewModel.previewCanvasSize`), or `nil`
    /// before a preview is built (a 1080-wide canvas of `ratio` is assumed then).
    var canvasPixels: CGSize? = nil
    /// Whether the preview's compositor draws the text, stickers and climb tags (prompt 310). When
    /// it does not, the chips draw them, as before.
    var compositorDrawsOverlays = false
    /// The overlay being dragged or pinched; the compositor leaves it out.
    var liveOverlayID: UUID? = nil
    /// The overlay the view model has handed to the canvas to draw (see `TextOverlayChip`).
    var canvasDrawnOverlayID: UUID? = nil
    /// The timeline's length (a window that reaches the end is shown on the last frame).
    var totalDuration: Double = 0
    /// Whether a moving/resizing frame snaps to the alignment grid (drives the live guide lines too).
    let snapEnabled: Bool
    /// The main video's collage frame (normalized centre + size), or `nil` when it fills the canvas.
    let baseFrame: StudioFrameRect?
    /// Oriented source aspect (w/h) per source `localIdentifier` — locks a frame's corner-resize to its
    /// footage so the outline hugs the aspect-fit video (no letterbox). Missing → free per-axis resize.
    let sourceAspects: [String: CGFloat]
    /// The base video's source aspect (locks the "Main" frame's resize), or `nil` if unresolved.
    let baseAspect: CGFloat?
    let onSelect: (UUID?) -> Void
    let onMove: (UUID, CGPoint) -> Void           // text/sticker/climbName: normalized 0…1 centre
    let onScale: (UUID, Double) -> Void           // text/sticker/climbName: font scale (pinch)
    /// A text/sticker/climbName drag or pinch started (its id) or ended (`nil`).
    var onLiveEdit: (UUID?) -> Void = { _ in }
    /// A text/sticker/climbName corner resize started (`true`) or ended (`false`): one undo step
    /// per drag (`StudioEditorViewModel.beginGesture` / `endGesture`, prompt 329).
    var onResizeGesture: (Bool) -> Void = { _ in }
    let onFrame: (UUID, CGPoint, CGSize) -> Void  // video PiP: normalized centre + size (0…1)
    let onBaseFrame: (CGPoint, CGSize) -> Void     // base-video collage frame: normalized centre + size

    /// The heart-rate tile's editor frame (prompt 329), drawn in this layer so the stacking is one
    /// order: the empty canvas (tap to deselect), then the tile, then the overlays, with the
    /// selected one on top. An item that is not selected takes no touch outside its own box.
    var tileSelected = false
    @ViewBuilder var tile: () -> Tile

    /// Guide lines reported live by the active frame gesture (cleared on end).
    @State private var activeGuides: [StudioGridLayout.Guide] = []

    /// Overlays shown at the current playhead. A `.video` (PiP) is composited into the player itself,
    /// so its editable frame is always shown; a text/sticker/climb-name chip is there only while the
    /// playhead is inside its `[startSec, endSec]` window (a small epsilon tolerates touching slot
    /// boundaries). The SELECTED overlay always is, so a just-added / off-segment tag stays draggable.
    private var visibleOverlays: [OverlayItem] {
        let eps = 0.05
        return overlays.filter { ov in
            ov.kind == .video || ov.id == selectedID
                || (currentTime >= ov.startSec - eps && currentTime <= ov.endSec + eps)
        }
    }

    /// The canvas the overlays are laid out on, in pixels.
    private var pixels: CGSize {
        if let canvasPixels, canvasPixels.width > 0, canvasPixels.height > 0 { return canvasPixels }
        return CGSize(width: 1080, height: (1080 / max(0.01, ratio)).rounded())
    }

    var body: some View {
        GeometryReader { geo in
            let rect = ClipEditGeometry.displayRect(ratio: ratio, in: geo.size)
            ZStack {
                // Tapping empty canvas deselects (so the selection ring / delete affordance clears).
                Color.clear.contentShape(Rectangle())
                    .onTapGesture { onSelect(nil) }
                AlignmentGuides(guides: activeGuides, rect: rect)
                // Base-video collage frame (under the overlays) — always interactive when present.
                if let bf = baseFrame {
                    ResizableFrame(center: bf.center, size: bf.size, rect: rect, selected: true,
                                   snapEnabled: snapEnabled, label: "Main", contentAspect: baseAspect,
                                   onSelect: {}, onFrame: { onBaseFrame($0, $1) },
                                   onGuides: { activeGuides = $0 })
                        .accessibilityIdentifier("studioBaseFrame")
                }
                // Over the overlays (as before) unless one is selected; above everything when it
                // is selected itself.
                tile()
                    .zIndex(tileSelected ? 3 : 1)
                ForEach(visibleOverlays) { overlay in
                    overlayView(overlay, rect: rect)
                        // The selected overlay's corner handles reach out past its box: keep them
                        // above the tile and the other overlays.
                        .zIndex(overlay.id == selectedID ? 2 : 0)
                }
            }
        }
        .allowsHitTesting(true)
    }

    @ViewBuilder private func overlayView(_ overlay: OverlayItem, rect: CGRect) -> some View {
        if overlay.kind == .video {
            ResizableFrame(center: overlay.position, size: overlay.pipSize, rect: rect,
                           selected: overlay.id == selectedID, snapEnabled: snapEnabled,
                           label: nil, contentAspect: sourceAspects[overlay.content],
                           onSelect: { onSelect(overlay.id) },
                           onFrame: { onFrame(overlay.id, $0, $1) },
                           onGuides: { activeGuides = $0 })
        } else {
            TextOverlayChip(overlay: overlay, rect: rect, selected: overlay.id == selectedID,
                            currentTime: currentTime, totalDuration: totalDuration, canvasPixels: pixels,
                            compositorDraws: compositorDrawsOverlays,
                            isLive: liveOverlayID == overlay.id,
                            canvasDrawn: canvasDrawnOverlayID == overlay.id,
                            onSelect: { onSelect(overlay.id) },
                            onMove: { onMove(overlay.id, $0) },
                            onScale: { onScale(overlay.id, $0) },
                            onLive: { onLiveEdit($0 ? overlay.id : nil) },
                            onResizeGesture: onResizeGesture)
        }
    }
}

/// The rule-of-thirds / centre guide lines drawn over the display rect while a frame is being placed.
private struct AlignmentGuides: View {
    let guides: [StudioGridLayout.Guide]
    let rect: CGRect

    var body: some View {
        ZStack {
            ForEach(Array(guides.enumerated()), id: \.offset) { _, g in
                switch g.axis {
                case .vertical:
                    Rectangle().fill(SnappetColor.workout.opacity(0.9)).frame(width: 1, height: rect.height)
                        .position(x: rect.minX + g.position * rect.width, y: rect.midY)
                case .horizontal:
                    Rectangle().fill(SnappetColor.workout.opacity(0.9)).frame(width: rect.width, height: 1)
                        .position(x: rect.midX, y: rect.minY + g.position * rect.height)
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// The four corners of a frame, relative to its centre.
private enum FrameCorner: CaseIterable {
    case topLeading, topTrailing, bottomLeading, bottomTrailing
    /// x = -1 leading / +1 trailing, y = -1 top / +1 bottom.
    var x: CGFloat { (self == .topTrailing || self == .bottomTrailing) ? 1 : -1 }
    var y: CGFloat { (self == .bottomLeading || self == .bottomTrailing) ? 1 : -1 }
}

/// A draggable + corner-resizable **frame outline** — the shared implementation for a picture-in-
/// picture cell and the base-video collage cell (the real video shows through the player beneath; this
/// is just the editable frame). Crucially the outline **and all four handles track the gesture live**
/// (corner-drag and pinch), so the box always matches where the video will land; the model is written
/// once on gesture end. `label` shows a caption ("Main") for the base frame; `nil` shows the PiP icon.
private struct ResizableFrame: View {
    let center: CGPoint        // committed normalized centre (0…1)
    let size: CGSize           // committed normalized size (0…1 per axis)
    let rect: CGRect
    let selected: Bool
    let snapEnabled: Bool
    let label: String?
    /// Source aspect (screen w/h) to lock corner-resize to, so the frame keeps the footage aspect and
    /// the aspect-fit video fills it edge-to-edge. `nil` → free per-axis resize.
    let contentAspect: CGFloat?
    let onSelect: () -> Void
    let onFrame: (CGPoint, CGSize) -> Void
    let onGuides: ([StudioGridLayout.Guide]) -> Void

    @GestureState private var dragTranslation: CGSize = .zero   // move the whole frame
    @GestureState private var magnify: CGFloat = 1               // pinch-scale
    /// Live corner-resize state. Using `@GestureState` (not `@State`) is what keeps it flicker-free:
    /// it's bound to the gesture's lifecycle, and — crucially — the gesture-hosting handles stay
    /// anchored at the COMMITTED size (below), so a handle never moves out from under the finger and
    /// re-fires its own gesture. That round-trip (a `@State` driven from the handle's gesture feeding
    /// back into the handle's position) was the resize flicker.
    @GestureState private var cornerDrag: CornerDrag?

    private struct CornerDrag: Equatable { var corner: FrameCorner; var translation: CGSize }

    /// Committed frame size in points (× the live pinch) — the STABLE anchor the handles sit at.
    private var committedSizePts: CGSize {
        CGSize(width: max(8, rect.width * size.width * magnify),
               height: max(8, rect.height * size.height * magnify))
    }
    /// The live resized frame (centre + size, in points) while a corner is dragged — VISUAL only.
    private var liveFramePts: (center: CGPoint, size: CGSize)? {
        cornerDrag.map { resizedFrame(corner: $0.corner, translation: $0.translation).pts }
    }

    var body: some View {
        let committedCenter = ClipEditGeometry.previewPoint(normalized: center, in: rect)
        let outline = liveFramePts ?? (center: committedCenter, size: committedSizePts)
        ZStack {
            // The box outline resizes live but hosts NO gesture, so it can't feed back into the drag.
            // Drawn offset from the committed centre so the opposite corner stays put as it grows.
            boxOutline(size: outline.size)
                .offset(x: outline.center.x - committedCenter.x,
                        y: outline.center.y - committedCenter.y)
            if selected { cornerHandles }
        }
        .contentShape(Rectangle())
        .position(x: committedCenter.x + dragTranslation.width,
                  y: committedCenter.y + dragTranslation.height)
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($dragTranslation) { value, state, _ in state = value.translation }
                .onChanged { value in
                    if !selected { onSelect() }
                    onGuides(liveGuides(translation: value.translation))
                }
                .onEnded { value in
                    let dropped = CGPoint(x: committedCenter.x + value.translation.width,
                                          y: committedCenter.y + value.translation.height)
                    onFrame(ClipEditGeometry.normalizedPoint(fromPreview: dropped, in: rect), size)
                    onGuides([])
                }
        )
        .simultaneousGesture(
            MagnifyGesture()
                .updating($magnify) { v, s, _ in s = v.magnification }
                .onEnded { v in
                    onFrame(center, CGSize(width: clampSide(size.width * v.magnification),
                                           height: clampSide(size.height * v.magnification)))
                }
        )
    }

    /// The box rectangle + dashed selection outline + label/icon, sized to `size` (points). Hosts no
    /// gesture, so resizing it live can't disturb the corner drag.
    @ViewBuilder private func boxOutline(size: CGSize) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(.white.opacity(0.9), lineWidth: 2)
                .background(RoundedRectangle(cornerRadius: 6).fill(.white.opacity(0.04)))
                .overlay {
                    if let label {
                        Text(label).font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(.black.opacity(0.35), in: Capsule())
                    } else {
                        Image(systemName: "rectangle.on.rectangle").font(.caption2)
                            .foregroundStyle(.white.opacity(0.8))
                    }
                }
            if selected {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(SnappetColor.workout, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            }
        }
        .frame(width: size.width, height: size.height)
    }

    /// Guides for the frame's centre as it's being dragged (so the snap lines preview live).
    private func liveGuides(translation: CGSize) -> [StudioGridLayout.Guide] {
        guard snapEnabled else { return [] }
        let centerPt = ClipEditGeometry.previewPoint(normalized: center, in: rect)
        let dropped = CGPoint(x: centerPt.x + translation.width, y: centerPt.y + translation.height)
        let c = ClipEditGeometry.normalizedPoint(fromPreview: dropped, in: rect)
        return StudioGridLayout.snap(center: c, size: size).guides
    }

    private func clampSide(_ v: Double) -> Double { min(1, max(0.1, v)) }

    /// Clamp a normalized size into [0.1, 1] on both axes **while preserving its w:h ratio** (so the
    /// aspect-locked frame doesn't distort when it hits a canvas edge).
    private func clampedAspectSize(_ s: CGSize) -> CGSize {
        var w = s.width, h = s.height
        if w > 1 { h *= 1 / w; w = 1 }
        if h > 1 { w *= 1 / h; h = 1 }
        if w < 0.1 { h *= 0.1 / w; w = 0.1 }
        if h < 0.1 { w *= 0.1 / h; h = 0.1 }
        return CGSize(width: min(1, max(0.1, w)), height: min(1, max(0.1, h)))
    }

    // MARK: Corner resize handles (gesture hosts anchored at the committed size → no feedback loop)

    private var cornerHandles: some View {
        let s = committedSizePts
        return ZStack {
            ForEach(FrameCorner.allCases, id: \.self) { corner in
                Circle()
                    .fill(SnappetColor.workout)
                    .frame(width: 14, height: 14)
                    .overlay(Circle().stroke(.white, lineWidth: 1.5))
                    .position(x: (s.width / 2) * corner.x + s.width / 2,
                              y: (s.height / 2) * corner.y + s.height / 2)
                    // Only the dragged dot follows the finger; its committed anchor never moves, so the
                    // gesture's translation stays stable (this is the standard draggable pattern).
                    .offset(cornerDrag?.corner == corner ? cornerDrag!.translation : .zero)
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 1)
                            .updating($cornerDrag) { v, state, _ in
                                state = CornerDrag(corner: corner, translation: v.translation)
                            }
                            .onChanged { v in
                                guard snapEnabled else { return }
                                let r = resizedFrame(corner: corner, translation: v.translation)
                                onGuides(StudioGridLayout.snap(center: r.centerNorm, size: r.sizeNorm).guides)
                            }
                            .onEnded { v in
                                let r = resizedFrame(corner: corner, translation: v.translation)
                                onFrame(r.centerNorm, r.sizeNorm); onGuides([])
                            }
                    )
            }
        }
        .frame(width: s.width, height: s.height)
    }

    /// Resize from a corner with the opposite corner fixed. Returns the new frame as normalized
    /// (centre + size, for commit / guides) AND in points (for the live outline). Locks to
    /// `contentAspect` when set so the box keeps the footage aspect and hugs the aspect-fit video.
    private func resizedFrame(corner: FrameCorner, translation: CGSize)
        -> (centerNorm: CGPoint, sizeNorm: CGSize, pts: (center: CGPoint, size: CGSize)) {
        let baseCenter = ClipEditGeometry.previewPoint(normalized: center, in: rect)
        let halfW = rect.width * size.width / 2, halfH = rect.height * size.height / 2
        let fixed = CGPoint(x: baseCenter.x - corner.x * halfW, y: baseCenter.y - corner.y * halfH)
        let dragged = CGPoint(x: baseCenter.x + corner.x * halfW + translation.width,
                              y: baseCenter.y + corner.y * halfH + translation.height)
        var newW = abs(dragged.x - fixed.x), newH = abs(dragged.y - fixed.y)
        if let r = contentAspect, r > 0 {
            if newW >= newH * r { newH = newW / r } else { newW = newH * r }
        }
        let sizeNorm = contentAspect != nil
            ? clampedAspectSize(CGSize(width: newW / rect.width, height: newH / rect.height))
            : CGSize(width: clampSide(newW / rect.width), height: clampSide(newH / rect.height))
        let sizePts = CGSize(width: max(8, sizeNorm.width * rect.width),
                             height: max(8, sizeNorm.height * rect.height))
        let signX: CGFloat = dragged.x >= fixed.x ? 1 : -1
        let signY: CGFloat = dragged.y >= fixed.y ? 1 : -1
        let centerPts = CGPoint(x: fixed.x + signX * sizePts.width / 2,
                                y: fixed.y + signY * sizePts.height / 2)
        let centerNorm = ClipEditGeometry.normalizedPoint(fromPreview: centerPts, in: rect)
        return (centerNorm, sizeNorm, (centerPts, sizePts))
    }
}

/// One draggable + pinch-resizable text/sticker/climb-name overlay (prompt 310). At rest it draws
/// NOTHING: the preview's compositor draws the overlay into the video frame, the same pixels the
/// export gets. The chip is its hit box (the size of that drawing, at least 24 pt a side), its
/// selection outline, its gestures and its accessibility.
///
/// The chip draws the overlay itself, from the same `StudioOverlayRaster` picture at its own size:
/// - while the view model hands it to the canvas (`canvasDrawn`: from the first rendered frame
///   without it during a drag or pinch, to the first rendered frame with it back after the drop),
///   and during a drag or pinch once it has moved (it is then away from the compositor's copy);
/// - when no compositor draws (`compositorDraws` off: no preview yet, or a refused composition);
/// - when it is selected and the compositor draws it under 15 % (outside its window, keyframed
///   down): only enough on top to make 15 % together (`canvasTopUpOpacity`), so it stays grabbable.
/// A plain tap selects; only a real movement (over `dragThreshold`) is a drag. Live drag feedback
/// comes from a `@GestureState` offset; a pinch scales the picture live (no new picture is drawn
/// until it ends); both commit (one model write) on gesture end.
///
/// A selected chip shows the four corner handles the heart-rate tile has (`StudioCornerHandle`,
/// prompt 329): dragging one scales the overlay about its centre (`StudioCornerResize.overlayScale`,
/// the Size slider's 0.5…3), live like a pinch, and commits once on release inside one undo step
/// (`onResizeGesture`). The handles' touch targets reach out past the box, so a small text can be
/// resized without a pinch.
private struct TextOverlayChip: View {
    let overlay: OverlayItem
    let rect: CGRect
    let selected: Bool
    /// The playhead in output seconds.
    let currentTime: Double
    /// The timeline's length, so a window that reaches the end is read as the compositor reads it.
    let totalDuration: Double
    /// The composition's canvas in pixels: the picture is scaled from it to the display rect.
    let canvasPixels: CGSize
    /// The preview's compositor draws this overlay at rest.
    let compositorDraws: Bool
    /// A drag or pinch of this overlay is on.
    let isLive: Bool
    /// The view model has handed this overlay to the canvas.
    let canvasDrawn: Bool
    let onSelect: () -> Void
    let onMove: (CGPoint) -> Void
    let onScale: (Double) -> Void
    /// `true` when a drag or pinch starts, `false` when it ends.
    let onLive: (Bool) -> Void
    /// `true` when a corner resize starts, `false` when it ends.
    let onResizeGesture: (Bool) -> Void
    @GestureState private var dragTranslation: CGSize = .zero
    @GestureState private var magnify: CGFloat = 1
    /// The corner being dragged and how far (screen points).
    @GestureState private var cornerDrag: CornerDrag?
    /// A corner resize was reported started and not yet ended.
    @State private var cornerResizeReported = false

    private struct CornerDrag: Equatable { var corner: StudioCornerResize.Corner; var translation: CGSize }

    /// A touch that moves less than this is a tap (points).
    static let dragThreshold = 3.0

    var body: some View {
        let base = ClipEditGeometry.previewPoint(normalized: overlay.position, in: rect)
        // Once a body pass: the chip and its four handles read the same live sizes (prompt 333).
        let sizes = liveSizes(chipSizes)
        ZStack {
            chip(sizes)
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
                .accessibilityLabel(accessibilityLabel)
                .accessibilityValue(overlay.content)
                .accessibilityAddTraits(selected ? .isSelected : [])
                // VoiceOver's "Select" action selects it, which shows its (adjustable) corner handles.
                .studioCanvasSelectAction(selected: selected, onSelect)
                .accessibilityIdentifier("studioOverlayChip")
                .position(x: base.x + dragTranslation.width, y: base.y + dragTranslation.height)
                .gesture(dragGesture(base: base))
                .simultaneousGesture(
                    MagnifyGesture()
                        .updating($magnify) { v, s, _ in s = v.magnification }
                        .onChanged { _ in if !isLive { onLive(true) } }
                        .onEnded { v in onScale(overlay.scale * v.magnification); onLive(false) }
                )
            // Siblings of the chip, not inside its content shape, so their touch targets can
            // reach past the box.
            if selected {
                ForEach(StudioCornerResize.Corner.allCases, id: \.self) { corner in
                    cornerHandle(corner, center: CGPoint(x: base.x + dragTranslation.width,
                                                         y: base.y + dragTranslation.height),
                                 sizes: sizes)
                }
            }
        }
        .onChange(of: cornerDrag == nil) { _, idle in
            // A cancelled corner drag has no `onEnded`: end it here, after any `onEnded` of this
            // update has committed the scale.
            guard idle else { return }
            DispatchQueue.main.async { endCornerResize() }
        }
    }

    /// The hit box and the drawn picture's size at the committed scale (points).
    private var chipSizes: (draw: CGSize, hit: CGSize) {
        StudioRenderPlan.chipSizes(picture: pictureSize(of: overlay), displayScale: displayScale)
    }

    /// Display points per canvas pixel.
    private var displayScale: Double { canvasPixels.width > 0 ? rect.width / canvasPixels.width : 1 }

    /// The compositor's picture of `item` in canvas pixels, measured without drawing (a Size-slider
    /// tick never rasterises on the main thread).
    private func pictureSize(of item: OverlayItem) -> CGSize {
        let look = StudioRenderPlan.overlayLayer(item, canvas: canvasPixels, totalDuration: totalDuration)?.look
        return look.flatMap { StudioOverlayRaster.pictureSize(for: $0) } ?? .zero
    }

    /// The drawn picture at `scale` (points). A text's picture has a margin that does not scale
    /// (its shadow), so it is not proportional to the scale; `StudioCornerResize` measures it to
    /// make the box's corner, not the text, follow the finger.
    private func drawSize(atScale scale: Double) -> CGSize {
        var item = overlay
        item.scale = scale
        return StudioRenderPlan.chipSizes(picture: pictureSize(of: item), displayScale: displayScale).draw
    }

    /// The scale a corner drag of `corner` by `translation` gives.
    private func cornerScale(_ corner: StudioCornerResize.Corner, translation: CGSize) -> Double {
        StudioCornerResize.overlayScale(from: overlay.scale, corner: corner, rotationDegrees: overlay.rotationDegrees,
                                        translation: translation, measure: drawSize(atScale:))
    }

    /// The hit box and drawn size now (`StudioCornerResize.liveSizes`): during a corner drag or
    /// a pinch they follow the gesture, else they are the committed ones. Worked out once a body
    /// pass (prompt 333) and handed to the chip and its four handles: a corner drag's scale
    /// measures the text's box at several scales.
    private func liveSizes(_ sizes: (draw: CGSize, hit: CGSize)) -> (draw: CGSize, hit: CGSize) {
        var corner: (factor: Double, box: CGSize)?
        if let d = cornerDrag, overlay.scale > 0 {
            let scaled = cornerScale(d.corner, translation: d.translation)
            corner = (scaled / overlay.scale, drawSize(atScale: scaled))
        }
        return StudioCornerResize.liveSizes(committed: sizes, cornerResize: corner, magnify: magnify,
                                            minimumHitSide: StudioRenderPlan.minimumHitSide)
    }

    /// One corner's handle, on the corner of the (turned, live) hit box around `center`.
    /// `sizes` are the live ones (`liveSizes`).
    private func cornerHandle(_ corner: StudioCornerResize.Corner, center: CGPoint,
                              sizes: (draw: CGSize, hit: CGSize)) -> some View {
        let live = StudioCornerResize.cornerVector(corner, size: sizes.hit, rotationDegrees: overlay.rotationDegrees)
        let point = CGPoint(x: center.x + live.dx, y: center.y + live.dy)
        return StudioCornerHandle(corner: corner, rotationDegrees: overlay.rotationDegrees,
                                  accessibilityLabel: "Resize \(kindName), \(corner.name) corner",
                                  accessibilityIdentifier: "studioOverlayCorner",
                                  onAdjust: { grow in onScale(StudioCornerResize.steppedScale(overlay.scale, grow: grow)) })
            .position(StudioCornerResize.touchCenter(cornerAt: point, corner, rotationDegrees: overlay.rotationDegrees))
            .highPriorityGesture(
                // Global: the handle moves with the scale it drives, so a local translation would
                // feed back into itself.
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .updating($cornerDrag) { v, st, _ in st = CornerDrag(corner: corner, translation: v.translation) }
                    .onChanged { _ in beginCornerResize() }
                    .onEnded { v in
                        onScale(cornerScale(corner, translation: v.translation))
                        endCornerResize()
                    }
            )
    }

    private func beginCornerResize() {
        guard !cornerResizeReported else { return }
        cornerResizeReported = true
        onResizeGesture(true)          // the undo transaction first: the scale lands inside it
        if !isLive { onLive(true) }
    }

    private func endCornerResize() {
        guard cornerResizeReported else { return }
        cornerResizeReported = false
        onLive(false)
        onResizeGesture(false)
    }

    private func dragGesture(base: CGPoint) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($dragTranslation) { value, state, _ in state = value.translation }
            .onChanged { value in
                if !selected { onSelect() }
                if !isLive, Self.isDrag(value.translation) { onLive(true) }
            }
            .onEnded { value in
                // A tap selects only: it neither moves the overlay nor hands it to the canvas.
                if Self.isDrag(value.translation) {
                    let dropped = CGPoint(x: base.x + value.translation.width,
                                          y: base.y + value.translation.height)
                    onMove(ClipEditGeometry.normalizedPoint(fromPreview: dropped, in: rect))
                }
                onLive(false)
            }
    }

    private static func isDrag(_ translation: CGSize) -> Bool {
        hypot(translation.width, translation.height) > dragThreshold
    }

    /// The overlay as the compositor lays it out on the canvas.
    private var layer: StudioRenderPlan.OverlayLayer? {
        StudioRenderPlan.overlayLayer(overlay, canvas: canvasPixels, totalDuration: totalDuration)
    }

    /// The hit box and, when the chip draws, the picture at its own size; with the selection
    /// outline, at the live sizes (`liveSizes`). Turned and pinched with the overlay.
    private func chip(_ sizes: (draw: CGSize, hit: CGSize)) -> some View {
        let look = layer?.look
        let opacity = canvasOpacity
        return ZStack {
            if opacity > 0.001, let look,
               let picture = StudioOverlayRaster.cachedPicture(for: look) ?? StudioOverlayRaster.picture(for: look) {
                Image(decorative: picture.cgImage, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: sizes.draw.width, height: sizes.draw.height)
                    .opacity(opacity)
            }
            if selected {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(SnappetColor.workout, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            }
        }
        .frame(width: sizes.hit.width, height: sizes.hit.height)
        .rotationEffect(.degrees(overlay.rotationDegrees))
    }

    /// The overlay's own opacity at the playhead (keyframes included), the compositor's rule.
    private var compositorOpacity: Double {
        layer.map { StudioRenderPlan.overlayOpacity($0, at: currentTime) } ?? 0
    }

    /// Whether the canvas, not the compositor, is the one drawing the overlay now.
    private var ownsDrawing: Bool {
        let moved = dragTranslation != .zero || magnify != 1 || cornerDrag != nil
        return canvasDrawn || (isLive && moved) || !compositorDraws
    }

    /// What the canvas draws the overlay with (0 = not drawn).
    private var canvasOpacity: Double {
        let own = StudioGeometry.value(of: overlay.opacityKeyframes, at: currentTime, default: overlay.opacity)
            * (layer.map { StudioRenderPlan.fadeEnvelope($0, at: currentTime) } ?? 1)   // prompt 330
        if ownsDrawing {
            return selected ? max(StudioRenderPlan.selectedMinimumOpacity, own) : own
        }
        // Once a drag or pinch has started the feed hides it: the compositor's share is going to
        // nothing, so the canvas gives the whole 15 % at once (no faint dip before it moves).
        let compositorShare = isLive ? 0 : compositorOpacity
        return selected ? StudioRenderPlan.canvasTopUpOpacity(compositorOpacity: compositorShare) : 0
    }

    /// The overlay kind in a handle's label ("Resize text, top-right corner").
    private var kindName: String {
        switch overlay.kind {
        case .climbName: return "climb name"
        case .sticker:   return "sticker"
        case .video:     return "picture-in-picture"
        case .text:      return "text"
        }
    }

    /// VoiceOver label for the chip — names the overlay kind so the WYSIWYG layer is navigable (#79).
    private var accessibilityLabel: String {
        switch overlay.kind {
        case .climbName: return "Climb name overlay"
        case .sticker:   return "Sticker overlay"
        case .video:     return "Picture-in-picture overlay"
        case .text:      return "Text overlay"
        }
    }
}
