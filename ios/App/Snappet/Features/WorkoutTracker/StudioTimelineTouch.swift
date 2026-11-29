import CoreGraphics

/// Where a touch on the Studio timeline goes, and what a drag does there (prompt 324). Pure: the
/// timeline view hands in the point where the drag started and the selected clip's strip, both in
/// the timeline's own coordinates, and gets back which control the drag belongs to.
///
/// The timeline has ONE drag gesture and one tap gesture, both on the timeline itself. The drag
/// decides from where it started, once, and keeps that for the whole drag; the tap selects the clip
/// under it. The clip strips, trim handles and playhead line have no gestures and take no touches.
/// Before, each clip strip was a button and each trim handle had its own drag: a drag that started
/// on the selected clip, or in the part of the ruler just above it, was taken by the clip and never
/// scrubbed (Found 4 of prompt 319), and which of a handle and the scrub got a touch depended on
/// which view was drawn on top there — the playhead line, over the leading handle when the playhead
/// is at the clip's start, is drawn over everything (Found 5).
///
/// Rules:
/// - On the selected clip, when it can be trimmed, a drag that starts inside a handle's touch
///   area trims that edge. The area is `handleTouchWidth` (44 pt) wide, centred on the clip's
///   edge, and as tall as the strip (56 pt) — at least the 44 × 44 pt of Apple's guidelines,
///   although the handle drawn is 12 × 44 pt. On a clip narrower than 44 pt the two areas meet in
///   the clip's middle and do not overlap.
/// - Everywhere else — the ruler, the clip strips, the lane under them, the gaps — the drag
///   scrubs, all with the same mapping: the playhead moves back by the drag's width at the zoom.
///   (The overlay bars in the lane keep their own drags, which win over the timeline's.)
/// - The playhead line takes no touches at all.
enum StudioTimelineTouch {

    enum Target: Equatable, Sendable {
        case scrub
        case trimLeading
        case trimTrailing
    }

    /// The width of a trim handle's touch area, centred on the clip's edge.
    static let handleTouchWidth: CGFloat = 44

    /// Which control a drag that starts at `point` belongs to. `selectedStrip` is the frame of the
    /// selected clip's strip when it shows trim handles (selected and trimmable), else `nil`.
    static func target(at point: CGPoint, selectedStrip: CGRect?) -> Target {
        guard let strip = selectedStrip, strip.width > 0,
              point.y >= strip.minY, point.y <= strip.maxY else { return .scrub }
        let outside = handleTouchWidth / 2
        // Inside the clip a handle reaches at most to the clip's middle, so the two never overlap.
        let inside = min(handleTouchWidth / 2, strip.width / 2)
        if point.x >= strip.minX - outside, point.x <= strip.minX + inside { return .trimLeading }
        if point.x >= strip.maxX - inside, point.x <= strip.maxX + outside { return .trimTrailing }
        return .scrub
    }

    /// The clip a tap at `point` selects: the strip that contains it. Where two strips overlap (a
    /// transition) the later one, which is drawn on top. `nil` off the strips (the ruler, the lane).
    static func clip<ID>(tappedAt point: CGPoint, strips: [(id: ID, frame: CGRect)]) -> ID? {
        strips.last { $0.frame.contains(point) }?.id
    }

    /// The frame of a clip's strip in the timeline: placed at its start on the output timeline,
    /// shifted so that `currentTime` sits under the playhead in the middle of a `width`-wide
    /// timeline. At least 8 pt wide, as drawn.
    static func stripFrame(startSec: Double, durationSec: Double, currentTime: Double,
                           pointsPerSecond pps: CGFloat, timelineWidth width: CGFloat,
                           top: CGFloat, height: CGFloat) -> CGRect {
        let offsetX = width / 2 - CGFloat(currentTime) * pps
        return CGRect(x: offsetX + CGFloat(startSec) * pps, y: top,
                      width: max(8, CGFloat(durationSec) * pps), height: height)
    }

    /// The playhead's time during a scrub that started at `startTime`, after a drag of `dragX`
    /// points: dragging left (negative) moves forward. Held inside the timeline.
    static func scrubTime(startTime: Double, dragX: CGFloat, pointsPerSecond pps: CGFloat,
                          total: Double) -> Double {
        guard pps > 0 else { return startTime }
        let t = startTime - Double(dragX / pps)
        return max(0, min(t, max(0, total)))
    }

    /// The source seconds a trim handle moved by after a drag of `dragX` points on a clip that
    /// plays at `speed` (output points → output seconds → source seconds).
    static func trimDeltaSeconds(dragX: CGFloat, pointsPerSecond pps: CGFloat, speed: Double) -> Double {
        guard pps > 0 else { return 0 }
        return Double(dragX / pps) * speed
    }
}
