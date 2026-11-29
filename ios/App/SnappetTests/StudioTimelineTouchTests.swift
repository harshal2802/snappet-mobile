import XCTest
@testable import Snappet

/// Prompt 324: which control a drag on the Studio timeline belongs to, and the x → time mapping.
final class StudioTimelineTouchTests: XCTestCase {

    /// The timeline as drawn: 402 pt wide, ruler 18 pt, the strip 4 pt under it and 56 pt tall.
    private let width: CGFloat = 402
    private let stripTop: CGFloat = 22
    private let stripHeight: CGFloat = 56
    private var stripMidY: CGFloat { stripTop + stripHeight / 2 }
    private var playheadX: CGFloat { width / 2 }

    private func strip(start: Double = 0, duration: Double = 10, currentTime: Double = 0,
                       pps: CGFloat = 50) -> CGRect {
        StudioTimelineTouch.stripFrame(startSec: start, durationSec: duration, currentTime: currentTime,
                                       pointsPerSecond: pps, timelineWidth: width,
                                       top: stripTop, height: stripHeight)
    }

    private func target(_ x: CGFloat, _ y: CGFloat, _ strip: CGRect?) -> StudioTimelineTouch.Target {
        StudioTimelineTouch.target(at: CGPoint(x: x, y: y), selectedStrip: strip)
    }

    // MARK: Strip frame

    func testTheStripStartsUnderThePlayheadAtTimeZero() {
        let s = strip()
        XCTAssertEqual(s.minX, playheadX)
        XCTAssertEqual(s.width, 500)
        XCTAssertEqual(s.minY, stripTop)
        XCTAssertEqual(s.height, stripHeight)
    }

    func testTheStripMovesLeftAsThePlayheadMovesOn() {
        XCTAssertEqual(strip(start: 4, currentTime: 3).minX, playheadX + 50)
        XCTAssertEqual(strip(currentTime: 2, pps: 100).minX, playheadX - 200)
    }

    func testAVeryShortClipIsStillEightPointsWide() {
        XCTAssertEqual(strip(duration: 0.01).width, 8)
    }

    // MARK: Which control

    /// Found 5 of prompt 319: the playhead at the clip's start puts the playhead line on the middle
    /// of the leading handle. A drag there trims.
    func testOnThePlayheadLineAtTheClipStartIsTheLeadingHandle() {
        XCTAssertEqual(target(playheadX, stripMidY, strip()), .trimLeading)
    }

    func testTheLeadingHandleAreaIs44PointsWideCentredOnTheEdge() {
        let s = strip()
        XCTAssertEqual(target(s.minX - 22, stripMidY, s), .trimLeading)
        XCTAssertEqual(target(s.minX + 22, stripMidY, s), .trimLeading)
        XCTAssertEqual(target(s.minX - 23, stripMidY, s), .scrub)
        XCTAssertEqual(target(s.minX + 23, stripMidY, s), .scrub)
    }

    func testTheTrailingHandleAreaIs44PointsWideCentredOnTheEdge() {
        let s = strip(currentTime: 10)   // the playhead at the clip's end
        XCTAssertEqual(s.maxX, playheadX)
        XCTAssertEqual(target(playheadX, stripMidY, s), .trimTrailing)
        XCTAssertEqual(target(s.maxX - 22, stripMidY, s), .trimTrailing)
        XCTAssertEqual(target(s.maxX + 22, stripMidY, s), .trimTrailing)
        XCTAssertEqual(target(s.maxX - 23, stripMidY, s), .scrub)
        XCTAssertEqual(target(s.maxX + 23, stripMidY, s), .scrub)
    }

    func testTheHandlesAreAsTallAsTheStrip() {
        let s = strip()
        XCTAssertGreaterThanOrEqual(s.height, 44, "the touch area is at least 44 pt tall")
        XCTAssertEqual(target(s.minX, s.minY, s), .trimLeading)
        XCTAssertEqual(target(s.minX, s.maxY, s), .trimLeading)
        XCTAssertEqual(target(s.minX, s.minY - 1, s), .scrub, "the ruler above scrubs")
        XCTAssertEqual(target(s.minX, s.maxY + 1, s), .scrub, "the lane under scrubs")
    }

    func testTheMiddleOfTheClipScrubs() {
        let s = strip()
        XCTAssertEqual(target(s.midX, stripMidY, s), .scrub)
        XCTAssertEqual(target(playheadX + 75, stripMidY, s), .scrub)
    }

    /// Found 4 of prompt 319: a drag that starts in the ruler scrubs, wherever it is along it —
    /// over the handles too.
    func testTheRulerScrubs() {
        let s = strip()
        for x in stride(from: CGFloat(0), through: width, by: 10) {
            XCTAssertEqual(target(x, 9, s), .scrub, "ruler at x \(x)")
            XCTAssertEqual(target(x, 9, nil), .scrub)
        }
    }

    func testWithNoTrimmableSelectionEverythingScrubs() {
        XCTAssertEqual(target(playheadX, stripMidY, nil), .scrub)
        XCTAssertEqual(target(playheadX, stripMidY, .zero), .scrub, "an empty frame has no handles")
    }

    /// A clip narrower than 44 pt: each handle reaches only to the clip's middle.
    func testOnANarrowClipTheHandlesMeetInTheMiddle() {
        let s = strip(duration: 0.4)   // 20 pt
        XCTAssertEqual(s.width, 20)
        XCTAssertEqual(target(s.minX + 9, stripMidY, s), .trimLeading)
        XCTAssertEqual(target(s.maxX - 9, stripMidY, s), .trimTrailing)
        XCTAssertEqual(target(s.minX - 20, stripMidY, s), .trimLeading)
        XCTAssertEqual(target(s.maxX + 20, stripMidY, s), .trimTrailing)
    }

    /// The selected clip's handle area reaches 22 pt over the clip next to it: a drag that starts
    /// there trims the SELECTED clip (intended), and from 23 pt in it scrubs.
    func testAHandleAreaReachesIntoTheNeighbouringStrip() {
        let before = strip(start: 0, duration: 4, currentTime: 4)    // ends under the playhead
        let selected = strip(start: 4, duration: 4, currentTime: 4)  // starts there
        let after = strip(start: 8, duration: 4, currentTime: 4)
        XCTAssertEqual(before.maxX, selected.minX)
        XCTAssertEqual(target(selected.minX - 22, stripMidY, selected), .trimLeading, "22 pt into the clip before")
        XCTAssertEqual(target(selected.minX - 23, stripMidY, selected), .scrub)
        XCTAssertEqual(target(selected.maxX + 22, stripMidY, selected), .trimTrailing, "22 pt into the clip after")
        XCTAssertEqual(target(selected.maxX + 23, stripMidY, selected), .scrub)
        XCTAssertTrue(before.contains(CGPoint(x: selected.minX - 10, y: stripMidY)))
        XCTAssertTrue(after.contains(CGPoint(x: selected.maxX + 10, y: stripMidY)))
    }

    func testTheStripsExactTopAndBottomEdges() {
        let s = strip()
        for x in [s.minX, s.maxX] {
            XCTAssertNotEqual(target(x, s.minY, s), .scrub, "the top edge is the handle")
            XCTAssertNotEqual(target(x, s.maxY, s), .scrub, "the bottom edge is the handle")
            XCTAssertEqual(target(x, s.minY - 0.5, s), .scrub)
            XCTAssertEqual(target(x, s.maxY + 0.5, s), .scrub)
        }
        XCTAssertEqual(target(s.midX, s.minY, s), .scrub, "the edge of the strip's middle scrubs")
    }

    // MARK: Tap or drag

    func testATouchIsADragOnceItHasMovedThreePoints() {
        XCTAssertFalse(StudioTimelineTouch.claims(translation: .zero))
        XCTAssertFalse(StudioTimelineTouch.claims(translation: CGSize(width: 2, height: 2)))
        XCTAssertTrue(StudioTimelineTouch.claims(translation: CGSize(width: 3, height: 0)))
        XCTAssertTrue(StudioTimelineTouch.claims(translation: CGSize(width: 0, height: -3)))
        XCTAssertTrue(StudioTimelineTouch.claims(translation: CGSize(width: -6, height: 0)))
    }

    /// The review of #506: a short drag (3–10 pt) also fired the tap, so a trim nudge that started
    /// over the neighbouring clip could select it. A touch is a tap or a drag, never both.
    func testAShortDragIsNeverAlsoATap() {
        XCTAssertEqual(StudioTimelineTouch.outcome(claimed: true, translation: CGSize(width: 6, height: 0)), .drag)
        XCTAssertEqual(StudioTimelineTouch.outcome(claimed: true, translation: CGSize(width: 3, height: 0)), .drag)
        // Claimed, then back to where it started: still the drag (it trims by 0), not a tap.
        XCTAssertEqual(StudioTimelineTouch.outcome(claimed: true, translation: .zero), .drag)
    }

    func testAStillTouchIsATap() {
        XCTAssertEqual(StudioTimelineTouch.outcome(claimed: false, translation: .zero), .tap)
        XCTAssertEqual(StudioTimelineTouch.outcome(claimed: false, translation: CGSize(width: 2, height: -1)), .tap)
    }

    func testAMoveThatWasNeverClaimedDoesNothing() {
        XCTAssertEqual(StudioTimelineTouch.outcome(claimed: false, translation: CGSize(width: 8, height: 0)), .nothing)
    }

    // MARK: Which clip a tap selects

    func testATapSelectsTheStripUnderIt() {
        let a = strip(start: 0, duration: 2), b = strip(start: 2, duration: 3)
        let strips = [(id: "a", frame: a), (id: "b", frame: b)]
        XCTAssertEqual(StudioTimelineTouch.clip(tappedAt: CGPoint(x: a.midX, y: stripMidY), strips: strips), "a")
        XCTAssertEqual(StudioTimelineTouch.clip(tappedAt: CGPoint(x: b.midX, y: stripMidY), strips: strips), "b")
        XCTAssertNil(StudioTimelineTouch.clip(tappedAt: CGPoint(x: a.midX, y: 9), strips: strips), "the ruler")
        XCTAssertNil(StudioTimelineTouch.clip(tappedAt: CGPoint(x: a.midX, y: stripTop + stripHeight + 20),
                                              strips: strips), "the lane under the clips")
        XCTAssertNil(StudioTimelineTouch.clip(tappedAt: CGPoint(x: b.maxX + 5, y: stripMidY), strips: strips),
                     "after the last clip")
    }

    func testWhereStripsOverlapTheLaterOneIsTapped() {
        // A 1 s transition: b starts 1 s before a ends.
        let a = strip(start: 0, duration: 3), b = strip(start: 2, duration: 3)
        let strips = [(id: "a", frame: a), (id: "b", frame: b)]
        XCTAssertEqual(StudioTimelineTouch.clip(tappedAt: CGPoint(x: b.minX + 10, y: stripMidY), strips: strips), "b")
    }

    // MARK: x → time

    func testDraggingLeftMovesThePlayheadForward() {
        XCTAssertEqual(StudioTimelineTouch.scrubTime(startTime: 0, dragX: -150, pointsPerSecond: 50, total: 10),
                       3, accuracy: 1e-9)
        XCTAssertEqual(StudioTimelineTouch.scrubTime(startTime: 5, dragX: 100, pointsPerSecond: 50, total: 10),
                       3, accuracy: 1e-9)
        XCTAssertEqual(StudioTimelineTouch.scrubTime(startTime: 5, dragX: -100, pointsPerSecond: 200, total: 10),
                       5.5, accuracy: 1e-9)
    }

    func testAScrubStaysInsideTheTimeline() {
        XCTAssertEqual(StudioTimelineTouch.scrubTime(startTime: 1, dragX: 500, pointsPerSecond: 50, total: 10), 0)
        XCTAssertEqual(StudioTimelineTouch.scrubTime(startTime: 9, dragX: -500, pointsPerSecond: 50, total: 10), 10)
        XCTAssertEqual(StudioTimelineTouch.scrubTime(startTime: 0, dragX: -50, pointsPerSecond: 50, total: 0), 0)
    }

    func testANoZoomScrubDoesNotMove() {
        XCTAssertEqual(StudioTimelineTouch.scrubTime(startTime: 4, dragX: -50, pointsPerSecond: 0, total: 10), 4)
    }

    func testATrimDragIsInSourceSeconds() {
        XCTAssertEqual(StudioTimelineTouch.trimDeltaSeconds(dragX: 100, pointsPerSecond: 50, speed: 1), 2, accuracy: 1e-9)
        XCTAssertEqual(StudioTimelineTouch.trimDeltaSeconds(dragX: 100, pointsPerSecond: 50, speed: 2), 4, accuracy: 1e-9)
        XCTAssertEqual(StudioTimelineTouch.trimDeltaSeconds(dragX: -25, pointsPerSecond: 50, speed: 0.5), -0.25, accuracy: 1e-9)
        XCTAssertEqual(StudioTimelineTouch.trimDeltaSeconds(dragX: 100, pointsPerSecond: 0, speed: 1), 0)
    }
}
