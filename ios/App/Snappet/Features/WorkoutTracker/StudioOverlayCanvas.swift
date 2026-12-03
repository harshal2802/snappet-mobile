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
struct StudioOverlayCanvas: View {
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
    /// The overlay the canvas draws itself (dragged or pinched); the compositor leaves it out.
    var liveOverlayID: UUID? = nil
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
    let onFrame: (UUID, CGPoint, CGSize) -> Void  // video PiP: normalized centre + size (0…1)
    let onBaseFrame: (CGPoint, CGSize) -> Void     // base-video collage frame: normalized centre + size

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
                ForEach(visibleOverlays) { overlay in
                    overlayView(overlay, rect: rect)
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
                            currentTime: currentTime, canvasPixels: pixels,
                            compositorDraws: compositorDrawsOverlays,
                            isLive: liveOverlayID == overlay.id,
                            onSelect: { onSelect(overlay.id) },
                            onMove: { onMove(overlay.id, $0) },
                            onScale: { onScale(overlay.id, $0) },
                            onLive: { onLiveEdit($0 ? overlay.id : nil) })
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
/// export gets. The chip is its hit box (the size of that drawing, from the same picture), its
/// selection outline, its gestures and its accessibility.
///
/// The chip draws the overlay itself, from the same `StudioOverlayRaster` picture the compositor
/// uses, only while it is dragged or pinched (`isLive`; the compositor leaves it out meanwhile, so
/// the finger moves it with no lag), when it is selected but the compositor shows it fainter than
/// 15 % (outside its window, or keyframed down: it stays grabbable), and when the preview has no
/// compositor drawing (`compositorDraws` off: no preview yet, or a refused composition). Live drag
/// feedback comes from a `@GestureState` offset; a pinch scales the picture live; both commit (one
/// model write) on gesture end.
private struct TextOverlayChip: View {
    let overlay: OverlayItem
    let rect: CGRect
    let selected: Bool
    /// The playhead in output seconds.
    let currentTime: Double
    /// The composition's canvas in pixels: the picture is scaled from it to the display rect.
    let canvasPixels: CGSize
    /// The preview's compositor draws this overlay at rest.
    let compositorDraws: Bool
    /// The canvas draws it: a drag or a pinch is on (or just ended).
    let isLive: Bool
    let onSelect: () -> Void
    let onMove: (CGPoint) -> Void
    let onScale: (Double) -> Void
    /// `true` when a drag or pinch starts, `false` when it ends.
    let onLive: (Bool) -> Void
    @GestureState private var dragTranslation: CGSize = .zero
    @GestureState private var magnify: CGFloat = 1

    var body: some View {
        let base = ClipEditGeometry.previewPoint(normalized: overlay.position, in: rect)
        chip
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityValue(overlay.content)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("studioOverlayChip")
            .position(x: base.x + dragTranslation.width, y: base.y + dragTranslation.height)
            .gesture(dragGesture(base: base))
            .simultaneousGesture(
                MagnifyGesture()
                    .updating($magnify) { v, s, _ in s = v.magnification }
                    .onChanged { _ in onLive(true) }
                    .onEnded { v in onScale(overlay.scale * v.magnification); onLive(false) }
            )
    }

    private func dragGesture(base: CGPoint) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($dragTranslation) { value, state, _ in state = value.translation }
            .onChanged { _ in
                if !selected { onSelect() }
                if !isLive { onLive(true) }
            }
            .onEnded { value in
                let dropped = CGPoint(x: base.x + value.translation.width,
                                      y: base.y + value.translation.height)
                onMove(ClipEditGeometry.normalizedPoint(fromPreview: dropped, in: rect))
                onLive(false)
            }
    }

    /// The overlay as the compositor lays it out on the canvas (the window is not cut here).
    private var layer: StudioRenderPlan.OverlayLayer? {
        StudioRenderPlan.overlayLayer(overlay, canvas: canvasPixels, totalDuration: 0)
    }

    /// The hit box and, when the chip draws, the picture; with the selection outline. Turned and
    /// pinched with the overlay.
    private var chip: some View {
        let picture = layer.flatMap { StudioOverlayRaster.picture(for: $0.look) }
        let k = canvasPixels.width > 0 ? rect.width / canvasPixels.width : 1
        let size = picture.map { CGSize(width: $0.size.width * k, height: $0.size.height * k) }
            ?? CGSize(width: 44, height: 44)
        return ZStack {
            if let picture, drawsItself {
                Image(decorative: picture.cgImage, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .opacity(canvasOpacity)
            } else {
                Color.clear
            }
            if selected {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(SnappetColor.workout, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            }
        }
        .frame(width: max(24, size.width), height: max(24, size.height))
        .rotationEffect(.degrees(overlay.rotationDegrees))
        .scaleEffect(magnify)
    }

    /// The overlay's opacity at the playhead, the compositor's rule (`overlayOpacity`).
    private var compositorOpacity: Double {
        layer.map { StudioRenderPlan.overlayOpacity($0, at: currentTime) } ?? 0
    }

    /// Whether the canvas draws the overlay itself rather than leaving it to the compositor.
    private var drawsItself: Bool {
        isLive || !compositorDraws || (selected && compositorOpacity < 0.15)
    }

    /// The opacity the canvas draws with: the overlay's own at the playhead (keyframes included),
    /// held at a legible 15 % while selected so it stays grabbable.
    private var canvasOpacity: Double {
        let o = StudioGeometry.value(of: overlay.opacityKeyframes, at: currentTime, default: overlay.opacity)
        return selected ? max(0.15, o) : o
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
