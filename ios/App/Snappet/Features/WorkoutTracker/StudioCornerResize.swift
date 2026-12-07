import CoreGraphics
import Foundation

/// The pure geometry of the Studio's corner resize handles (prompt 329): where a handle's touch
/// target sits, and what a corner drag or a VoiceOver adjust does to a text / sticker / climb-tag
/// overlay's `scale` or to the heart-rate tile's size. `StudioCornerHandle` draws the handle;
/// `HRTileEditorView` and the overlay canvas place it and own the gesture.
///
/// A handle is a 14-point dot on the corner inside a 44-point touch target. The target's centre is
/// pushed `outset` points out from the corner along both axes, so most of it lies OUTSIDE the box:
/// a small text box (24 points) can still be grabbed by a corner, and its middle is still free for
/// moving it.
enum StudioCornerResize {
    /// The touch target's side (points): Apple's minimum.
    static let touchSide: CGFloat = 44
    /// The visible dot's diameter (points).
    static let dotDiameter: CGFloat = 14
    /// How far the touch target's centre sits out from the corner, on each axis (points). With 44 and
    /// 14 the target reaches 36 points out and 8 points in, and the dot stays inside the target.
    static let outset: CGFloat = 14
    /// The range a corner drag keeps a text / sticker / climb-tag overlay's scale in: the Size
    /// slider's (`overlaySize`). A pinch can go further (0.2…6, `StudioProjectEditor`); a corner
    /// drag on an overlay already outside this range keeps the range widened to where it starts,
    /// so the first touch never jumps it.
    static let overlayScaleRange: ClosedRange<Double> = 0.5...3
    /// One VoiceOver increment / decrement: 10 % bigger / smaller.
    static let stepFactor = 1.1

    /// The four corners of a box, relative to its centre.
    enum Corner: CaseIterable {
        case topLeading, topTrailing, bottomLeading, bottomTrailing
        /// −1 leading / +1 trailing.
        var x: CGFloat { (self == .topTrailing || self == .bottomTrailing) ? 1 : -1 }
        /// −1 top / +1 bottom.
        var y: CGFloat { (self == .bottomLeading || self == .bottomTrailing) ? 1 : -1 }
        /// For the handle's accessibility label ("Resize, top-right corner").
        var name: String {
            switch self {
            case .topLeading: "top-left"
            case .topTrailing: "top-right"
            case .bottomLeading: "bottom-left"
            case .bottomTrailing: "bottom-right"
            }
        }
    }

    // MARK: Placement

    /// `v` turned by `degrees` as SwiftUI's `rotationEffect` turns a view (clockwise on screen, y down).
    static func rotated(_ v: CGVector, degrees: Double) -> CGVector {
        let r = degrees * .pi / 180
        let c = CGFloat(cos(r)), s = CGFloat(sin(r))
        return CGVector(dx: v.dx * c - v.dy * s, dy: v.dx * s + v.dy * c)
    }

    /// From a box's centre to its `corner` (points), the box `size` turned by `rotationDegrees`.
    static func cornerVector(_ corner: Corner, size: CGSize, rotationDegrees: Double = 0) -> CGVector {
        rotated(CGVector(dx: corner.x * size.width / 2, dy: corner.y * size.height / 2), degrees: rotationDegrees)
    }

    /// From the corner to the touch target's centre: `outset` out on both of the box's axes.
    static func outsetVector(_ corner: Corner, rotationDegrees: Double = 0) -> CGVector {
        rotated(CGVector(dx: corner.x * outset, dy: corner.y * outset), degrees: rotationDegrees)
    }

    /// Where the touch target's centre goes for a corner at `point`.
    static func touchCenter(cornerAt point: CGPoint, _ corner: Corner, rotationDegrees: Double = 0) -> CGPoint {
        let o = outsetVector(corner, rotationDegrees: rotationDegrees)
        return CGPoint(x: point.x + o.dx, y: point.y + o.dy)
    }

    // MARK: Overlay scale

    /// The overlay's new scale after its corner was dragged by `translation` (points), scaling about
    /// the overlay's centre: the dragged corner's distance from the centre, measured along the
    /// centre-to-corner line, over its distance before. Dragging out grows it, in shrinks it;
    /// sideways does nothing. Clamped to `range`, widened to include `start`.
    ///
    /// - Parameter cornerVector: centre → corner at `start` (points), rotation included
    ///   (`cornerVector(_:size:rotationDegrees:)`).
    static func overlayScale(from start: Double, cornerVector v: CGVector, translation t: CGSize,
                             range: ClosedRange<Double> = overlayScaleRange) -> Double {
        let length = hypot(v.dx, v.dy)
        guard start.isFinite, start > 0, length > 0.5,
              t.width.isFinite, t.height.isFinite else { return start }
        let along = ((v.dx + t.width) * v.dx + (v.dy + t.height) * v.dy) / length
        let ratio = Double(max(0, along) / length)
        return clamp(start * ratio, to: range, keeping: start)
    }

    /// One VoiceOver adjust of an overlay's scale: `stepFactor` bigger or smaller, in `range`
    /// widened to include `scale`.
    static func steppedScale(_ scale: Double, grow: Bool, range: ClosedRange<Double> = overlayScaleRange) -> Double {
        guard scale.isFinite, scale > 0 else { return scale }
        return clamp(grow ? scale * stepFactor : scale / stepFactor, to: range, keeping: scale)
    }

    // MARK: Heart-rate tile

    /// One VoiceOver adjust of the heart-rate tile (normalized size): `stepFactor` bigger or smaller
    /// about its centre, each side kept in `minimum`…1 (the corner drag's limits).
    static func steppedTileSize(_ size: CGSize, grow: Bool, minimum: CGSize) -> CGSize {
        let k = grow ? stepFactor : 1 / stepFactor
        return CGSize(width: min(1, max(minimum.width, size.width * k)),
                      height: min(1, max(minimum.height, size.height * k)))
    }

    private static func clamp(_ v: Double, to range: ClosedRange<Double>, keeping start: Double) -> Double {
        let lo = min(range.lowerBound, start), hi = max(range.upperBound, start)
        return min(hi, max(lo, v))
    }
}
