import SwiftUI

/// The edits/CapCut **scrubbable timeline**: clip strips laid out left-to-right by output duration, a
/// **fixed centre playhead**, a time ruler, tap-to-select, and **drag-to-trim** handles on the
/// selected clip. Dragging anywhere else — ruler, strips, lane — scrubs (seeks the preview + moves the
/// playhead); during playback the strip auto-advances because it's offset by `vm.currentTime`. The
/// playhead always reads the time under the centre line, so timecode ↔ timeline ↔ preview stay in sync.
///
/// Touches (prompt 324): one gesture on the timeline itself; `StudioTimelineTouch` says whether a
/// touch is a tap or a drag, from where a drag started whether it trims or scrubs, and which strip a
/// tap selects. The ruler, strips, handles and playhead line have no gestures. Only the overlay bars
/// have gestures of their own.
///
/// Trimming is committed **once on drag-end** (live handle feedback is view-local), so there's one
/// undo entry + one preview rebuild per trim. Thumbnails are a device-only follow-up — strips are
/// coloured placeholders for now (the sim has no Photos either way).
struct StudioTimelineView: View {
    @Bindable var vm: StudioEditorViewModel

    /// Horizontal zoom: screen points per output second. `zoomPps` is the committed level; a live
    /// pinch multiplies it via `pinchScale`. Clamped 12…200 pt/s. Everything (offset, strip widths,
    /// ruler) reads `pps`, so the whole timeline zooms together.
    @State private var zoomPps: CGFloat = 50
    @GestureState private var pinchScale: CGFloat = 1
    private var pps: CGFloat { min(200, max(12, zoomPps * pinchScale)) }
    private let trackHeight: CGFloat = 56
    private let rulerHeight: CGFloat = 18
    /// Lane below the clips showing each overlay's on-screen window (drag to move, handles to trim).
    private let overlayLaneHeight: CGFloat = 30

    /// The drag in progress, decided once from where it started (prompt 324).
    private enum ActiveDrag: Equatable {
        /// Moving the playhead; `startTime` is where it was when the drag began.
        case scrub(startTime: Double)
        /// Trimming one edge of the selected clip; `dx` is the drag so far (live feedback).
        case trim(clipID: UUID, leading: Bool, dx: CGFloat)
    }
    /// A drag that has moved far enough to be one (`StudioTimelineTouch.claims`), with where it
    /// started. Set and cleared only by the drag's own `onChanged` / `onEnded`. A drag the system
    /// cancels gets no `onEnded`; what it left here is replaced by the next drag, which starts
    /// somewhere else (a different `start`).
    private struct ClaimedDrag: Equatable {
        let start: CGPoint
        var kind: ActiveDrag
    }
    @State private var claimed: ClaimedDrag?
    /// True while a finger is down for the timeline's drag; resets by itself on a cancel. Used only
    /// to draw a trim handle's live offset, never to decide or commit anything.
    @GestureState private var dragging = false

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let offsetX = w / 2 - CGFloat(vm.currentTime) * pps
            ZStack(alignment: .topLeading) {
                Color(white: 0.08)
                content(offsetX: offsetX)
                // Centre playhead — doubles as the VoiceOver scrubber: swipe up/down seeks ±1 s,
                // since the drag-to-scrub gesture is invisible to VoiceOver (#79). It takes no
                // touches (prompt 324): drawn over everything, it used to send a drag that started
                // on it — over the leading trim handle when the playhead is at the clip's start — to
                // the scrub.
                Rectangle().fill(.white).frame(width: 2)
                    .shadow(color: .black.opacity(0.6), radius: 1)
                    .position(x: w / 2, y: geo.size.height / 2)
                    .allowsHitTesting(false)
                    .accessibilityElement()
                    .accessibilityLabel("Playhead")
                    .accessibilityValue("\(timecodeLabel(vm.currentTime)) of \(timecodeLabel(vm.totalDuration))")
                    .accessibilityAdjustableAction { direction in
                        vm.seek(to: vm.currentTime + (direction == .increment ? 1 : -1))
                    }
            }
            .contentShape(Rectangle())
            .gesture(timelineDrag(width: w))
            .simultaneousGesture(
                MagnifyGesture()
                    .updating($pinchScale) { v, s, _ in s = v.magnification }
                    .onEnded { v in zoomPps = min(200, max(12, zoomPps * v.magnification)) }
            )
        }
        .frame(height: rulerHeight + trackHeight + overlayLaneHeight + 28)
        .clipped()
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 10) {
                Button { zoomPps = max(12, zoomPps * 0.8) } label: { Image(systemName: "minus.magnifyingglass") }
                    .accessibilityIdentifier("timelineZoomOut")
                Button { zoomPps = min(200, zoomPps * 1.25) } label: { Image(systemName: "plus.magnifyingglass") }
                    .accessibilityIdentifier("timelineZoomIn")
            }
            .font(.footnote).foregroundStyle(.white.opacity(0.85))
            .padding(6).background(.black.opacity(0.35), in: Capsule()).padding(6)
        }
    }

    // MARK: Content (ruler + clip strips), shifted so currentTime sits under the playhead

    @ViewBuilder private func content(offsetX: CGFloat) -> some View {
        let placed = vm.placedClips
        ZStack(alignment: .topLeading) {
            // The ruler and the strips have no gestures: the timeline's own drag reads where a touch
            // is (prompt 324). The strips stay hit-testable, so VoiceOver can find them by touch; with
            // no gesture of their own, a touch on them still reaches the timeline's drag.
            ruler
                .frame(height: rulerHeight)
                .allowsHitTesting(false)
            ForEach(placed, id: \.clip.id) { p in
                clipStrip(p)
                    .offset(x: CGFloat(p.startSec) * pps, y: rulerHeight + 4)
            }
            ForEach(vm.timelineOverlays) { ov in
                // A tag bound to a clip on the timeline is timed by that clip's slot at render, not by
                // its stored window, so the end of the timeline does not cut it (prompt 297).
                let timedByClip = ov.clipID.map { id in placed.contains { $0.clip.id == id } } ?? false
                OverlayBar(overlay: ov, pps: pps, height: overlayLaneHeight,
                           selected: ov.id == vm.selectedOverlayID,
                           total: timedByClip ? nil : vm.totalDuration,
                           drawn: vm.drawnWindow(for: ov),
                           onSelect: { vm.selectOverlay(ov.id) },
                           onCommit: { start, end in vm.setOverlayTimeRange(ov.id, start: start, end: end) })
                    .offset(x: CGFloat(ov.startSec) * pps, y: rulerHeight + trackHeight + 12)
            }
        }
        .offset(x: offsetX)
    }

    private var ruler: some View {
        let total = max(1, Int(vm.totalDuration.rounded(.up)))
        return ZStack(alignment: .topLeading) {
            ForEach(0...total, id: \.self) { s in
                VStack(spacing: 2) {
                    Rectangle().fill(.white.opacity(0.3))
                        .frame(width: 1, height: s % 5 == 0 ? 8 : 4)
                    if s % 5 == 0 {
                        Text("\(s)s").font(.caption2).foregroundStyle(.white.opacity(0.5))
                    }
                }
                .offset(x: CGFloat(s) * pps)
            }
        }
    }

    // MARK: One clip strip (selectable; trim handles when selected)

    @ViewBuilder private func clipStrip(_ p: StudioGeometry.PlacedClip) -> some View {
        let selected = p.clip.id == vm.selectedClipID
        let width = max(8, CGFloat(p.durationSec) * pps)
        // A clip whose video is not on this phone is marked (prompt 302): "iCloud" or "Missing".
        let media = vm.mediaStatus(of: p.clip)
        let mediaLabel = StudioMediaPlan.timelineLabel(for: media)
        // No gesture of its own (prompt 324): the timeline's tap selects it and the timeline's drag
        // trims or scrubs (`StudioTimelineTouch`). As a button it took a drag that started on it,
        // or in the part of the ruler just above it, and that drag never scrubbed.
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 6)
                .fill(p.clip.isPhoto ? Color.orange.opacity(0.35)
                      : Color(white: mediaLabel == nil ? 0.22 : 0.12))
            HStack(spacing: 4) {
                if let mediaLabel {
                    Image(systemName: media == .inCloud ? "icloud" : "questionmark.circle").font(.caption2)
                    Text(mediaLabel).font(.caption2.weight(.bold)).lineLimit(1)
                } else {
                    Image(systemName: p.clip.isPhoto ? "photo" : "video").font(.caption2)
                    if p.clip.filter != .none {
                        Text(p.clip.filter.display).font(.caption2.weight(.bold))
                    }
                }
            }
            .foregroundStyle(mediaLabel == nil ? Color.white.opacity(0.8) : Color.yellow)
            .padding(.leading, 8)
        }
        .frame(width: width, height: trackHeight)
        .overlay {
            if mediaLabel != nil {
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color.yellow.opacity(0.8), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(SnappetColor.workout, lineWidth: selected ? 2.5 : 0))
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { vm.select(p.clip.id) }
        // No trim handles while the clip's source length is not known (prompt 303).
        .overlay(alignment: .leading) { if selected && vm.canTrim(p.clip) { handle(p, edge: .leading) } }
        .overlay(alignment: .trailing) { if selected && vm.canTrim(p.clip) { handle(p, edge: .trailing) } }
        .accessibilityIdentifier("timelineClip")
        // Meaningful label + (when selected & trimmable) trim actions in the rotor, so a VoiceOver
        // user who can't drag the handles can still trim (#79).
        .accessibilityLabel("\(p.clip.isPhoto ? "Photo" : "Video") clip, \(String(format: "%.1f", p.durationSec)) seconds\(StudioMediaPlan.accessibilityNote(for: media).map { ", \($0)" } ?? "")\(selected ? ", selected" : "")")
        .accessibilityHint(selected ? "" : "Double-tap to select")
        .modifier(ClipTrimActions(enabled: selected && vm.canTrim(p.clip), clip: p, vm: vm))
    }

    private enum Edge { case leading, trailing }

    private func handle(_ p: StudioGeometry.PlacedClip, edge: Edge) -> some View {
        var drag: CGFloat = 0
        if dragging, case .trim(let id, let leading, let dx) = claimed?.kind,
           id == p.clip.id, leading == (edge == .leading) {
            drag = dx
        }
        return TrimHandle(edge: edge == .leading ? .leading : .trailing, drag: drag)
    }

    /// The selected clip's strip in the timeline's coordinates, when it shows trim handles.
    private func trimmableStrip(width: CGFloat) -> (clipID: UUID, frame: CGRect)? {
        guard let p = vm.placedClips.first(where: { $0.clip.id == vm.selectedClipID }),
              vm.canTrim(p.clip) else { return nil }
        let frame = StudioTimelineTouch.stripFrame(
            startSec: p.startSec, durationSec: p.durationSec, currentTime: vm.currentTime,
            pointsPerSecond: pps, timelineWidth: width, top: rulerHeight + 4, height: trackHeight)
        return (p.clip.id, frame)
    }

    /// A tap on a clip's strip selects it; a tap anywhere else on the timeline does nothing.
    private func selectClip(tappedAt point: CGPoint, width: CGFloat) {
        let strips = vm.placedClips.map { p in
            (id: p.clip.id, frame: StudioTimelineTouch.stripFrame(
                startSec: p.startSec, durationSec: p.durationSec, currentTime: vm.currentTime,
                pointsPerSecond: pps, timelineWidth: width, top: rulerHeight + 4, height: trackHeight))
        }
        if let id = StudioTimelineTouch.clip(tappedAt: point, strips: strips) { vm.select(id) }
    }

    /// Trim one edge of the selected clip by a drag of `dx` points — once, on drag-end.
    private func commitTrim(clipID: UUID, leading: Bool, dx: CGFloat) {
        guard clipID == vm.selectedClipID,
              let p = vm.placedClips.first(where: { $0.clip.id == clipID }) else { return }
        let deltaSec = StudioTimelineTouch.trimDeltaSeconds(dragX: dx, pointsPerSecond: pps, speed: p.clip.speed)
        if leading {
            vm.trimSelected(startSeconds: p.clip.trimStart + deltaSec, endSeconds: nil)
        } else {
            let end = p.clip.trimEnd ?? vm.sourceDuration(of: p.clip)
            vm.trimSelected(startSeconds: nil, endSeconds: end + deltaSec)
        }
    }

    /// "m:ss" for the VoiceOver playhead value (#79).
    private func timecodeLabel(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded()))
        return "\(s / 60):" + String(format: "%02d", s % 60)
    }

    // MARK: The timeline's one gesture: trim a handle, scrub, or tap (prompt 324)

    /// One touch, one outcome (`StudioTimelineTouch.outcome`). Once the finger has moved
    /// `claimDistance` it is a drag, and where it started decides, once, what the drag does: inside
    /// a trim handle's 44 pt touch area it trims that edge, anywhere else — ruler, strips, lane — it
    /// scrubs. A touch that never moved that far is a tap and selects the strip under it. A drag is
    /// never also a tap, so a short trim nudge cannot change the selection. The overlay bars in the
    /// lane keep their own drags and taps, which win over this gesture.
    private func timelineDrag(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($dragging) { _, down, _ in down = true }
            .onChanged { value in
                // Left over from a drag the system cancelled (no onEnded): this is a new touch.
                if let c = claimed, c.start != value.startLocation { claimed = nil }
                if claimed == nil {
                    guard StudioTimelineTouch.claims(translation: value.translation) else { return }
                    let strip = trimmableStrip(width: width)
                    let target = StudioTimelineTouch.target(at: value.startLocation, selectedStrip: strip?.frame)
                    if let strip, target != .scrub {
                        claimed = ClaimedDrag(start: value.startLocation,
                                              kind: .trim(clipID: strip.clipID, leading: target == .trimLeading, dx: 0))
                    } else {
                        claimed = ClaimedDrag(start: value.startLocation, kind: .scrub(startTime: vm.currentTime))
                        vm.pause()
                    }
                }
                switch claimed?.kind {
                case .scrub(let start):
                    vm.seek(to: StudioTimelineTouch.scrubTime(
                        startTime: start, dragX: value.translation.width, pointsPerSecond: pps,
                        total: vm.totalDuration))
                case .trim(let id, let leading, _):
                    claimed?.kind = .trim(clipID: id, leading: leading, dx: value.translation.width)
                case nil:
                    break
                }
            }
            .onEnded { value in
                // What this touch claimed, read here and cleared here — not by the gesture state's reset.
                let mine = claimed.flatMap { $0.start == value.startLocation ? $0.kind : nil }
                claimed = nil
                switch StudioTimelineTouch.outcome(claimed: mine != nil, translation: value.translation) {
                case .tap:
                    selectClip(tappedAt: value.startLocation, width: width)
                case .drag:
                    if case .trim(let id, let leading, _) = mine {
                        commitTrim(clipID: id, leading: leading, dx: value.translation.width)
                    }
                case .nothing:
                    break
                }
            }
    }
}

/// One overlay's on-screen window as a draggable bar in the timeline lane: drag the body to move the
/// whole window (keeping its length), or the leading/trailing edges to change start / end. Times are
/// committed **once on drag-end** (live feedback is view-local) — one undo entry per gesture.
///
/// `total` is the length of the timeline (prompt 297; `nil` when the overlay is timed by its clip).
/// The bar is drawn over the overlay's whole STORED window, but only the part inside the timeline is
/// drawn at full strength — the part past the end is dimmed, because the render leaves it out
/// (`StudioGeometry.clampedToTimeline`). Drags are limited by it too: the bar can't be moved to where
/// none of it plays, and its end can't be dragged past the end of the timeline.
private struct OverlayBar: View {
    let overlay: OverlayItem
    let pps: CGFloat
    let height: CGFloat
    let selected: Bool
    let total: Double?
    /// The window the overlay is drawn in (`StudioEditorViewModel.drawnWindow`); `nil` = not drawn.
    let drawn: (start: Double, end: Double)?
    let onSelect: () -> Void
    let onCommit: (_ start: Double, _ end: Double) -> Void

    @GestureState private var moveBy: CGFloat = 0

    private var length: Double { max(0.2, overlay.endSec - overlay.startSec) }

    var body: some View {
        let width = max(10, CGFloat(length) * pps)
        // Follows the live move, so the dimmed part grows/shrinks as the bar is dragged over the end.
        let liveStart = max(0, overlay.startSec + Double(moveBy / pps))
        let played = CGFloat(StudioGeometry.playedFraction(
            start: liveStart, end: liveStart + length, total: total))
        ZStack(alignment: .leading) {
            if played < 1 {
                RoundedRectangle(cornerRadius: 5)
                    .fill(barColor.opacity(selected ? 0.35 : 0.22))
            }
            RoundedRectangle(cornerRadius: 5)
                .fill(barColor.opacity(selected ? 0.9 : 0.6))
                .frame(width: width * played)
            fadeRamps(width: width)
            HStack(spacing: 3) {
                Image(systemName: icon).font(.caption)
                Text(label).font(.caption.weight(.medium)).lineLimit(1)
            }
            .foregroundStyle(.white).padding(.horizontal, 6)
            if selected { keyframeMarks(width: width) }
        }
        .frame(width: width, height: height)
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(.white, lineWidth: selected ? 1.5 : 0))
        .offset(x: moveBy)
        .onTapGesture { onSelect() }
        .highPriorityGesture(
            DragGesture(minimumDistance: 3)
                .updating($moveBy) { v, s, _ in s = v.translation.width }
                .onChanged { _ in if !selected { onSelect() } }
                .onEnded { v in
                    commit(.move, bySeconds: Double(v.translation.width / pps))
                }
        )
        .overlay(alignment: .leading) { if selected { edge(.leading, width: width) } }
        .overlay(alignment: .trailing) { if selected { edge(.trailing, width: width) } }
        .accessibilityIdentifier("timelineOverlayBar")
    }

    /// The Fade in / Fade out (prompt 330) as dark wedges over the bar's ends: the part above the
    /// ramp is the part not yet (or no longer) shown. Fitted to the window as the render fits them.
    ///
    /// Placed over the window the overlay is DRAWN in (`drawn`: cut to the end of the timeline, a
    /// climb tag's clip slot), in the bar's own coordinates (its origin is the stored start), so
    /// the fade out's wedge ends where the video's fade ends.
    private func fadeRamps(width: CGFloat) -> some View {
        let window = drawn ?? (overlay.startSec, overlay.startSec)
        let fades = StudioOverlayFade.lengths(fadeIn: overlay.fadeInSec, fadeOut: overlay.fadeOutSec,
                                              windowSec: window.end - window.start)
        let x0 = CGFloat(window.start - overlay.startSec) * pps
        let x1 = CGFloat(window.end - overlay.startSec) * pps
        let fadeIn = CGFloat(fades.fadeIn) * pps, fadeOut = CGFloat(fades.fadeOut) * pps
        return Path { p in
            if fadeIn > 0 {
                p.move(to: CGPoint(x: x0, y: 0))
                p.addLine(to: CGPoint(x: x0 + fadeIn, y: 0))
                p.addLine(to: CGPoint(x: x0, y: height))
                p.closeSubpath()
            }
            if fadeOut > 0 {
                p.move(to: CGPoint(x: x1, y: 0))
                p.addLine(to: CGPoint(x: x1 - fadeOut, y: 0))
                p.addLine(to: CGPoint(x: x1, y: height))
                p.closeSubpath()
            }
        }
        .fill(Color.black.opacity(0.45))
        .frame(width: width, height: height, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The selected overlay's opacity keyframes as diamonds at their times (prompt 330), so the
    /// diamond button's effect is visible where it landed. Keyframes are absolute output times: a
    /// mark is at its time on the timeline, shown when it is inside the window the overlay is
    /// drawn in (`drawn`, a climb tag's clip slot included), whatever the stored window.
    private func keyframeMarks(width: CGFloat) -> some View {
        let window = drawn
        return ZStack(alignment: .topLeading) {
            ForEach(overlay.opacityKeyframes) { key in
                let x = CGFloat(key.timeSec - overlay.startSec) * pps
                let slack = StudioEditorViewModel.keyframeWindowSlack
                if let window, key.timeSec >= window.start - slack, key.timeSec <= window.end + slack {
                    Image(systemName: "diamond.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.6), radius: 1)
                        .position(x: x, y: height - 5)
                        .transition(.scale.combined(with: .opacity))
                }
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .animation(.spring(duration: 0.25), value: overlay.opacityKeyframes)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func edge(_ side: HorizontalEdge, width: CGFloat) -> some View {
        OverlayEdgeHandle(height: height) { deltaPoints in
            commit(side == .leading ? .leadingEdge : .trailingEdge, bySeconds: Double(deltaPoints / pps))
        }
    }

    private func commit(_ part: StudioGeometry.OverlayWindowDrag, bySeconds delta: Double) {
        let w = StudioGeometry.overlayWindow(dragging: part, bySeconds: delta, start: overlay.startSec,
                                             end: overlay.endSec, total: total)
        onCommit(w.start, w.end)
    }

    private var barColor: Color { overlay.kind == .video ? .blue : SnappetColor.workout }
    private var icon: String {
        switch overlay.kind {
        case .video: return "rectangle.on.rectangle"
        case .sticker: return "star.square"
        case .climbName: return "signpost.right"
        case .text: return "textformat"
        }
    }
    private var label: String {
        overlay.content.replacingOccurrences(of: "\n", with: " ")
    }
}

/// A compact leading/trailing grab edge for an `OverlayBar`, sized to the lane. Reports its drag delta
/// (points) on end so the window is trimmed once per gesture.
private struct OverlayEdgeHandle: View {
    let height: CGFloat
    let onCommit: (CGFloat) -> Void
    @GestureState private var drag: CGFloat = 0

    var body: some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(.white.opacity(0.95))
            .frame(width: 7, height: height)
            .offset(x: drag)
            .highPriorityGesture(
                DragGesture(minimumDistance: 1)
                    .updating($drag) { v, s, _ in s = v.translation.width }
                    .onEnded { v in onCommit(v.translation.width) }
            )
    }
}

/// A trim grab-handle, drawn only: the timeline's one drag decides from where a drag starts whether
/// it trims (a 44 pt touch area centred on the clip's edge, `StudioTimelineTouch`), and moves the
/// handle by `drag` while it does. The trim is committed **on drag-end** (once, not per frame).
private struct TrimHandle: View {
    enum Edge { case leading, trailing }
    let edge: Edge
    let drag: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: 3)
            .fill(SnappetColor.workout)
            .frame(width: 12, height: 44)
            .overlay(Image(systemName: edge == .leading ? "chevron.compact.left" : "chevron.compact.right")
                .font(.caption2).foregroundStyle(.black))
            .offset(x: (edge == .leading ? -6 : 6) + drag)
            .allowsHitTesting(false)
            .accessibilityIdentifier(edge == .leading ? "timelineTrimLeading" : "timelineTrimTrailing")
    }
}

/// VoiceOver trim actions for the selected clip (#79): drag-to-trim handles are invisible to
/// VoiceOver, so the same trims are offered as rotor actions (±0.5 s on each edge). No-op when the
/// clip isn't a trimmable selection. `trimSelected` clamps the result.
private struct ClipTrimActions: ViewModifier {
    let enabled: Bool
    let clip: StudioGeometry.PlacedClip
    let vm: StudioEditorViewModel
    private let step = 0.5

    func body(content: Content) -> some View {
        if enabled {
            content
                .accessibilityAction(named: "Trim end \(stepLabel) later") {
                    let end = clip.clip.trimEnd ?? vm.sourceDuration(of: clip.clip)
                    vm.trimSelected(startSeconds: nil, endSeconds: end + step)
                }
                .accessibilityAction(named: "Trim end \(stepLabel) earlier") {
                    let end = clip.clip.trimEnd ?? vm.sourceDuration(of: clip.clip)
                    vm.trimSelected(startSeconds: nil, endSeconds: end - step)
                }
                .accessibilityAction(named: "Trim start \(stepLabel) later") {
                    vm.trimSelected(startSeconds: clip.clip.trimStart + step, endSeconds: nil)
                }
                .accessibilityAction(named: "Trim start \(stepLabel) earlier") {
                    vm.trimSelected(startSeconds: clip.clip.trimStart - step, endSeconds: nil)
                }
        } else {
            content
        }
    }

    private var stepLabel: String { "half a second" }
}
