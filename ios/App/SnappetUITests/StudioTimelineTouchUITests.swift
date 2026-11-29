import XCTest

/// Prompt 324: where a touch on the Studio timeline goes.
///
/// Two faults found by the device test pass (prompt 319; the first also on the simulator in 306):
/// a drag that starts in the ruler (the seconds row above the clips) did not move the playhead, and
/// with the playhead at the clip's start the playhead line covered the middle of the leading trim
/// handle, so a drag there scrubbed instead of trimming.
///
/// Uses the heart-rate timing seed (prompt 306): clip A plays a generated 10 s video, never baked,
/// so the simulator has a real preview, a known source length (trim handles show) and the
/// invisible read-outs `studioDebug.playhead` / `studioDebug.total`.
@MainActor
final class StudioTimelineTouchUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += ["-uiTestSeedStudioHRTiming"]
        app.launchOnTestStore()
    }

    private let sessionName = "HR Timing Check"
    /// Clip A's thumbnail badge in the session (the row's offset).
    private let clipOffset = 60
    /// The timeline's starting zoom: 50 points a second.
    private let pointsPerSecond = 50.0

    // MARK: Tests

    /// A drag that starts in the ruler moves the playhead as a drag on the clips does, and the
    /// playhead stays where the drag left it.
    func testADragInTheRulerScrubsAndSettles() throws {
        try openStudio()
        let start = try playhead()
        XCTAssertEqual(start, 0, accuracy: 0.001, "the Studio opens at the start")

        let clip = timelineClip()
        // The ruler is the row above the clip strip (the strip starts 4 points under it, the ruler
        // is 18 points tall): its middle is 13 points above the strip's top.
        let rulerY = clip.frame.minY - 13
        let x = playheadX()
        drag(from: CGPoint(x: x + 75, y: rulerY), by: -150)
        let moved = try playhead()
        XCTAssertEqual(moved - start, 150 / pointsPerSecond, accuracy: 0.6,
                       "a 150-point drag from the ruler moves the playhead 3 s (it moved \(moved - start) s)")
        sleep(1)
        XCTAssertEqual(try playhead(), moved, accuracy: 0.001, "the playhead settles where the drag left it")
        XCTAssertEqual(try total(), 10, accuracy: 0.05, "a scrub trims nothing")

        // Anywhere along the ruler, and on the selected clip itself (before the fix, a band of the
        // ruler over the clip's start and the whole selected clip did not scrub): 25 points, half
        // a second, from each.
        // (At 3 s the clip's start is 150 points left of the playhead: from the ruler that is a
        // scrub too; on the clip it is the leading handle, so the clip's row starts 100 points left.)
        for (name, y, offsets) in [("ruler", rulerY, [-150.0, -100, -60, -30, 30, 75, 150]),
                                   ("selected clip", clip.frame.midY, [-100.0, -60, -30, 30, 75, 150])] {
            for dx in offsets {
                let before = try playhead()
                drag(from: CGPoint(x: x + dx, y: y), by: -25)
                let after = try playhead()
                print(String(format: "StudioTimelineTouch %@ at %+.0f: %.3f → %.3f", name, dx, before, after))
                XCTAssertEqual(after - before, 0.5, accuracy: 0.2,
                               "a 25-point drag from the \(name) at \(dx) points from the playhead moves it half a second")
            }
            // Back to 3 s from the lane under the clip.
            drag(from: CGPoint(x: x - 100, y: clip.frame.maxY + 25), by: 175)
        }

        // And back, from the ruler again, to before the start: it stops at 0.
        drag(from: CGPoint(x: x - 100, y: rulerY), by: 250)
        let back = try playhead()
        XCTAssertEqual(back, 0, accuracy: 0.05, "a drag back from the ruler returns to the start")
        sleep(1)
        XCTAssertEqual(try playhead(), back, accuracy: 0.001, "and stays there")
        XCTAssertEqual(try total(), 10, accuracy: 0.05, "no scrub trimmed the clip")
        print(String(format: "StudioTimelineTouch ruler: %.3f → %.3f → %.3f", start, moved, back))
        closeStudio()
    }

    /// With the playhead at the clip's start the playhead line is on the leading trim handle. A drag
    /// that starts on the line, on the handle, trims the clip and does not scrub.
    func testTheLeadingHandleTrimsWithThePlayheadAtTheClipStart() throws {
        try openStudio()
        XCTAssertEqual(try playhead(), 0, accuracy: 0.001, "the Studio opens at the start")
        XCTAssertEqual(try total(), 10, accuracy: 0.05, "the clip is 10 s long")
        let clip = timelineClip()
        XCTAssertTrue(clip.label.hasSuffix("selected"), "the opened clip is selected (its trim handles show): \(clip.label)")

        // On the playhead line, 15 points above the strip's middle (still on the 44-point handle).
        // Before the fix this drag did not trim on the simulator: the line took it.
        let x = playheadX()
        drag(from: CGPoint(x: x, y: clip.frame.midY - 15), by: 100)
        let trimmed = try total()
        XCTAssertEqual(trimmed, 10 - 100 / pointsPerSecond, accuracy: 0.3,
                       "dragging the leading handle 100 points trims 2 s off the start (total now \(trimmed) s)")
        XCTAssertEqual(try playhead(), 0, accuracy: 0.05, "the drag trimmed; it did not move the playhead")
        XCTAssertTrue(app.buttons["studioUndo"].isEnabled, "the trim is one edit")
        print(String(format: "StudioTimelineTouch leading trim: total %.3f, playhead %@", trimmed, debug("playhead")))

        // Undo brings the clip back.
        app.buttons["studioUndo"].tap()
        let restored = expectation(for: NSPredicate(format: "label == '10.000'"), evaluatedWith: any("studioDebug.total"))
        wait(for: [restored], timeout: 10)

        // The rest of the handle's touch area: on the line at the strip's middle and 15 points below
        // it, and, 44 points wide centred on the edge, 15 points left of the line (outside the clip,
        // past the 12-point handle drawn) and 15 points right of it (before the fix: no trim).
        for (dx, dy) in [(0.0, 0.0), (0, 15), (-15, 0), (15, 0)] {
            drag(from: CGPoint(x: x + dx, y: clip.frame.midY + dy), by: 50)
            let t = try total()
            XCTAssertEqual(t, 9, accuracy: 0.3, "a 50-point drag at (\(dx), \(dy)) from the edge's middle trims 1 s (total \(t) s)")
            XCTAssertEqual(try playhead(), 0, accuracy: 0.05, "and does not scrub")
            app.buttons["studioUndo"].tap()
            wait(for: [expectation(for: NSPredicate(format: "label == '10.000'"),
                                   evaluatedWith: any("studioDebug.total"))], timeout: 10)
        }
        closeStudio()
    }

    // MARK: Driving the timeline

    /// The clip's strip, found by its VoiceOver label: the timeline's own identifier
    /// (`studioTimeline`) is the one XCUITest sees on the elements inside it.
    private func timelineClip() -> XCUIElement {
        let clip = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Video clip'")).firstMatch
        XCTAssertTrue(clip.waitForExistence(timeout: 5), "the clip strip is on the timeline")
        return clip
    }

    /// The playhead line's x (the line stays in the middle of the timeline).
    private func playheadX() -> CGFloat {
        let playhead = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Playhead'")).firstMatch
        XCTAssertTrue(playhead.waitForExistence(timeout: 5))
        return playhead.frame.midX
    }

    /// A slow horizontal drag from `point` (screen points) by `dx` points, then a short wait.
    private func drag(from point: CGPoint, by dx: CGFloat) {
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let from = origin.withOffset(CGVector(dx: point.x, dy: point.y))
        from.press(forDuration: 0.15, thenDragTo: from.withOffset(CGVector(dx: dx, dy: 0)),
                   withVelocity: .slow, thenHoldForDuration: 0.4)
        usleep(500_000)
    }

    private func playhead() throws -> Double { try XCTUnwrap(Double(debug("playhead"))) }

    /// The timeline's length: a trim of the only clip changes it.
    private func total() throws -> Double {
        // A trim rebuilds the preview; wait until the length has stopped changing.
        var value = try XCTUnwrap(Double(debug("total")))
        for _ in 0 ..< 10 {
            usleep(300_000)
            let next = try XCTUnwrap(Double(debug("total")))
            if next == value { break }
            value = next
        }
        return value
    }

    // MARK: Getting there

    private func any(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func debug(_ name: String) -> String { any("studioDebug.\(name)").label }

    /// App Library → Gym Tracker → History → the seeded session → clip A's thumbnail ("Edit this
    /// clip"), and wait for the preview.
    private func openStudio() throws {
        XCTAssertTrue(app.tabBars.buttons["Apps"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Apps"].tap()
        let card = app.buttons["moduleCard.workout-log"]
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        card.tap()
        let history = app.segmentedControls.buttons["History"]
        XCTAssertTrue(history.waitForExistence(timeout: 8))
        history.tap()
        let row = app.staticTexts[sessionName]
        XCTAssertTrue(row.waitForExistence(timeout: 8), "the seeded session is in History")
        row.tap()

        let thumb = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == 'mediaThumb' AND label == %@", "Video at +\(clipOffset)s")).firstMatch
        for _ in 0 ..< 8 where !(thumb.exists && thumb.isHittable) { app.swipeUp() }
        XCTAssertTrue(thumb.waitForExistence(timeout: 5), "clip A's thumbnail is in the session")
        thumb.tap()
        XCTAssertTrue(app.buttons["studioClose"].waitForExistence(timeout: 10), "the clip opens in the Studio")
        let ready = expectation(for: NSPredicate(format: "label == 'ready'"), evaluatedWith: any("studioDebug.phase"))
        wait(for: [ready], timeout: 45)
    }

    private func closeStudio() {
        app.buttons["studioClose"].tap()
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.buttons["studioClose"])
        wait(for: [gone], timeout: 10)
    }
}
