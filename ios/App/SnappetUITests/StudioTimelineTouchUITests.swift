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
        // Wait until the read-out stops changing (a late player tick would move it back).
        XCTAssertEqual(try settledPlayhead(), moved, accuracy: 0.05, "the playhead settles where the drag left it")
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
        XCTAssertEqual(try settledPlayhead(), back, accuracy: 0.05, "and stays there")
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

    /// The whole session's Studio (three 10 s clips): a tap selects the clip under it; a short
    /// drag (6 pt) that starts on the selected clip's trailing handle, over the NEXT clip, trims the
    /// selected clip and leaves the selection alone (review of #506: the drag also fired a tap); the
    /// trailing handle trims; a short scrub on another clip does not select it.
    func testATapSelectsAndAShortDragNeverChangesTheSelection() throws {
        try openWholeSessionStudio()
        let fullLength = try total()
        XCTAssertGreaterThan(fullLength, 15, "more than one clip on the timeline (total \(fullLength) s)")
        let x = playheadX()
        // Play to 9 s from the lane: the first clip's end is then 50 points right of the playhead,
        // and the second clip starts there.
        let laneY = try XCTUnwrap(strips().first).frame.maxY + 25
        // (Two drags: one of 450 points would leave the screen.)
        drag(from: CGPoint(x: x + 150, y: laneY), by: -300)
        drag(from: CGPoint(x: x + 100, y: laneY), by: -150)
        XCTAssertEqual(try settledPlayhead(), 9, accuracy: 0.6)

        var (first, second) = try firstTwoStrips()
        XCTAssertEqual(first.frame.maxX, second.frame.minX, accuracy: 3, "the second clip starts where the first ends")
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: first.frame.maxX - 60, dy: first.frame.midY)).tap()
        (first, second) = try firstTwoStrips()
        XCTAssertTrue(first.label.hasSuffix("selected"), "a tap selects the clip under it: \(first.label)")
        XCTAssertFalse(second.label.hasSuffix("selected"), second.label)
        let edge = first.frame.maxX

        // 6 points left, starting 12 points over the second clip (inside the first clip's trailing
        // handle area): trims 0.12 s off the first clip's end; the first clip stays selected.
        drag(from: CGPoint(x: edge + 12, y: first.frame.midY), by: -6)
        let nudged = try total()
        XCTAssertEqual(fullLength - nudged, 6 / pointsPerSecond, accuracy: 0.06,
                       "the short drag trimmed the selected clip (total \(fullLength) → \(nudged) s)")
        (first, second) = try firstTwoStrips()
        XCTAssertTrue(first.label.hasSuffix("selected"), "the nudge did not change the selection: \(first.label)")
        XCTAssertFalse(second.label.hasSuffix("selected"), "the clip under the nudge was not selected: \(second.label)")
        try undoToLength(fullLength)

        // The trailing handle itself, 50 points left: 1 s off the end.
        drag(from: CGPoint(x: edge, y: first.frame.midY), by: -50)
        let trimmed = try total()
        XCTAssertEqual(fullLength - trimmed, 1, accuracy: 0.3, "the trailing handle trims (total \(trimmed) s)")
        try undoToLength(fullLength)

        // Tap the second clip: it is selected, the first is not.
        (first, second) = try firstTwoStrips()
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: second.frame.minX + 60, dy: second.frame.midY)).tap()
        (first, second) = try firstTwoStrips()
        XCTAssertTrue(second.label.hasSuffix("selected"), "a tap selects the other clip: \(second.label)")
        XCTAssertFalse(first.label.hasSuffix("selected"), first.label)

        // A 6-point drag on the first clip's middle is a scrub, not a tap: the selection stays.
        let before = try playhead()
        drag(from: CGPoint(x: first.frame.maxX - 100, y: first.frame.midY), by: -6)
        XCTAssertEqual(try settledPlayhead() - before, 6 / pointsPerSecond, accuracy: 0.06, "a short drag scrubs")
        (first, second) = try firstTwoStrips()
        XCTAssertFalse(first.label.hasSuffix("selected"), "a short drag does not select: \(first.label)")
        XCTAssertTrue(second.label.hasSuffix("selected"), second.label)
        XCTAssertEqual(try total(), fullLength, accuracy: 0.01, "nothing was trimmed")
        closeStudio()
    }

    /// Prompt 329 (a touch on the canvas, not the timeline; here for the seed and the helpers): a
    /// short text's corner handle has a touch target of at least 44 points that reaches out past the
    /// text's box. A drag that starts there, outside the box, makes the text bigger about its
    /// centre, as one undo step; a pinch still resizes it.
    func testDraggingATextCornerMakesItBigger() throws {
        try openStudio()
        addText("Hi")
        // The canvas sits inside the preview, whose identifier replaces its elements' own: find
        // the text and its handles by their labels.
        let chip = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == 'Text overlay' AND value == 'Hi'")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "the text is on the canvas")
        let handle = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == 'Resize text, bottom-right corner'")).firstMatch
        XCTAssertTrue(handle.waitForExistence(timeout: 5), "the selected text shows its corner handles")
        XCTAssertEqual(app.descendants(matching: .any)
                        .matching(NSPredicate(format: "label BEGINSWITH 'Resize text,'")).count, 4,
                       "four corner handles")

        let before = chip.frame
        let target = handle.frame
        print("StudioTimelineTouch text corner: text \(before), bottom-right target \(target)")
        XCTAssertGreaterThanOrEqual(target.width, 43.5, "the handle's touch target is at least 44 points: \(target)")
        XCTAssertGreaterThanOrEqual(target.height, 43.5)
        XCTAssertGreaterThan(target.midX, before.maxX, "the target's middle is outside the text's box")
        XCTAssertGreaterThan(target.midY, before.maxY)

        // From the target's middle (outside the box), 16 points right and 8 down: within the Size
        // slider's range (a pull that needs more than 3× is held at 3×).
        // Screen coordinates, not the handle's: the handle moves with the scale it drives.
        let from = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: target.midX, dy: target.midY))
        from.press(forDuration: 0.2, thenDragTo: from.withOffset(CGVector(dx: 16, dy: 8)),
                   withVelocity: .slow, thenHoldForDuration: 0.3)
        _ = frame(of: chip, once: { $0.width > before.width + 5 })
        let grown = settledFrame(of: chip)
        print("StudioTimelineTouch text corner: after the drag \(grown)")
        XCTAssertGreaterThan(grown.width, before.width + 5, "the corner drag makes the text bigger: \(before) → \(grown)")
        // The box's corner follows the finger: pulled 16 × 8 points, it is that far out along the
        // centre-to-corner line (the box has a margin that does not scale, so the box, not the
        // text, is what follows). Within 4 points.
        let (hw, hh) = (before.width / 2, before.height / 2)
        let along = ((hw + 16) * hw + (hh + 8) * hh) / hypot(hw, hh)
        XCTAssertEqual(hypot(grown.width / 2, grown.height / 2), along, accuracy: 3,
                       "the box's corner is where the finger left it: \(before) → \(grown)")
        XCTAssertGreaterThan(grown.height, before.height, "in both directions")
        XCTAssertEqual(grown.midX, before.midX, accuracy: 3, "it grows about its centre")
        XCTAssertEqual(grown.midY, before.midY, accuracy: 3)

        // One undo step brings it back.
        app.buttons["studioUndo"].tap()
        let restored = frame(of: chip, once: { abs($0.width - before.width) < 2 })
        XCTAssertEqual(restored.width, before.width, accuracy: 2, "one undo puts the size back")

        // A pinch still resizes it. Deselected first, so no handle's inner part lies under a finger.
        let preview = any("studioPreview")
        preview.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.92)).tap()
        let deselected = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: handle)
        wait(for: [deselected], timeout: 5)
        chip.pinch(withScale: 2, velocity: 1)
        let pinched = frame(of: chip, once: { $0.width > before.width + 10 })
        print("StudioTimelineTouch text corner: after a pinch \(pinched)")
        XCTAssertGreaterThan(pinched.width, before.width + 10, "a pinch makes the text bigger: \(before) → \(pinched)")
        closeStudio()
    }

    /// The element's frame once it has stopped changing (the same three reads 0.3 s apart, at most 6 s).
    private func settledFrame(of element: XCUIElement) -> CGRect {
        var last = element.frame, same = 0
        for _ in 0 ..< 20 where same < 2 {
            usleep(300_000)
            let now = element.frame
            same = now == last ? same + 1 : 0
            last = now
        }
        return last
    }

    /// The element's frame once `condition` holds (or after 6 s).
    private func frame(of element: XCUIElement, once condition: (CGRect) -> Bool) -> CGRect {
        var frame = element.frame
        for _ in 0 ..< 20 where !condition(frame) {
            usleep(300_000)
            frame = element.frame
        }
        return frame
    }

    /// The action bar's Text → type → Add. The new text is selected.
    private func addText(_ text: String) {
        let addText = app.buttons["studioAddText"]
        let bar = app.scrollViews["studioActionBar"]
        for _ in 0 ..< 3 where !addText.isHittable { bar.swipeLeft() }
        addText.tap()
        let alert = app.alerts["Add text"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "the Add text alert")
        alert.textFields.firstMatch.tap()
        alert.textFields.firstMatch.typeText(text)
        alert.buttons["Add"].tap()
    }

    /// The clip strips, left to right.
    private func strips() -> [XCUIElement] {
        let all = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Video clip'")).allElementsBoundByIndex
        return all.sorted { $0.frame.minX < $1.frame.minX }
    }

    private func firstTwoStrips() throws -> (XCUIElement, XCUIElement) {
        let s = strips()
        XCTAssertGreaterThanOrEqual(s.count, 2, "two clip strips")
        return (try XCTUnwrap(s.first), s[1])
    }

    private func undoToLength(_ length: Double) throws {
        app.buttons["studioUndo"].tap()
        for _ in 0 ..< 30 where abs(try total() - length) > 0.01 { usleep(300_000) }
        XCTAssertEqual(try total(), length, accuracy: 0.01, "undo brings the clip back")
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

    /// The playhead once its read-out has stopped changing: the same value three reads in a row,
    /// 0.3 s apart (at most 6 s).
    private func settledPlayhead() throws -> Double {
        var last = try playhead(), same = 0
        for _ in 0 ..< 20 where same < 2 {
            usleep(300_000)
            let now = try playhead()
            same = now == last ? same + 1 : 0
            last = now
        }
        XCTAssertGreaterThanOrEqual(same, 2, "the playhead read-out stopped changing")
        return last
    }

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
        try openSession()
        let thumb = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == 'mediaThumb' AND label == %@", "Video at +\(clipOffset)s")).firstMatch
        for _ in 0 ..< 8 where !(thumb.exists && thumb.isHittable) { app.swipeUp() }
        XCTAssertTrue(thumb.waitForExistence(timeout: 5), "clip A's thumbnail is in the session")
        thumb.tap()
        try waitForTheEditor()
    }

    /// "Edit in Video Studio": the whole session's Studio, with all three seeded clips.
    private func openWholeSessionStudio() throws {
        try openSession()
        let open = app.buttons["openStudio"]
        for _ in 0 ..< 8 where !(open.exists && open.isHittable) { app.swipeUp() }
        XCTAssertTrue(open.waitForExistence(timeout: 5), "the session offers Edit in Video Studio")
        open.tap()
        try waitForTheEditor()
    }

    private func waitForTheEditor() throws {
        XCTAssertTrue(app.buttons["studioClose"].waitForExistence(timeout: 10), "the Studio opens")
        let ready = expectation(for: NSPredicate(format: "label == 'ready'"), evaluatedWith: any("studioDebug.phase"))
        wait(for: [ready], timeout: 45)
    }

    private func openSession() throws {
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
    }

    private func closeStudio() {
        app.buttons["studioClose"].tap()
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.buttons["studioClose"])
        wait(for: [gone], timeout: 10)
    }
}
