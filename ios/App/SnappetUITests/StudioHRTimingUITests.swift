import XCTest

/// Prompt 306: heart-rate timing in the RUNNING Studio, through the real editor.
///
/// `-uiTestSeedStudioHRTiming` (`StudioHRTimingSeed`) seeds a session whose heart rate is the ramp
/// `bpm = 60 + seconds / 2` and three clips that all play one generated 10 s video:
/// - A, never baked, filmed from second 60;
/// - B, saved to its original with the first 20 s trimmed off, recording filmed from second 200;
/// - C, saved to its original at 2×, recording filmed from second 120.
///
/// The test opens "Edit this clip" from the session for each clip, switches the heart-rate
/// tile on through the HR tool, moves the playhead by dragging the timeline, and reads the bpm
/// of the preview tile. Because the ramp never repeats a value, the bpm names the second of the session the
/// tile is reading. For clip B it also exports through the Export menu and checks the heart rate
/// the export was given, and what the app's own Photos probe answered for the seeded baked rows.
///
/// The playhead and the unrounded bpm come from invisible elements that exist only on a launch
/// with the seed argument (`StudioHRTimingDebugView`); the number the tile itself shows is read
/// from the tile and must be that bpm rounded.
final class StudioHRTimingUITests: DeviceStepTestCase {
    var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += ["-uiTestSeedStudioHRTiming"]
        app.launchOnTestStore()
        stepApp = app   // every step checks Snappet is in front before it acts (prompt 319)
        launched(screen: "Home")   // a screenshot after every action (prompt 319)
    }

    // MARK: The seed, restated (the test target cannot import the app)

    private let sessionName = "HR Timing Check"
    private func ramp(_ seconds: Double) -> Double { 60 + seconds / 2 }

    private struct SeededClip {
        let name: String
        /// The thumbnail's offset badge: the row's `offsetSec`.
        let offset: Int
        /// When the frame at rendition time `t` was filmed, in seconds from the session's start.
        let capture: (Double) -> Double
    }
    private let clipA = SeededClip(name: "A", offset: 60) { 60 + $0 }
    private let clipB = SeededClip(name: "B", offset: 200) { 200 + 20 + $0 }
    private let clipC = SeededClip(name: "C", offset: 120) { 120 + 2 * $0 }

    /// Half a second of the ramp. The shifts looked for are 20 s (B) and `t` itself (C).
    private let bpmTolerance = 0.25

    // MARK: Tests

    /// One launch for the three clips (a launch and the way to the session take most of a
    /// minute). The session has one Studio project, so the tile switched on in clip A's editor is
    /// the tile clips B and C show: it is added once, through the HR tool, and must be on the
    /// preview of each clip that is opened after.
    func testHeartRateTimingOnUnbakedAndBakedClips() throws {
        try openSession()
        try unbakedClipReadsOffsetPlusTime()
        try clipBakedWithAStartTrimReadsTwentySecondsLaterAndExports()
        try clipBakedAtDoubleSpeedReadsTwoSecondsPerSecond()
    }

    /// Prompt 326. Clip D was saved to its original with the first 4 s cut (recording filmed from
    /// second 30). A start trim of about 2 s is made on the baked video, and the tile at the
    /// start reads second 30 + 4 + trim. Then the seed's stand-in for Photos' "Revert to
    /// Original" (the probe says "no edited video", and the check runs as when the app comes
    /// back): the clip is no longer baked, its trim is 4 s later in the recording, and the tile
    /// at the start reads the same second as before the revert. No note: the trim was kept.
    func testATrimOnABakedClipKeepsItsMomentAfterARevert() throws {
        try openSession()
        let clipD = SeededClip(name: "D", offset: 30) { 30 + 4 + $0 }
        try openStudio(for: clipD)
        addHeartRateTile()
        try trimStart(by: 2)
        let trimmed = try XCTUnwrap(visibleClip())
        XCTAssertEqual(trimmed.rowBaked, true)
        XCTAssertEqual(trimmed.trimStart, 2, accuracy: 0.6, "about 2 s trimmed off the baked video")
        seekToStart()
        let before = try reading()
        XCTAssertEqual(before.bpm, ramp(clipD.capture(trimmed.trimStart + before.time)), accuracy: bpmTolerance,
                       "before the revert the tile reads through the bake's map")

        let revert = any("studioDebug.simulateRevert")
        XCTAssertTrue(revert.waitForExistence(timeout: 5))
        step("Tap the debug \"Revert to Original\" stand-in", screen: "Studio editor") { revert.tap() }
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline, try XCTUnwrap(visibleClip()).rowBaked == true { usleep(300_000) }
        let ready = expectation(for: NSPredicate(format: "label == 'ready'"), evaluatedWith: any("studioDebug.phase"))
        wait(for: [ready], timeout: 30)
        let restored = try XCTUnwrap(visibleClip())
        print("StudioHRTiming revert: \(trimmed.trimStart) on the baked video → \(restored.trimStart) "
              + "on the recording; rowBaked \(String(describing: restored.rowBaked)), map \(String(describing: restored.rowHasMap))")
        XCTAssertNotEqual(restored.rowBaked, true, "the revert was noticed")
        XCTAssertEqual(restored.rowHasMap, false, "the map went with the flag")
        XCTAssertEqual(restored.trimStart, trimmed.trimStart + 4, accuracy: 0.001,
                       "the trim keeps its moment of the recording")
        XCTAssertNil(restored.trimEnd)
        XCTAssertEqual(app.alerts.count, 0, "the trim was kept: no note")

        seekToStart()
        let after = try reading()
        observed(String(format: "Read: trim %.3f → %.3f; start bpm %.2f before, %.2f after",
                        trimmed.trimStart, restored.trimStart, before.bpm, after.bpm), screen: "Studio editor")
        XCTAssertEqual(after.bpm, before.bpm, accuracy: bpmTolerance,
                       "after the revert the tile at the start reads the same second of the session")
        XCTAssertEqual(after.bpm, ramp(30 + restored.trimStart + after.time), accuracy: bpmTolerance)
        closeStudio()
    }

    /// Prompt 311, owed on device 6: the tile follows a drag and a corner resize, paused and
    /// playing, and there is one tile at rest after each. Every picture is of the paused preview
    /// at 0 s (the same frame of the video), so the tile's old place can be compared with the
    /// picture taken before the tile was switched on: a tile left behind there (a double tile)
    /// changes it. A flash at the drop lasts a frame or two and is for the person's eyes.
    func testTheTileFollowsADragAndAResizeWithOneTileAtRest() throws {
        try openSession()
        try openStudio(for: clipA)
        seekToStart()
        let preview = any("studioPreview")
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        sleep(1)
        let plain = XCUIScreen.main.screenshot()
        addHeartRateTile()
        let tiles = app.staticTexts.matching(NSPredicate(format: "identifier == 'studioPreview' AND label CONTAINS 'BPM'"))
        let tile = tiles.firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 5))
        seekToStart()
        sleep(1)
        let start = tile.frame
        // Away from where it is: up when there is room above, else down; far enough that the old and
        // the new box do not overlap.
        let room = start.minY - preview.frame.minY
        let dy = room > start.height + 40 ? -(start.height + 30) : start.height + 30
        var lines: [String] = []

        func checkAtRest(_ name: String, oldBox: CGRect, expectedCenter: CGPoint?) throws -> CGRect {
            seekToStart()
            sleep(1)
            XCTAssertEqual(tiles.count, 1, "\(name): one tile on the canvas")
            let now = tile.frame
            let shot = XCUIScreen.main.screenshot()
            let present = try ScreenshotPixels.meanDifference(plain, shot, in: now)
            var line = String(format: "%@: tile at %.0f,%.0f %.0f×%.0f pt; its box vs no tile %.2f", name,
                              now.minX, now.minY, now.width, now.height, present)
            XCTAssertGreaterThan(present, 4, "\(name): the tile is drawn where its frame is")
            if let expectedCenter {
                let off = hypot(now.midX - expectedCenter.x, now.midY - expectedCenter.y)
                line += String(format: "; %.1f pt from where the finger left it", off)
                XCTAssertLessThan(off, 12, "\(name): the tile follows the finger")
            }
            let old = oldBox.insetBy(dx: 4, dy: 4)
            if !old.intersects(now) {
                let ghost = try ScreenshotPixels.meanDifference(plain, shot, in: old)
                line += String(format: "; its old place vs no tile %.2f", ghost)
                XCTAssertLessThan(ghost, 3, "\(name): nothing is left at the tile's old place (no double tile)")
            }
            print("StudioHRTiming tile \(line)")
            observed("Read: \(line)", screen: "Studio editor")
            lines.append(line)
            return now
        }

        // 1. Paused: drag the tile.
        step("Drag the tile \(Int(dy)) points (paused)", screen: "Studio editor") {
            let from = tile.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            from.press(forDuration: 0.2, thenDragTo: from.withOffset(CGVector(dx: 0, dy: dy)),
                       withVelocity: .slow, thenHoldForDuration: 0.3)
            usleep(800_000)
        }
        let moved = try checkAtRest("paused drag", oldBox: start,
                                    expectedCenter: CGPoint(x: start.midX, y: start.midY + dy))

        // 2. Paused: pull out the corner that faces the middle of the preview (a corner pulled past
        // the preview's edge is held there and does not grow the tile).
        let p = preview.frame
        let right = moved.midX < p.midX, below = moved.midY < p.midY
        let cornerName = "\(below ? "bottom" : "top")-\(right ? "right" : "left")"
        // The handle's own element (its label names the corner). Since prompt 329 the handles show while the
        // tile is selected (the drag above selected it), and the element's frame is the 44-point touch target,
        // centred 14 points out from the corner on each axis, with the 14-point dot on the corner. The drag
        // starts on the dot, 0.18 of the target in from its INNER side (the side toward the tile): where a
        // person grabs it. One aimed at the tile's raw corner was not taken on the phone (fifth pass).
        let handle = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "Resize, \(cornerName) corner")).firstMatch
        XCTAssertTrue(handle.waitForExistence(timeout: 5), "the tile shows its \(cornerName) resize handle")
        XCTAssertGreaterThanOrEqual(handle.frame.width, 43.5, "the handle's element is its touch target: \(handle.frame)")
        XCTAssertLessThan(handle.frame.width, 60, "the handle's element is its touch target, not the tile: \(handle.frame)")
        step("Drag the tile's \(cornerName) corner 40 points out (paused)", screen: "Studio editor") {
            let corner = handle.coordinate(withNormalizedOffset: CGVector(dx: right ? 0.2 : 0.8, dy: below ? 0.2 : 0.8))
            corner.press(forDuration: 0.2, thenDragTo: corner.withOffset(CGVector(dx: right ? 40 : -40, dy: below ? 20 : -20)),
                         withVelocity: .slow, thenHoldForDuration: 0.3)
            usleep(800_000)
        }
        let resized = try checkAtRest("corner resize", oldBox: moved, expectedCenter: nil)
        XCTAssertGreaterThan(resized.width, moved.width + 10, "the corner drag makes the tile bigger")

        // 3. Playing: drag it back.
        let play = app.buttons["studioPlayPause"]
        step("Tap Play", screen: "Studio editor — playing") { play.tap(); usleep(700_000) }
        step("Drag the tile \(Int(-dy)) points (playing)", screen: "Studio editor — playing") {
            let from = tile.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            from.press(forDuration: 0.2, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -dy)),
                       withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        step("Tap Pause", screen: "Studio editor") { play.tap(); usleep(500_000) }
        _ = try checkAtRest("playing drag", oldBox: resized,
                            expectedCenter: CGPoint(x: resized.midX, y: resized.midY - dy))
        closeStudio()
    }

    /// Prompt 329 (review of #517): the tile's corner handles reach 36 points past the tile, but only
    /// while the tile is selected. A text placed just off the tile's corner, with nothing selected,
    /// can be tapped (selected) and dragged there, and its own corner handle whose touch target lies
    /// over the tile resizes the text, not the tile.
    func testATextByTheTileCornerIsTappedDraggedAndResized() throws {
        try openSession()
        try openStudio(for: clipA)
        seekToStart()
        let preview = any("studioPreview")
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        addHeartRateTile()
        let tile = app.staticTexts.matching(NSPredicate(format: "identifier == 'studioPreview' AND label CONTAINS 'BPM'")).firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 5))
        seekToStart()

        addText("Hi")
        let chip = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == 'Text overlay' AND value == 'Hi'")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "the text is on the canvas")
        // Read with the text selected: the preview is laid out again when the selection changes
        // (a selected text has its bar under the preview).
        let t = settledFrame(of: tile), p = preview.frame
        // The tile's corner that faces the middle of the preview, and which way it faces.
        let sx: CGFloat = t.midX < p.midX ? 1 : -1, sy: CGFloat = t.midY < p.midY ? 1 : -1
        let corner = CGPoint(x: sx > 0 ? t.maxX : t.minX, y: sy > 0 ? t.maxY : t.minY)
        // Its box's near corner 8 points off the tile's corner, on the diagonal.
        let box0 = chip.frame
        let goal = CGPoint(x: corner.x + sx * (box0.width / 2 + 8), y: corner.y + sy * (box0.height / 2 + 8))
        step("Drag the text next to the tile's corner", screen: "Studio editor") {
            let from = chip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            from.press(forDuration: 0.2, thenDragTo: from.withOffset(CGVector(dx: goal.x - box0.midX, dy: goal.y - box0.midY)),
                       withVelocity: .slow, thenHoldForDuration: 0.3)
            usleep(800_000)
        }
        let box = settledFrame(of: chip)
        XCTAssertLessThan(hypot(box.midX - goal.x, box.midY - goal.y), 6, "the text is by the tile's corner: \(box), tile \(t)")
        XCTAssertFalse(box.intersects(t), "and off the tile")

        // Nothing selected: no handles at all.
        let handles = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Resize'"))
        // A spot of the preview 60 points clear of the tile and the text.
        let spots = [0.15, 0.5, 0.85].flatMap { fy in [0.15, 0.5, 0.85].map { fx in
            CGPoint(x: p.minX + p.width * fx, y: p.minY + p.height * fy) } }
        let empty = try XCTUnwrap(spots.first { !t.insetBy(dx: -60, dy: -60).contains($0) && !box.insetBy(dx: -60, dy: -60).contains($0) },
                                  "an empty spot on the preview (tile \(t), text \(box), preview \(p))")
        step("Tap an empty spot of the preview (deselect)", screen: "Studio editor") {
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: empty.x, dy: empty.y)).tap()
            usleep(600_000)
        }
        XCTAssertEqual(handles.count, 0, "nothing is selected, no handles show (tapped \(empty); tile \(t), text \(box)): "
                       + handles.allElementsBoundByIndex.map { $0.label }.joined(separator: "; "))

        // The preview is laid out again when the selection changes (a selected text has its bar
        // under it): read the tile and the text again each time.
        let tileFree = settledFrame(of: tile), boxFree = settledFrame(of: chip)
        XCTAssertFalse(boxFree.intersects(tileFree), "the text is still off the tile: \(boxFree), tile \(tileFree)")
        // A tap on the text 12 points in from its corner by the tile (about 22 points from the
        // tile's corner on each axis: inside the tile's handle target when the tile is selected).
        let near = CGPoint(x: (sx > 0 ? boxFree.minX : boxFree.maxX) + sx * 12,
                           y: (sy > 0 ? boxFree.minY : boxFree.maxY) + sy * 12)
        step("Tap the text by the tile's corner", screen: "Studio editor") {
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: near.x, dy: near.y)).tap()
            usleep(600_000)
        }
        let textHandles = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Resize text'"))
        XCTAssertEqual(textHandles.count, 4, "the tap selected the text (tapped \(near); text \(boxFree); tile \(tileFree)): "
                       + "handles " + handles.allElementsBoundByIndex.map { $0.label }.joined(separator: "; "))
        XCTAssertEqual(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Resize,'")).count, 0,
                       "the tile is not selected")
        let tileNow = settledFrame(of: tile), boxNow = settledFrame(of: chip)

        // The text's corner handle that faces the tile: its touch target is over the tile.
        let name = "\(sy > 0 ? "top" : "bottom")-\(sx > 0 ? "left" : "right")"
        let handle = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "Resize text, \(name) corner")).firstMatch
        XCTAssertTrue(handle.waitForExistence(timeout: 5))
        XCTAssertTrue(handle.frame.intersects(tileNow), "the handle's target lies over the tile: \(handle.frame), tile \(tileNow)")
        step("Drag the text's \(name) corner out (over the tile)", screen: "Studio editor") {
            // Screen coordinates, not the handle's: the handle moves with the scale it drives.
            let h = handle.frame
            let from = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: h.midX, dy: h.midY))
            from.press(forDuration: 0.2, thenDragTo: from.withOffset(CGVector(dx: -sx * 30, dy: -sy * 15)),
                       withVelocity: .slow, thenHoldForDuration: 0.3)
            usleep(800_000)
        }
        let grown = settledFrame(of: chip)
        print("StudioHRTiming text by the tile: \(boxNow) → \(grown); tile \(tileNow) → \(tile.frame)")
        XCTAssertGreaterThan(grown.width, boxNow.width + 10, "the text's corner made the text bigger: \(boxNow) → \(grown)")
        XCTAssertEqual(tile.frame, tileNow, "the tile did not resize")
        step("Tap Undo", screen: "Studio editor") { app.buttons["studioUndo"].tap(); usleep(800_000) }
        XCTAssertEqual(settledFrame(of: chip).width, boxNow.width, accuracy: 2, "one undo puts the text's size back")

        // A drag from 12 points in from the same corner moves the text (away from the tile).
        let grab = CGPoint(x: (sx > 0 ? boxNow.minX : boxNow.maxX) + sx * 12,
                           y: (sy > 0 ? boxNow.minY : boxNow.maxY) + sy * 12)
        step("Drag the text from by the tile's corner", screen: "Studio editor") {
            let from = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: grab.x, dy: grab.y))
            from.press(forDuration: 0.2, thenDragTo: from.withOffset(CGVector(dx: sx * 30, dy: sy * 30)),
                       withVelocity: .slow, thenHoldForDuration: 0.3)
            usleep(800_000)
        }
        let moved = settledFrame(of: chip)
        XCTAssertEqual(moved.midX - boxNow.midX, sx * 30, accuracy: 6, "the text moved with the finger: \(boxNow) → \(moved)")
        XCTAssertEqual(moved.midY - boxNow.midY, sy * 30, accuracy: 6)
        XCTAssertEqual(moved.width, boxNow.width, accuracy: 2, "and kept its size")
        XCTAssertEqual(tile.frame, tileNow, "the tile did not move")

        // The tile selected: its four handles show, the text's do not.
        step("Tap the tile (select it)", screen: "Studio editor") { tile.tap(); usleep(600_000) }
        XCTAssertEqual(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Resize,'")).count, 4,
                       "the selected tile shows its handles")
        XCTAssertEqual(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Resize text'")).count, 0,
                       "the text is no longer selected")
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

    /// The action bar's Text → type → Add. The new text is selected.
    private func addText(_ text: String) {
        let addText = app.buttons["studioAddText"]
        let bar = app.scrollViews["studioActionBar"]
        // Not `isHittable`: it throws for a button scrolled out of the bar.
        for _ in 0 ..< 4 where !(addText.exists && bar.frame.contains(CGPoint(x: addText.frame.midX, y: addText.frame.midY))) {
            bar.swipeRight()
        }
        let alert = app.alerts["Add text"]
        step("Tap Text", screen: "Add text alert", until: alert) { addText.tap() }
        step("Type \"\(text)\" and tap Add", screen: "Studio editor") {
            alert.textFields.firstMatch.tap()
            alert.textFields.firstMatch.typeText(text)
            alert.buttons["Add"].tap()
        }
    }

    private func unbakedClipReadsOffsetPlusTime() throws {
        try openStudio(for: clipA)
        XCTAssertEqual(debug("previewBPM"), "none", "a new project has no heart-rate tile")
        addHeartRateTile()
        // Prompt 331: the tile starts as the feed's default the seed saved (hero, at the top), not the
        // built-in Broadcast band at the bottom.
        let tileInfo = debug("tile").split(separator: " ")
        XCTAssertEqual(tileInfo.first, "hero", "the tile starts from the feed default: \(debug("tile"))")
        let centerY = Double(tileInfo.last?.split(separator: ",").last ?? "") ?? 1
        XCTAssertLessThan(centerY, 0.5, "at the top, where the feed draws it: \(debug("tile"))")
        let readings = try readAtStartMiddleAndLate(clipA)
        report(clipA, readings)
        closeStudio()
    }

    private func clipBakedWithAStartTrimReadsTwentySecondsLaterAndExports() throws {
        try openStudio(for: clipB)
        let readings = try readAtStartMiddleAndLate(clipB)
        report(clipB, readings)
        // Not the row's offset plus the time: that is 20 s, 10 bpm, too early.
        for r in readings {
            XCTAssertEqual(r.bpm - ramp(200 + r.time), 10, accuracy: bpmTolerance,
                           "clip B at \(r.time) s must read 20 s later than offset + time")
        }

        // Export as new video, through the menu. Two rows of the session are baked, so the
        // export first asks Photos about them (the "checking" phase of prompt 305).
        let before = try debugReport()
        XCTAssertTrue(app.buttons["studioExport"].isEnabled, "Export is on once the preview is ready")
        step("Tap Export", screen: "Export menu") { app.buttons["studioExport"].tap() }
        let exportNew = app.buttons["studioExportNew"].exists
            ? app.buttons["studioExportNew"] : app.buttons["Export as new video"]
        XCTAssertTrue(exportNew.waitForExistence(timeout: 5), "the Export menu offers Export as new video")
        let exportState = any("studioDebug.export")
        step("Tap \"Export as new video\"", screen: "Share sheet") {
            exportNew.tap()
            let finished = expectation(for: NSPredicate(format: "label == 'exported' OR label BEGINSWITH 'failed'"),
                                       evaluatedWith: exportState)
            wait(for: [finished], timeout: 90)
        }
        XCTAssertEqual(exportState.label, "exported", "the export finishes")
        XCTAssertEqual(debug("phase"), "finished")
        XCTAssertEqual(app.alerts.count, 0, "no failure and no 'reverted in Photos' message")

        // What the export was given.
        let after = try debugReport()
        XCTAssertEqual(after.exports, before.exports + 1, "one render")
        XCTAssertEqual(after.lastExport.count, 1, "one clip, one heart-rate tile")
        let placed = try XCTUnwrap(after.lastExport.first)
        XCTAssertTrue(placed.hasTile)
        XCTAssertEqual(placed.startSec, 0, accuracy: 0.001)
        XCTAssertEqual(placed.durationSec, 10, accuracy: 0.05)
        // The window is the footage with the default 5 s before and 30 s after it. The footage
        // was filmed from second 220 to 230, so the window runs from 215 to 260.
        let first = try XCTUnwrap(placed.samples.first), last = try XCTUnwrap(placed.samples.last)
        XCTAssertEqual(first[0], 0, accuracy: 0.001)
        XCTAssertEqual(first[1], ramp(215), accuracy: 0.01, "first bpm of the export's window")
        XCTAssertEqual(last[0], 45, accuracy: 0.001)
        XCTAssertEqual(last[1], ramp(260), accuracy: 0.01, "last bpm of the export's window")
        XCTAssertEqual(try bpm(in: placed.samples, at: 5), ramp(220), accuracy: 0.01, "first frame")
        XCTAssertEqual(try bpm(in: placed.samples, at: 15), ramp(230), accuracy: 0.01, "last frame")
        // Through the row's offset alone the window would have been 195…240: 10 bpm lower.
        XCTAssertEqual(first[1] - ramp(195), 10, accuracy: 0.01)
        XCTAssertEqual(last[1] - ramp(240), 10, accuracy: 0.01)

        // The check before the export: Photos was asked again, answered at once, found nothing.
        XCTAssertGreaterThan(after.checks.count, before.checks.count, "the export asked Photos first")
        for check in after.checks {
            XCTAssertEqual(check.rows, 3, "the three baked rows (B, C and D)")
            XCTAssertTrue(check.answered, "the probe answers on the simulator")
            XCTAssertEqual(check.reverted, 0, "nothing is taken for reverted")
            XCTAssertLessThan(check.seconds, 4, "well inside the 4 s wait")
        }
        // What the app's own probe says about a seeded row: Photos does not know the asset.
        XCTAssertEqual(Set(after.probes.map(\.localIdentifier)),
                       ["uitest-generated://studio-hr-timing/b", "uitest-generated://studio-hr-timing/c",
                        "uitest-generated://studio-hr-timing/d"])
        for probe in after.probes {
            XCTAssertNil(probe.hasEditedRendition, "\(probe.localIdentifier): asset not found, so no answer")
            XCTAssertNil(probe.currentDuration, probe.localIdentifier)
        }
        print("StudioHRTiming export: \(placed.samples.count) samples, first \(first), last \(last); "
              + "checks \(after.checks); probes \(after.probes)")

        // The share sheet is the finished state's screen. Close it; the editor is ready again
        // and the clip still reads through its map (nothing cleared it).
        closeShareSheet()
        let idle = expectation(for: NSPredicate(format: "label == 'idle'"), evaluatedWith: exportState)
        wait(for: [idle], timeout: 15)
        XCTAssertEqual(debug("phase"), "ready")
        let again = try reading()
        XCTAssertEqual(again.bpm, ramp(clipB.capture(again.time)), accuracy: bpmTolerance,
                       "after the export clip B still reads through its map")
        closeStudio()
    }

    private func clipBakedAtDoubleSpeedReadsTwoSecondsPerSecond() throws {
        try openStudio(for: clipC)
        let readings = try readAtStartMiddleAndLate(clipC)
        report(clipC, readings)
        // Not the row's offset plus the time: by the last reading that is seconds too early.
        let late = try XCTUnwrap(readings.last)
        XCTAssertEqual(late.bpm - ramp(120 + late.time), late.time / 2, accuracy: bpmTolerance)
        XCTAssertGreaterThan(late.bpm - ramp(120 + late.time), 2.5,
                             "clip C at \(late.time) s must read \(late.time) s later than offset + time")
        closeStudio()
    }

    // MARK: Readings

    private struct Reading {
        let time: Double
        let bpm: Double
        let shown: String
    }

    /// The playhead time, the preview tile's bpm at it, and the number the tile shows.
    private func reading() throws -> Reading {
        let bpmElement = any("studioDebug.previewBPM")
        let has = expectation(for: NSPredicate(format: "label != 'none'"), evaluatedWith: bpmElement)
        wait(for: [has], timeout: 10)
        // The playhead is paused; read it on both sides of the bpm so the two belong together.
        var time = try XCTUnwrap(Double(debug("playhead")))
        var bpm = try XCTUnwrap(Double(bpmElement.label))
        for _ in 0 ..< 5 {
            let timeAfter = try XCTUnwrap(Double(debug("playhead")))
            if timeAfter == time { break }
            time = timeAfter
            bpm = try XCTUnwrap(Double(bpmElement.label))
        }
        // The tile itself: its big number (the text before the "BPM" unit) is that bpm, rounded
        // as the tile rounds it. (The tile's texts carry the preview's identifier.)
        let texts = tileTexts()
        let unit = try XCTUnwrap(texts.firstIndex(of: "BPM"), "the tile shows a bpm; it shows \(texts)")
        let shown = try XCTUnwrap(unit > 0 ? texts[unit - 1] : nil)
        // The tile steps like the file (prompt 311): its number is the export's reading of a
        // 60-step grid over the clip, at most 0.09 bpm from the ramp's at the playhead.
        let accepted = Set([bpm.rounded(), (bpm - 0.1).rounded(), (bpm + 0.1).rounded()].map { String(Int($0)) })
        XCTAssertTrue(accepted.contains(shown), "the tile shows \(shown) at \(time) s for \(bpm) bpm")
        return Reading(time: time, bpm: bpm, shown: shown)
    }

    /// Read at the start, then drag the timeline twice (about 4 s each) and read again. Each
    /// reading must be the ramp at the clip's capture time of the playhead.
    private func readAtStartMiddleAndLate(_ clip: SeededClip) throws -> [Reading] {
        XCTAssertEqual(try XCTUnwrap(Double(debug("total"))), 10, accuracy: 0.05, "the clip is 10 s long")
        var out: [Reading] = []
        let start = try reading()
        XCTAssertEqual(start.time, 0, accuracy: 0.001, "the Studio opens at the start")
        out.append(start)
        for (index, range) in [(2.5 ... 5.5), (6.0 ... 9.5)].enumerated() {
            step("Drag the timeline 200 points left", screen: "Studio editor") { scrubForward(points: 200) }
            let r = try reading()
            XCTAssertTrue(range.contains(r.time), "drag \(index + 1) left the playhead at \(r.time) s")
            out.append(r)
        }
        for r in out {
            XCTAssertEqual(r.bpm, ramp(clip.capture(r.time)), accuracy: bpmTolerance,
                           "clip \(clip.name) at \(r.time) s reads the session at \(clip.capture(r.time)) s")
        }
        observed("Read clip \(clip.name) — " + out.map { String(format: "%.1f s %.2f bpm", $0.time, $0.bpm) }
                    .joined(separator: ", "), screen: "Studio editor")
        return out
    }

    private func report(_ clip: SeededClip, _ readings: [Reading]) {
        for r in readings {
            print(String(format: "StudioHRTiming clip %@ t=%.3f s: tile shows %@, bpm %.2f, expected %.2f (capture %.3f s)",
                         clip.name, r.time, r.shown, r.bpm, ramp(clip.capture(r.time)), clip.capture(r.time)))
        }
    }

    /// Drag the timeline to the left: the playhead moves forward by `points / 50` seconds.
    private func scrubForward(points: CGFloat) {
        // The playhead line stays in the middle of the timeline (everything else in it moves
        // with the scrub). The drag is made in the empty lane under the clip, 40 points lower.
        // (Until prompt 324 a drag that started on the selected clip or in the ruler did not
        // scrub; `StudioTimelineTouchUITests` now drags from those.)
        let playhead = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Playhead'")).firstMatch
        XCTAssertTrue(playhead.waitForExistence(timeout: 5))
        let from = playhead.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .withOffset(CGVector(dx: points / 2, dy: 40))
        let to = from.withOffset(CGVector(dx: -points, dy: 0))
        from.press(forDuration: 0.15, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.4)
        usleep(400_000)
    }

    /// Drag the playhead back to 0 (prompt 326; the device test's way).
    private func seekToStart() {
        for _ in 0 ..< 6 {
            guard let t = Double(debug("playhead")), t > 0.001 else { return }
            step("Drag the timeline back to the start", screen: "Studio editor") {
                scrubForward(points: -min(380, CGFloat(t) * 50 + 20))
            }
        }
    }

    /// Move the selected clip's start trim by about `seconds` with its leading handle (prompt 326;
    /// the device test's way). The clip opened with "Edit this clip" is selected.
    private func trimStart(by seconds: Double) throws {
        let target = try XCTUnwrap(visibleClip()).trimStart + seconds
        for _ in 0 ..< 6 {
            let missing = target - (try XCTUnwrap(visibleClip()).trimStart)
            if abs(missing) < 0.5 { return }
            let handles = app.images.matching(NSPredicate(format: "label BEGINSWITH 'Video clip' AND label CONTAINS 'selected'"))
            XCTAssertTrue(handles.firstMatch.waitForExistence(timeout: 8), "the selected clip shows its trim handles")
            let handle = try XCTUnwrap(handles.allElementsBoundByIndex.min { $0.frame.minX < $1.frame.minX })
            // Not its centre: the playhead line is drawn over the handle's middle at the start.
            let from = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5))
            let points = CGFloat(min(200, max(-200, missing * 50)))
            step("Drag the start trim handle \(Int(points)) points right", screen: "Studio editor") {
                from.press(forDuration: 0.15, thenDragTo: from.withOffset(CGVector(dx: points, dy: 0)),
                           withVelocity: .slow, thenHoldForDuration: 0.2)
                usleep(600_000)
            }
        }
    }

    private struct ClipSummary: Decodable {
        let localIdentifier: String
        let visible: Bool
        let trimStart: Double
        let trimEnd: Double?
        let rowBaked: Bool?
        let rowHasMap: Bool?
    }

    private func visibleClip() throws -> ClipSummary? {
        try JSONDecoder().decode([ClipSummary].self, from: Data(debug("clips").utf8)).first { $0.visible }
    }

    /// The texts drawn over the preview, in the tile's own order.
    /// The tile's words. Since prompt 311 the tile is drawn into the video by the compositor; its
    /// frame on the canvas carries what it shows as one label ("118 BPM"), split into words here.
    private func tileTexts() -> [String] {
        app.staticTexts.matching(identifier: "studioPreview").allElementsBoundByIndex
            .flatMap { $0.label.components(separatedBy: CharacterSet(charactersIn: " ,")) }
            .filter { !$0.isEmpty }
    }

    // MARK: Getting there

    private func any(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func debug(_ name: String) -> String { any("studioDebug.\(name)").label }

    /// App Library → Gym Tracker → History → the seeded session.
    private func openSession() throws {
        XCTAssertTrue(app.tabBars.buttons["Apps"].waitForExistence(timeout: 10))
        let card = app.buttons["moduleCard.workout-log"]
        step("Tap the Apps tab", screen: "App Library", until: card, timeout: 8) { app.tabBars.buttons["Apps"].tap() }
        let history = app.segmentedControls.buttons["History"]
        step("Tap Gym Tracker", screen: "Gym Tracker", until: history, timeout: 8) { card.tap() }
        let row = app.staticTexts[sessionName]
        step("Tap History", screen: "Gym Tracker — History", until: row, timeout: 8) { history.tap() }
        step("Tap \"\(sessionName)\"", screen: "Session detail") { row.tap() }
    }

    private func closeStudio() {
        step("Tap Close (×)", screen: "Session detail") {
            app.buttons["studioClose"].tap()
            let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.buttons["studioClose"])
            wait(for: [gone], timeout: 10)
        }
    }

    /// The clip's thumbnail in the session opens the Studio scoped to that clip ("Edit this
    /// clip"), as in the walkthrough.
    private func openStudio(for clip: SeededClip) throws {
        let thumb = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == 'mediaThumb' AND label == %@", "Video at +\(clip.offset)s")).firstMatch
        for _ in 0 ..< 8 where !(thumb.exists && thumb.isHittable) { app.swipeUp() }
        XCTAssertTrue(thumb.waitForExistence(timeout: 5), "clip \(clip.name)'s thumbnail is in the session")
        step("Tap clip \(clip.name) (Edit this clip)", screen: "Studio editor") {
            thumb.tap()
            XCTAssertTrue(app.buttons["studioClose"].waitForExistence(timeout: 10), "the clip opens in the Studio")
            // The preview is built from the generated video: the editor leaves "loading".
            let ready = expectation(for: NSPredicate(format: "label == 'ready'"), evaluatedWith: any("studioDebug.phase"))
            wait(for: [ready], timeout: 45)
        }
        XCTAssertFalse(app.staticTexts["Preview renders on a device"].exists, "the Studio has a real preview")
    }

    /// The HR tool is at the far end of the action bar: scroll to it, switch the tile on, close
    /// the sheet.
    private func addHeartRateTile() {
        let bar = app.scrollViews["studioActionBar"]
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        let tool = app.buttons["studioHRTool"]
        step("Swipe the action bar to the HR tool", screen: "Studio editor", until: tool, timeout: 5) {
            for _ in 0 ..< 3 { bar.swipeLeft() }
        }
        XCTAssertTrue(tool.isEnabled, "the session has heart rate")
        let enable = app.switches["hrTileEnable"]
        step("Tap the HR tool", screen: "Heart-rate tile sheet", until: enable, timeout: 5) { tool.tap() }
        XCTAssertEqual(enable.value as? String, "0", "the tile is off in a new project")
        step("Switch the heart-rate tile on", screen: "Heart-rate tile sheet") {
            enable.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        }
        XCTAssertEqual(enable.value as? String, "1")
        let title = app.staticTexts["Heart-rate tile"]
        step("Close the sheet", screen: "Studio editor") {
            if title.exists {
                let start = title.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 480)))
            } else {
                app.swipeDown()
            }
            let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: enable)
            wait(for: [gone], timeout: 5)
        }
        let shown = expectation(for: NSPredicate(format: "label != 'none'"),
                                evaluatedWith: any("studioDebug.previewBPM"))
        wait(for: [shown], timeout: 5)
        XCTAssertTrue(tileTexts().contains("BPM"), "the tile is on the preview")
    }

    private func closeShareSheet() {
        let sheet = app.otherElements["ActivityListView"]
        _ = sheet.waitForExistence(timeout: 8)
        step("Close the share sheet", screen: "Studio editor") {
            for name in ["Close", "header.closeButton"] where app.buttons[name].exists {
                app.buttons[name].tap()
                return
            }
            // No close button found: drag the sheet down from its top.
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            from.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
        }
    }

    // MARK: The app's record of what it did

    private struct PlacedHR: Decodable {
        let startSec: Double
        let durationSec: Double
        let samples: [[Double]]
        let hasTile: Bool
    }
    private struct Probe: Decodable {
        let localIdentifier: String
        let hasEditedRendition: Bool?
        let currentDuration: Double?
    }
    private struct Check: Decodable {
        let rows: Int
        let answered: Bool
        let reverted: Int
        let seconds: Double
    }
    private struct Report: Decodable {
        let exports: Int
        let lastExport: [PlacedHR]
        let probes: [Probe]
        let checks: [Check]
    }

    private func debugReport() throws -> Report {
        try JSONDecoder().decode(Report.self, from: Data(debug("report").utf8))
    }

    /// The bpm at window time `t`, between the two samples around it.
    private func bpm(in samples: [[Double]], at t: Double) throws -> Double {
        let after = try XCTUnwrap(samples.firstIndex { $0[0] >= t })
        guard after > 0 else { return samples[0][1] }
        let a = samples[after - 1], b = samples[after]
        return a[1] + (b[1] - a[1]) * (t - a[0]) / (b[0] - a[0])
    }
}
