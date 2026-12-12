import XCTest
@testable import Snappet

/// Prompt 329: the corner handles of text, sticker and climb-tag overlays (and the heart-rate
/// tile's): where a handle's touch target sits, and a corner drag / VoiceOver adjust → new size.
final class StudioCornerResizeTests: XCTestCase {

    private typealias R = StudioCornerResize

    // MARK: Touch target

    /// The target is at least 44 points and most of it is outside the box: 36 points out, 8 in,
    /// with the 14-point dot inside it.
    func testTheTouchTargetReachesPastTheBox() {
        XCTAssertGreaterThanOrEqual(R.touchSide, 44)
        let corner = CGPoint(x: 100, y: 50)   // a box's top-right corner
        let c = R.touchCenter(cornerAt: corner, .topTrailing)
        XCTAssertEqual(c.x, 114, accuracy: 0.001)
        XCTAssertEqual(c.y, 36, accuracy: 0.001)
        let target = CGRect(x: c.x - R.touchSide / 2, y: c.y - R.touchSide / 2, width: R.touchSide, height: R.touchSide)
        XCTAssertEqual(target.maxX - corner.x, 36, accuracy: 0.001, "36 points out to the right")
        XCTAssertEqual(corner.x - target.minX, 8, accuracy: 0.001, "8 points into the box")
        XCTAssertEqual(corner.y - target.minY, 36, accuracy: 0.001, "36 points up")
        let dot = CGRect(x: corner.x - R.dotDiameter / 2, y: corner.y - R.dotDiameter / 2,
                         width: R.dotDiameter, height: R.dotDiameter)
        XCTAssertTrue(target.contains(dot), "the dot is inside its target")
    }

    /// On a small text box (24 points, the chip's minimum) the four targets leave its middle free
    /// for moving it.
    func testASmallBoxKeepsItsMiddleForMoving() {
        let box = CGRect(x: 0, y: 0, width: 24, height: 24)
        let middle = CGPoint(x: box.midX, y: box.midY)
        for corner in R.Corner.allCases {
            let p = CGPoint(x: box.midX + corner.x * 12, y: box.midY + corner.y * 12)
            let c = R.touchCenter(cornerAt: p, corner)
            let target = CGRect(x: c.x - 22, y: c.y - 22, width: 44, height: 44)
            XCTAssertFalse(target.contains(middle), "\(corner.name) leaves the middle alone")
        }
    }

    /// A turned box's target goes out along the turned corner.
    func testATurnedBoxTurnsItsTarget() {
        let v = R.outsetVector(.bottomTrailing, rotationDegrees: 90)
        // (+14, +14) turned a quarter clockwise on screen: (−14, +14).
        XCTAssertEqual(v.dx, -14, accuracy: 0.001)
        XCTAssertEqual(v.dy, 14, accuracy: 0.001)
        let corner = R.cornerVector(.topTrailing, size: CGSize(width: 100, height: 40), rotationDegrees: 90)
        XCTAssertEqual(corner.dx, 20, accuracy: 0.001)
        XCTAssertEqual(corner.dy, 50, accuracy: 0.001)
    }

    // MARK: Corner drag → scale

    private let box = CGSize(width: 80, height: 40)

    /// Dragging the corner out along its diagonal by the corner's own distance doubles the scale;
    /// in by half of it halves it.
    func testDraggingOutGrowsAndInShrinks() {
        let v = R.cornerVector(.bottomTrailing, size: box)   // (40, 20)
        XCTAssertEqual(R.overlayScale(from: 1, cornerVector: v, translation: CGSize(width: 40, height: 20)), 2, accuracy: 1e-9)
        XCTAssertEqual(R.overlayScale(from: 1, cornerVector: v, translation: CGSize(width: -20, height: -10)), 0.5, accuracy: 1e-9)
        let tl = R.cornerVector(.topLeading, size: box)       // (−40, −20)
        XCTAssertEqual(R.overlayScale(from: 1.2, cornerVector: tl, translation: CGSize(width: -20, height: -10)), 1.8, accuracy: 1e-9)
        XCTAssertEqual(R.overlayScale(from: 1, cornerVector: v, translation: .zero), 1, accuracy: 1e-9, "no movement, no change")
    }

    /// Only the movement along the centre-to-corner line counts: sideways is no change.
    func testSidewaysDoesNothing() {
        let v = R.cornerVector(.bottomTrailing, size: CGSize(width: 40, height: 40))   // (20, 20)
        XCTAssertEqual(R.overlayScale(from: 1, cornerVector: v, translation: CGSize(width: 15, height: -15)), 1, accuracy: 1e-9)
        // A horizontal drag counts by its share along the diagonal.
        XCTAssertEqual(R.overlayScale(from: 1, cornerVector: v, translation: CGSize(width: 20, height: 0)), 1.5, accuracy: 1e-9)
    }

    /// The Size slider's range: 0.5…3, even when dragged past the centre.
    func testTheScaleStaysInTheSliderRange() {
        let v = R.cornerVector(.bottomTrailing, size: box)
        XCTAssertEqual(R.overlayScale(from: 1, cornerVector: v, translation: CGSize(width: 400, height: 200)), 3)
        XCTAssertEqual(R.overlayScale(from: 1, cornerVector: v, translation: CGSize(width: -39, height: -19)), 0.5)
        XCTAssertEqual(R.overlayScale(from: 1, cornerVector: v, translation: CGSize(width: -200, height: -100)), 0.5,
                       "past the centre is the smallest, not a flip")
    }

    /// An overlay a pinch took past the range does not jump on the first touch of a corner.
    func testAScaleOutsideTheRangeDoesNotJump() {
        let v = R.cornerVector(.bottomTrailing, size: box)
        XCTAssertEqual(R.overlayScale(from: 4, cornerVector: v, translation: .zero), 4, accuracy: 1e-9)
        XCTAssertEqual(R.overlayScale(from: 4, cornerVector: v, translation: CGSize(width: -20, height: -10)), 2, accuracy: 1e-9)
        XCTAssertEqual(R.overlayScale(from: 4, cornerVector: v, translation: CGSize(width: 40, height: 20)), 4, "no further than where it was")
        XCTAssertEqual(R.overlayScale(from: 0.3, cornerVector: v, translation: CGSize(width: 1, height: 0.5)), 0.3075, accuracy: 1e-9)
    }

    /// The live scale follows a turned box's corner.
    func testATurnedBoxScalesAlongItsTurnedCorner() {
        let v = R.cornerVector(.bottomTrailing, size: box, rotationDegrees: 90)   // (−20, 40)
        XCTAssertEqual(R.overlayScale(from: 1, cornerVector: v, translation: CGSize(width: -20, height: 40)), 2, accuracy: 1e-9)
        XCTAssertEqual(R.overlayScale(from: 1, cornerVector: v, translation: CGSize(width: 40, height: 20)), 1, accuracy: 1e-9,
                       "the unturned diagonal is sideways for this box")
    }

    /// Nothing to measure: the scale is kept.
    func testADegenerateBoxKeepsTheScale() {
        XCTAssertEqual(R.overlayScale(from: 1.4, cornerVector: CGVector(dx: 0, dy: 0), translation: CGSize(width: 30, height: 30)), 1.4)
        XCTAssertEqual(R.overlayScale(from: 1.4, cornerVector: CGVector(dx: 10, dy: 10),
                                      translation: CGSize(width: CGFloat.nan, height: 0)), 1.4)
    }

    // MARK: A box with a margin (a text's shadow)

    /// A box with no margin (twice the scale, twice the box) scales as the proportional mapping.
    func testABoxWithNoMarginScalesProportionally() {
        let s = R.overlayScale(from: 1, box: box, boxAtDouble: CGSize(width: 160, height: 80), corner: .bottomTrailing,
                               translation: CGSize(width: 40, height: 20))
        XCTAssertEqual(s, 2, accuracy: 1e-9)
    }

    /// With a margin the box's corner, not the text, follows the finger: 80 × 40 at scale 1 of
    /// which 40 × 20 is margin; the corner pulled out by (20, 10) is the box at scale 2 (120 × 60),
    /// not scale 1.5 as a proportional box would say.
    func testTheBoxCornerFollowsTheFingerWithAMargin() {
        let doubled = CGSize(width: 120, height: 60)
        let s = R.overlayScale(from: 1, box: box, boxAtDouble: doubled, corner: .bottomTrailing,
                               translation: CGSize(width: 20, height: 10))
        XCTAssertEqual(s, 2, accuracy: 1e-9)
        let grown = R.box(at: s, from: 1, box: box, boxAtDouble: doubled)
        XCTAssertEqual(grown.width, 120, accuracy: 1e-9)
        XCTAssertEqual(grown.height, 60, accuracy: 1e-9)
        // In by (10, 5): the box at 1.5 minus half of the content, scale 0.5.
        XCTAssertEqual(R.overlayScale(from: 1, box: box, boxAtDouble: doubled, corner: .topLeading,
                                      translation: CGSize(width: 10, height: 5)), 0.5, accuracy: 1e-9)
        // Clamped as the proportional mapping.
        XCTAssertEqual(R.overlayScale(from: 1, box: box, boxAtDouble: doubled, corner: .bottomTrailing,
                                      translation: CGSize(width: 400, height: 200)), 3)
        // A box that does not grow with the scale (nothing measured): the proportional mapping.
        XCTAssertEqual(R.overlayScale(from: 1, box: box, boxAtDouble: box, corner: .bottomTrailing,
                                      translation: CGSize(width: 40, height: 20)), 2, accuracy: 1e-9)
    }

    /// A box that is not linear in the scale (measured, as the canvas does for a text): the corner
    /// still lands where the finger took it, within a quarter point.
    func testAMeasuredBoxPutsTheCornerUnderTheFinger() {
        func measure(_ s: Double) -> CGSize {
            let k = CGFloat(pow(s, 1.3))
            return CGSize(width: 40 + 60 * k, height: 30 + 20 * k)
        }
        for (corner, t) in [(R.Corner.bottomTrailing, CGSize(width: 30, height: 15)),
                            (.topLeading, CGSize(width: -25, height: -5)),
                            (.topTrailing, CGSize(width: -10, height: 6))] {
            let s = R.overlayScale(from: 1, corner: corner, translation: t, measure: measure)
            let v = R.cornerVector(corner, size: measure(1))
            let unit = CGVector(dx: v.dx / hypot(v.dx, v.dy), dy: v.dy / hypot(v.dx, v.dy))
            let target = (v.dx + t.width) * unit.dx + (v.dy + t.height) * unit.dy
            let c = R.cornerVector(corner, size: measure(s))
            XCTAssertEqual(c.dx * unit.dx + c.dy * unit.dy, target, accuracy: 0.25, "\(corner.name): scale \(s)")
        }
        // Linear boxes agree with the closed form.
        let linear = R.overlayScale(from: 1, corner: .bottomTrailing, translation: CGSize(width: 20, height: 10)) {
            R.box(at: $0, from: 1, box: CGSize(width: 80, height: 40), boxAtDouble: CGSize(width: 120, height: 60))
        }
        XCTAssertEqual(linear, 2, accuracy: 1e-6)
        // Clamped to the range.
        XCTAssertEqual(R.overlayScale(from: 1, corner: .bottomTrailing, translation: CGSize(width: 900, height: 900),
                                      measure: measure), 3)
        XCTAssertEqual(R.overlayScale(from: 1, corner: .bottomTrailing, translation: CGSize(width: -900, height: -900),
                                      measure: measure), 0.5)
    }

    func testTheBoxModelIsLinearInTheScale() {
        let b = R.box(at: 1.5, from: 2, box: CGSize(width: 100, height: 50), boxAtDouble: CGSize(width: 160, height: 70))
        XCTAssertEqual(b.width, 85, accuracy: 1e-9)    // 100 − 60 × 0.25
        XCTAssertEqual(b.height, 45, accuracy: 1e-9)   // 50 − 20 × 0.25
    }

    // MARK: A selected small text, at the Size slider's 50 % minimum (prompt 333)

    /// A text's picture as the canvas measures it: a 40 × 30 margin that does not scale (its
    /// shadow) around 60 × 20 of text at scale 1. At 50 % the box is 70 × 40 for 30 × 10 of text.
    private func smallText(_ scale: Double) -> CGSize {
        CGSize(width: 40 + 60 * scale, height: 30 + 20 * scale)
    }

    /// A corner pulled IN on a text already at 50 % keeps 50 %, however far (no flip, no jump);
    /// pulled out, the box's corner follows the finger from 50 %.
    func testACornerDragOnATextAtTheMinimumSize() {
        for corner in R.Corner.allCases {
            let v = R.cornerVector(corner, size: smallText(0.5))
            for pull in [0.2, 0.9, 1.0, 3.0] {
                let inwards = CGSize(width: -v.dx * pull, height: -v.dy * pull)
                XCTAssertEqual(R.overlayScale(from: 0.5, corner: corner, translation: inwards, measure: smallText), 0.5,
                               "\(corner.name) pulled in by \(pull) of the way to the centre")
            }
            XCTAssertEqual(R.overlayScale(from: 0.5, corner: corner, translation: .zero, measure: smallText), 0.5,
                           accuracy: 1e-6, "a touch with no movement")
        }
        // Out by (15, 5): the box 70 × 40 → 100 × 50, which is the box at scale 1.
        let out = R.overlayScale(from: 0.5, corner: .bottomTrailing, translation: CGSize(width: 15, height: 5),
                                 measure: smallText)
        XCTAssertEqual(out, 1, accuracy: 1e-6)
        // And never past the slider's 300 %.
        XCTAssertEqual(R.overlayScale(from: 0.5, corner: .bottomTrailing, translation: CGSize(width: 900, height: 900),
                                      measure: smallText), 3)
    }

    /// The live sizes of that text during the gestures: the hit box is the compositor's picture at
    /// the new scale (margin included) and the drawn picture is scaled by new / old, so the release
    /// draws what the drag showed.
    func testLiveSizesOfATextAtTheMinimumSize() {
        let minSide: CGFloat = 24
        XCTAssertEqual(CGFloat(StudioRenderPlan.minimumHitSide), minSide, "the chip's smallest hit side")
        let committed = (draw: smallText(0.5), hit: smallText(0.5))   // 70 × 40

        // Nothing under way: the committed sizes.
        let rest = R.liveSizes(committed: committed, cornerResize: nil, magnify: 1, minimumHitSide: minSide)
        XCTAssertEqual(rest.draw, committed.draw)
        XCTAssertEqual(rest.hit, committed.hit)

        // A corner pulled in at the minimum: the scale stays 0.5, so nothing moves.
        let v = R.cornerVector(.bottomTrailing, size: smallText(0.5))
        let held = R.overlayScale(from: 0.5, corner: .bottomTrailing, translation: CGSize(width: -v.dx, height: -v.dy),
                                  measure: smallText)
        let heldSizes = R.liveSizes(committed: committed, cornerResize: (held / 0.5, smallText(held)), magnify: 1,
                                    minimumHitSide: minSide)
        XCTAssertEqual(heldSizes.draw, committed.draw)
        XCTAssertEqual(heldSizes.hit, committed.hit)

        // A corner pulled out to scale 1: the picture doubles (the text is twice as big), the box
        // is the picture at scale 1 (100 × 50), not twice the old box.
        let grown = R.liveSizes(committed: committed, cornerResize: (1 / 0.5, smallText(1)), magnify: 1,
                                minimumHitSide: minSide)
        XCTAssertEqual(grown.draw, CGSize(width: 140, height: 80))
        XCTAssertEqual(grown.hit, CGSize(width: 100, height: 50))

        // A pinch to half: the picture follows the fingers (35 × 20); the hit box never goes under
        // 24 points a side, so the text can still be grabbed.
        let pinched = R.liveSizes(committed: committed, cornerResize: nil, magnify: 0.5, minimumHitSide: minSide)
        XCTAssertEqual(pinched.draw, CGSize(width: 35, height: 20))
        XCTAssertEqual(pinched.hit, CGSize(width: 35, height: 24))
        // A pinch to twice: both double.
        let spread = R.liveSizes(committed: committed, cornerResize: nil, magnify: 2, minimumHitSide: minSide)
        XCTAssertEqual(spread.draw, CGSize(width: 140, height: 80))
        XCTAssertEqual(spread.hit, CGSize(width: 140, height: 80))
    }

    /// What the pinch commits from 50 %: a pinch may go under the slider's minimum, down to 20 %
    /// (`StudioProjectEditor.setOverlayScale`), and a corner drag or a VoiceOver adjust that starts
    /// there does not jump it back to 50 %.
    func testAPinchBelowTheMinimumIsKeptByTheNextCornerDrag() throws {
        let text = OverlayItem(kind: .text, content: "Hi", scale: 0.5)
        let s = StudioProjectSnapshot(title: "T", aspectRaw: "portrait9x16", backgroundRaw: "black",
                                      clips: [], transitions: [], overlays: [text], audioTracks: [])
        func scale(after magnification: Double) throws -> Double {
            let out = StudioProjectEditor.setOverlayScale(s, id: text.id, scale: 0.5 * magnification)
            return try XCTUnwrap(out.overlays.first).scale
        }
        XCTAssertEqual(try scale(after: 0.6), 0.3, accuracy: 1e-9, "under the slider's 50 %, as pinched")
        XCTAssertEqual(try scale(after: 0.1), 0.2, accuracy: 1e-9, "the pinch's floor")
        XCTAssertEqual(try scale(after: 2), 1, accuracy: 1e-9)

        // From 30 %: a touch keeps it; in makes it no smaller than the floor of where it started…
        XCTAssertEqual(R.overlayScale(from: 0.3, corner: .topLeading, translation: .zero, measure: smallText), 0.3,
                       accuracy: 1e-6)
        let v = R.cornerVector(.topLeading, size: smallText(0.3))
        XCTAssertEqual(R.overlayScale(from: 0.3, corner: .topLeading, translation: CGSize(width: -v.dx, height: -v.dy),
                                      measure: smallText), 0.3, "no smaller than where it started")
        // …and VoiceOver's "smaller" keeps it, "bigger" grows it by a step.
        XCTAssertEqual(R.steppedScale(0.3, grow: false), 0.3)
        XCTAssertEqual(R.steppedScale(0.3, grow: true), 0.33, accuracy: 1e-9)
    }

    // MARK: VoiceOver adjust

    func testAnAdjustIsTenPercentInTheRange() {
        XCTAssertEqual(R.steppedScale(1, grow: true), 1.1, accuracy: 1e-9)
        XCTAssertEqual(R.steppedScale(1.1, grow: false), 1, accuracy: 1e-9)
        XCTAssertEqual(R.steppedScale(2.9, grow: true), 3)
        XCTAssertEqual(R.steppedScale(0.52, grow: false), 0.5)
        XCTAssertEqual(R.steppedScale(4, grow: true), 4, "past the range by a pinch: no bigger")
        XCTAssertEqual(R.steppedScale(4, grow: false), 4 / 1.1, accuracy: 1e-9)
    }

    func testTheTileAdjustKeepsItsShapeAndLimits() {
        let min = CGSize(width: HRTile.minWidth, height: HRTile.minHeight)
        let mid = CGPoint(x: 0.5, y: 0.5)
        let grown = R.steppedTile(center: mid, size: CGSize(width: 0.4, height: 0.2), grow: true, minimum: min)
        XCTAssertEqual(grown.size.width, 0.44, accuracy: 1e-9)
        XCTAssertEqual(grown.size.height, 0.22, accuracy: 1e-9)
        XCTAssertEqual(grown.center, mid, "about its centre")

        // Near full width: both sides stop together, so the shape is kept.
        let full = R.steppedTile(center: mid, size: CGSize(width: 0.95, height: 0.3), grow: true, minimum: min)
        XCTAssertEqual(full.size.width, 1, accuracy: 1e-9, "no wider than the video")
        XCTAssertEqual(full.size.height / full.size.width, 0.3 / 0.95, accuracy: 1e-9, "the same shape")

        // Near the minimum height: both sides stop together.
        let small = R.steppedTile(center: mid, size: CGSize(width: 0.3, height: 0.095), grow: false, minimum: min)
        XCTAssertEqual(small.size.height, HRTile.minHeight, accuracy: 1e-9)
        XCTAssertEqual(small.size.width / small.size.height, 0.3 / 0.095, accuracy: 1e-9, "the same shape")

        // At a limit already: no change.
        let atMin = R.steppedTile(center: mid, size: min, grow: false, minimum: min)
        XCTAssertEqual(atMin.size, min)
    }

    /// A tile by the video's edge grows onto the video, not off it.
    func testTheTileAdjustKeepsTheTileOnTheVideo() {
        let min = CGSize(width: HRTile.minWidth, height: HRTile.minHeight)
        let r = R.steppedTile(center: CGPoint(x: 0.8, y: 0.12), size: CGSize(width: 0.4, height: 0.24),
                              grow: true, minimum: min)
        XCTAssertEqual(r.center.x, 1 - r.size.width / 2, accuracy: 1e-9, "its right edge on the video's")
        XCTAssertEqual(r.center.y, r.size.height / 2, accuracy: 1e-9, "its top edge on the video's")
    }
}

// MARK: - The linear box model (test oracle)

/// The closed form for a box that is LINEAR in the scale (a constant margin plus content
/// proportional to it). The app measures the real box and solves by the secant method
/// (`overlayScale(from:corner:…measure:)`); these two were in the app with no caller (prompt 329's
/// first mapping) and live here since prompt 333 as the oracle that solver is checked against.
private extension StudioCornerResize {
    /// The new scale after the box's `corner` was dragged by `translation`: `box` at `start`,
    /// `boxAtDouble` at twice it. Clamped to `range`, widened to include `start`.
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
        return min(max(range.upperBound, start), max(min(range.lowerBound, start), scaled))
    }

    /// The box at `scale` on the same linear model (`box` at `start`, `boxAtDouble` at twice it).
    static func box(at scale: Double, from start: Double, box: CGSize, boxAtDouble: CGSize) -> CGSize {
        guard start > 0, scale.isFinite else { return box }
        let f = CGFloat((scale - start) / start)
        return CGSize(width: max(0, box.width + (boxAtDouble.width - box.width) * f),
                      height: max(0, box.height + (boxAtDouble.height - box.height) * f))
    }
}
