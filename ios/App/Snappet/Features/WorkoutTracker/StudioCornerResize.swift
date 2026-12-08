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

    /// The overlay's new scale after its box's `corner` was dragged by `translation`, for a box that
    /// is not proportional to the scale: a text's picture has a margin that does not grow with it
    /// (its shadow), so a box of 102 points can hold 20 points of text. The box is taken as linear
    /// in the scale (`box` at `start`, `boxAtDouble` at twice it: a constant margin plus content
    /// proportional to the scale), and the new scale is the one whose box's corner is where the
    /// finger took it, measured along the centre-to-corner line about the centre. A box with no
    /// margin gives `overlayScale(from:cornerVector:translation:range:)`'s answer. Clamped as it.
    static func overlayScale(from start: Double, box: CGSize, boxAtDouble: CGSize, corner: Corner,
                             rotationDegrees: Double = 0, translation t: CGSize,
                             range: ClosedRange<Double> = overlayScaleRange) -> Double {
        let v = cornerVector(corner, size: box, rotationDegrees: rotationDegrees)
        let length = hypot(v.dx, v.dy)
        let doubled = cornerVector(corner, size: boxAtDouble, rotationDegrees: rotationDegrees)
        let grows = hypot(doubled.dx, doubled.dy) - length
        guard start.isFinite, start > 0, length > 0.5, grows > 0.5, grows.isFinite,
              t.width.isFinite, t.height.isFinite else {
            return overlayScale(from: start, cornerVector: v, translation: t, range: range)
        }
        let along = ((v.dx + t.width) * v.dx + (v.dy + t.height) * v.dy) / length
        // The corner's distance grows by `grows` from `start` to `2 × start`.
        let scaled = start + start * Double((along - length) / grows)
        return clamp(scaled, to: range, keeping: start)
    }

    /// The same for a box measured at any scale (`measure`, points): the scale whose box corner is
    /// where the finger took it, along the centre-to-corner line, found by the secant method from
    /// `start` and `2 × start` (a few steps; exact in one for a box linear in the scale). A text's
    /// box is close to linear but not quite (its line height, rounding), so the canvas measures it.
    static func overlayScale(from start: Double, corner: Corner, rotationDegrees: Double = 0, translation t: CGSize,
                             range: ClosedRange<Double> = overlayScaleRange,
                             measure: (Double) -> CGSize) -> Double {
        let box = measure(start)
        let v = cornerVector(corner, size: box, rotationDegrees: rotationDegrees)
        let length = hypot(v.dx, v.dy)
        guard start.isFinite, start > 0, length > 0.5, t.width.isFinite, t.height.isFinite else {
            return overlayScale(from: start, cornerVector: v, translation: t, range: range)
        }
        let unit = CGVector(dx: v.dx / length, dy: v.dy / length)
        let target = Double((v.dx + t.width) * unit.dx + (v.dy + t.height) * unit.dy)
        let lo = min(range.lowerBound, start), hi = max(range.upperBound, start)
        // The corner's distance from the centre, along the line, at scale `x`.
        func reach(_ x: Double) -> Double {
            let c = cornerVector(corner, size: measure(x), rotationDegrees: rotationDegrees)
            return Double(c.dx * unit.dx + c.dy * unit.dy)
        }
        var (x0, y0) = (start, Double(length))
        var x1 = min(hi, max(lo, 2 * start)), y1 = reach(x1)
        guard abs(y1 - y0) > 0.5 else {
            return overlayScale(from: start, cornerVector: v, translation: t, range: range)
        }
        for _ in 0 ..< 6 {
            guard abs(y1 - y0) > 1e-9 else { break }
            let x2 = min(hi, max(lo, x1 + (target - y1) * (x1 - x0) / (y1 - y0)))
            (x0, y0) = (x1, y1)
            x1 = x2
            y1 = reach(x1)
            if abs(y1 - target) < 0.25 || x0 == x1 { break }
        }
        return min(hi, max(lo, x1))
    }

    /// The box at `scale` on the same linear model (`box` at `start`, `boxAtDouble` at twice it).
    static func box(at scale: Double, from start: Double, box: CGSize, boxAtDouble: CGSize) -> CGSize {
        guard start > 0, scale.isFinite else { return box }
        let f = CGFloat((scale - start) / start)
        return CGSize(width: max(0, box.width + (boxAtDouble.width - box.width) * f),
                      height: max(0, box.height + (boxAtDouble.height - box.height) * f))
    }

    /// One VoiceOver adjust of an overlay's scale: `stepFactor` bigger or smaller, in `range`
    /// widened to include `scale`.
    static func steppedScale(_ scale: Double, grow: Bool, range: ClosedRange<Double> = overlayScaleRange) -> Double {
        guard scale.isFinite, scale > 0 else { return scale }
        return clamp(grow ? scale * stepFactor : scale / stepFactor, to: range, keeping: scale)
    }

    // MARK: Heart-rate tile

    /// One VoiceOver adjust of the heart-rate tile (normalized centre + size): `stepFactor` bigger
    /// or smaller about its centre, keeping its shape. The factor is capped so neither side passes 1
    /// or goes under `minimum` (the corner drag's limits); a tile already outside them keeps its
    /// size. The centre is then moved just enough to keep the whole tile on the video.
    static func steppedTile(center: CGPoint, size: CGSize, grow: Bool,
                            minimum: CGSize) -> (center: CGPoint, size: CGSize) {
        guard size.width > 0, size.height > 0 else { return (center, size) }
        var k = grow ? stepFactor : 1 / stepFactor
        if grow { k = max(1, min(k, 1 / size.width, 1 / size.height)) }
        else { k = min(1, max(k, minimum.width / size.width, minimum.height / size.height)) }
        let s = CGSize(width: size.width * k, height: size.height * k)
        let c = CGPoint(x: min(max(center.x, s.width / 2), 1 - s.width / 2),
                        y: min(max(center.y, s.height / 2), 1 - s.height / 2))
        return (c, s)
    }

    private static func clamp(_ v: Double, to range: ClosedRange<Double>, keeping start: Double) -> Double {
        let lo = min(range.lowerBound, start), hi = max(range.upperBound, start)
        return min(hi, max(lo, v))
    }
}
