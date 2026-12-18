import XCTest

/// Prompt 319: the Studio's Photos round trips on a real iPhone, with videos the test owns.
///
/// `-uiTestSeedStudioDevicePhotos` (`StudioDevicePhotosSeed`) writes three generated 40 s videos
/// into Photos as NEW assets, dated 2001, and seeds a session that points at them, with the ramp
/// heart rate of prompt 306 (`bpm = 60 + seconds / 2`): `save` at +60 s, `sibling` at +120 s,
/// `replace` at +200 s. The test, in one launch:
///
/// 1. trims the start of `sibling` (an edit that must survive);
/// 2. trims about 10 s off the start of `save`, "Save to original" (answers iOS's modify prompt),
///    adds the heart-rate tile, and reads that the tile starts at the trimmed start; exports and
///    checks the heart rate the export was given; `sibling` still has its trim;
/// 3. trims about 5 s more off the start of the BAKED `save`, reverts it the way Photos' "Revert to
///    Original" does, then saves again: the app notices the revert (a stop message, or the clip
///    back at full length before the save), the trim keeps its moment of the recording (prompt
///    326: the tile at the start reads the same bpm as before the revert), and the second save
///    reads from that trim;
/// 4. "Replace original" on `replace` (answers iOS's delete prompt): reopened, the clip is still
///    baked and points at the new asset;
/// 5. starts an export at 4K and cancels it: the editor is unlocked;
/// 6. drags from the clip strip and from the ruler: the playhead moves and settles;
/// 7. (prompt 310) adds a text, "Save to original": the baked video shows the text where the live
///    text was (`testSaveToOriginalWithATextOverlay`);
/// 8. (prompt 311) the same with the heart-rate tile (`testSaveToOriginalWithAHeartRateTile`).
///
/// At the end (also after a failure) the app is launched with `-uiTestStudioDeviceCleanup`,
/// which deletes every asset the seed recorded (one iOS prompt; Recently Deleted). No other asset
/// is touched. Every action leaves a screenshot (`DeviceStepTestCase`). Opt-in, device only:
///
///     TEST_RUNNER_SNAPPET_DEVICE_STUDIO=1 xcodebuild test-without-building -scheme SnappetDevice … \
///       -destination 'id=<udid>' -only-testing:SnappetUITests/StudioPhotosDeviceUITests
final class StudioPhotosDeviceUITests: StudioDeviceSeedTestCase {

    private let sessionName = "Studio Device Check"
    private func ramp(_ seconds: Double) -> Double { 60 + seconds / 2 }
    /// Half a second of the ramp (prompt 306).
    private let bpmTolerance = 0.25
    // MARK: The test

    func testPhotosRoundTripsOnTestOwnedClips() throws {
        openSession(named: sessionName)

        // 1. An edit on the sibling clip that the other clip's save must not touch.
        try openStudio(offset: 120)
        try trimStart(by: 3)
        let siblingTrim = try XCTUnwrap(visibleClip()).trimStart
        XCTAssertEqual(siblingTrim, 3, accuracy: 0.6, "the sibling's start trim")
        print("STUDIO-DEVICE sibling trimStart \(siblingTrim)")
        closeStudio()

        // 2. Save to original after a ~10 s start trim.
        try openStudio(offset: 60)
        try trimStart(by: 10)
        let trim = try XCTUnwrap(visibleClip()).trimStart
        XCTAssertEqual(trim, 10, accuracy: 1, "about 10 s trimmed off the start")
        try saveToOriginal()
        var save = try XCTUnwrap(visibleClip())
        print("STUDIO-DEVICE after save: \(save), total \(debug("total"))")
        XCTAssertEqual(save.rowBaked, true, "the row is baked")
        XCTAssertEqual(save.rowHasMap, true, "the row carries the bake's time map")
        XCTAssertEqual(save.trimStart, 0, accuracy: 0.01, "the timeline shows the baked video, untrimmed")
        XCTAssertEqual(try XCTUnwrap(Double(debug("total"))), 40 - trim, accuracy: 0.2,
                       "the baked video is the kept part")
        // The sibling's edit is still in the project (prompt 294).
        XCTAssertEqual(try XCTUnwrap(clip(seededIDs["sibling"])).trimStart, siblingTrim, accuracy: 0.001,
                       "the sibling keeps its trim after the save")

        // The heart-rate tile, added after the save, reads from the trimmed start.
        addHeartRateTile()
        seekToStart()
        let first = try reading()
        XCTAssertEqual(first.bpm, ramp(60 + trim + first.time), accuracy: bpmTolerance,
                       "tile at \(first.time) s reads the session at \(60 + trim + first.time) s, not \(60 + first.time) s")
        step("Drag the timeline 200 points left", screen: "Studio editor") { scrubForward(points: 200) }
        let later = try reading()
        XCTAssertEqual(later.bpm, ramp(60 + trim + later.time), accuracy: bpmTolerance)
        let line = String(format: "trim %.3f; t=%.3f bpm %.2f (expected %.2f); t=%.3f bpm %.2f (expected %.2f)",
                          trim, first.time, first.bpm, ramp(60 + trim + first.time),
                          later.time, later.bpm, ramp(60 + trim + later.time))
        print("STUDIO-DEVICE save: \(line)")
        observed("Read: \(line)", screen: "Studio editor")

        // Export as new video: the tile the export was given starts at the trimmed start.
        let before = try debugReport()
        try exportAsNewVideo()
        let after = try debugReport()
        XCTAssertEqual(after.exports, before.exports + 1)
        let placed = try XCTUnwrap(after.lastExport.first)
        XCTAssertTrue(placed.hasTile)
        XCTAssertEqual(placed.durationSec, 40 - trim, accuracy: 0.2)
        let lead = try XCTUnwrap(placed.samples.first)
        // The window starts 5 s before the first frame (prompt 306's default lead).
        XCTAssertEqual(try bpm(in: placed.samples, at: 5), ramp(60 + trim), accuracy: 0.05,
                       "the export's first frame reads the trimmed start")
        XCTAssertEqual(try bpm(in: placed.samples, at: 5 + placed.durationSec), ramp(100), accuracy: 0.3,
                       "the export's last frame reads the recording's end")
        print("STUDIO-DEVICE export: \(placed.samples.count) samples, first \(lead), last \(placed.samples.last ?? []); "
              + "checks \(after.checks); probes \(after.probes)")
        closeShareSheet()
        waitFor("studioDebug.export", "idle", timeout: 15)

        // 3. Item 10 (prompt 326): a start trim on the BAKED video, then "Revert to Original", then
        // save again. The trim must keep its moment of the recording: the tile at the start reads
        // the same second before and after the revert.
        try trimStart(by: 5)
        let trimOnBaked = try XCTUnwrap(visibleClip()).trimStart
        seekToStart()
        let preRevert = try reading()
        XCTAssertEqual(preRevert.bpm, ramp(60 + trim + trimOnBaked + preRevert.time), accuracy: bpmTolerance,
                       "on the baked video the tile reads through the bake's map")
        let preLine = String(format: "trim %.3f on the baked video; t=%.3f bpm %.2f", trimOnBaked,
                             preRevert.time, preRevert.bpm)
        print("STUDIO-DEVICE before revert: \(preLine)")
        observed("Read: \(preLine)", screen: "Studio editor")

        let revert = any("studioDebug.revertInPhotos")
        XCTAssertTrue(revert.waitForExistence(timeout: 5))
        step("Tap the debug \"Revert to Original\" (Photos' own revert, test asset only)", screen: "Studio editor") {
            revert.tap()
            _ = springboard.alerts.firstMatch.waitForExistence(timeout: 3)
        }
        // iOS may or may not ask (it did not on the phone for an asset this app made): answer it if it
        // does, and wait for the revert's own status either way.
        let revertDeadline = Date().addingTimeInterval(45)
        while Date() < revertDeadline, !(revert.label.hasPrefix("reverted") || revert.label.hasPrefix("failed")) {
            tapPhotosButton(["Modify", "Revert", "Allow"])
            usleep(500_000)
        }
        XCTAssertEqual(revert.label, "reverted 1", "Photos reverted the test's asset")
        sleep(2)   // the return check (didBecomeActive after the system prompt), if it runs
        save = try XCTUnwrap(visibleClip())
        print("STUDIO-DEVICE after revert, before saving: \(save), total \(debug("total"))")
        observed("Wait: reverted; clip now \(save), total \(debug("total")) s", screen: "Studio editor")
        let restoredOnReturn = save.rowBaked == false
        var stoppedWith: String?
        if !restoredOnReturn {
            // The return check did not run: the save asks Photos first and stops with the message.
            openExportMenu()
            step("Tap \"Save to original\" (after the revert)", screen: "Studio editor — checking") {
                app.buttons["studioBakeRevertible"].tap()
            }
            var saved = false
            let deadline = Date().addingTimeInterval(90)
            while Date() < deadline, stoppedWith == nil, !saved {
                let alert = app.alerts.firstMatch
                if alert.exists {
                    let text = alert.staticTexts.allElementsBoundByIndex.map { $0.label }.joined(separator: " | ")
                    print("STUDIO-DEVICE alert: \(text)")
                    if text.contains("reverted in Photos") {
                        stoppedWith = text
                        observed("Alert: \(text)", screen: "Reverted-in-Photos alert")
                        step("Tap OK", screen: "Studio editor") { alert.buttons.firstMatch.tap() }
                    } else if text.contains("Saved to original") {
                        saved = true
                        observed("Wait: the save finished", screen: "Saved to original alert")
                        step("Tap OK", screen: "Studio editor") { alert.buttons["OK"].tap() }
                    } else if text.contains("Couldn't") {
                        observed("Alert: \(text)", screen: "Couldn't save alert")
                        XCTFail("the save failed: \(text)")
                        return
                    }
                }
                tapPhotosButton(["Modify"])
                usleep(500_000)
            }
            XCTAssertFalse(saved, "a reverted clip is never saved on its stale trim without the app noticing")
            XCTAssertNotNil(stoppedWith, "the save stops with the reverted-in-Photos message")
            waitFor("studioDebug.phase", "ready", timeout: 30)
        }
        print("STUDIO-DEVICE revert: restoredOnReturn=\(restoredOnReturn) stoppedWith=\(stoppedWith ?? "nil")")
        save = try XCTUnwrap(visibleClip())
        print("STUDIO-DEVICE after the revert was noticed: \(save), total \(debug("total"))")
        XCTAssertNotEqual(save.rowBaked, true, "the revert clears the baked flag")
        XCTAssertEqual(save.sourceSeconds, 40, accuracy: 0.3, "the clip's video has its full length again")
        // Prompt 326: the trim made on the baked video is now the same moment of the recording.
        XCTAssertEqual(save.trimStart, trim + trimOnBaked, accuracy: 0.01,
                       "the trim keeps its moment: \(trim) cut by the bake + \(trimOnBaked) on the baked video")
        XCTAssertNil(save.trimEnd)
        seekToStart()
        let postRevert = try reading()
        let postLine = String(format: "trim %.3f on the recording; t=%.3f bpm %.2f (before the revert %.2f)",
                              save.trimStart, postRevert.time, postRevert.bpm, preRevert.bpm)
        print("STUDIO-DEVICE after revert: \(postLine)")
        observed("Read: \(postLine)", screen: "Studio editor")
        XCTAssertEqual(postRevert.bpm, preRevert.bpm, accuracy: bpmTolerance,
                       "after the revert the tile at the start reads the same second as before it")

        // The second save works, from the kept trim. With the tile on, the save would burn it and
        // the live tile would stand down over the baked clip (prompt 295): switch it off for the
        // save, on again after, and read the map.
        let keptTrim = save.trimStart
        setHeartRateTile(on: false)
        try saveToOriginal()
        setHeartRateTile(on: true)
        try assertTileStarts(atCapture: 60 + keptTrim)
        closeStudio()

        // 4. Replace original.
        try openStudio(offset: 200)
        try trimStart(by: 2)
        let replaceTrim = try XCTUnwrap(visibleClip()).trimStart
        openExportMenu()
        let confirm = app.alerts["Replace the original video?"]
        step("Tap \"Replace original\"", screen: "Replace the original video? alert", until: confirm) {
            app.buttons["studioBakeReplace"].tap()
        }
        step("Tap \"Replace & delete original\"", screen: "Photos permission alert") {
            confirm.buttons["Replace & delete original"].tap()
            _ = springboard.alerts.firstMatch.waitForExistence(timeout: 60)
        }
        answerPhotos(["Delete"], within: 90)
        let savedAlert = app.alerts["Saved to original"]
        XCTAssertTrue(savedAlert.waitForExistence(timeout: 60), "the replace finishes")
        observed("Wait: the replace finished", screen: "Saved to original alert")
        step("Tap OK", screen: "Studio editor") { savedAlert.buttons["OK"].tap() }
        let replaced = try XCTUnwrap(visibleClip())
        XCTAssertNotEqual(replaced.localIdentifier, seededIDs["replace"], "the clip points at the new video")
        XCTAssertEqual(replaced.rowBaked, true)
        closeStudio()
        try openStudio(offset: 200 + Int(replaceTrim.rounded()))
        let reopened = try XCTUnwrap(visibleClip())
        XCTAssertEqual(reopened.localIdentifier, replaced.localIdentifier)
        XCTAssertEqual(reopened.rowBaked, true, "the replaced clip is still baked when the Studio reopens")
        print("STUDIO-DEVICE replace: trim \(replaceTrim) → \(reopened); previewBPM \(debug("previewBPM"))")
        observed("Read: reopened, \(reopened); tile \(debug("previewBPM"))", screen: "Studio editor")
        closeStudio()
    }

    /// Items 12 and 13, on a clip that is never baked (no Photos change but the seed's own).
    func testExportCancelAndScrubbing() throws {
        openSession(named: sessionName)

        // 5. Export progress and Cancel.
        try openStudio(offset: 120)
        let fourK = app.buttons["4K"]
        step("Tap the quality menu", screen: "Quality menu", until: fourK) { app.buttons["studioQuality"].tap() }
        step("Pick 4K", screen: "Studio editor") { fourK.tap() }
        openExportMenu()
        // The progress panel sits inside the preview, whose identifier replaces its own: the Cancel
        // button is found by its label, and "exporting" is read from the export read-out.
        let cancel = app.buttons["Cancel export"]
        let started = Date()
        var sawProgress = false
        step("Tap \"Export as new video\" (4K)", screen: "Studio editor — exporting") {
            app.buttons["studioExportNew"].tap()
            sawProgress = debug("export").hasPrefix("exporting") && cancel.exists
        }
        if sawProgress {
            step("Tap Cancel on the export's progress", screen: "Studio editor") {
                cancel.tap()
                waitFor("studioDebug.export", "idle", timeout: 15)
                waitFor("studioDebug.phase", "ready", timeout: 15)
            }
            print("STUDIO-DEVICE export cancel: progress shown, cancelled")
        } else {
            // On this phone a 240 s clip renders at 4K faster than XCUITest's tap returns: the export
            // is finished before Cancel can be reached. Record that, and that the editor unlocks after it.
            let state = debug("export")
            let seconds = Date().timeIntervalSince(started)
            print(String(format: "STUDIO-DEVICE export cancel: no progress to cancel — export state %@ %.1f s after the tap", state, seconds))
            observed(String(format: "Export already %@ %.1f s after the tap — nothing to cancel", state, seconds), screen: "Share sheet")
            XCTAssertTrue(state == "exported" || state == "idle", "the export finished: \(state)")
            closeShareSheet()
            waitFor("studioDebug.export", "idle", timeout: 15)
            waitFor("studioDebug.phase", "ready", timeout: 15)
        }
        XCTAssertFalse(any("studioLockedNotice").exists, "the editor is unlocked")
        XCTAssertTrue(app.buttons["studioPlayPause"].isEnabled)
        XCTAssertEqual(app.alerts.count, 0, "a cancel is not a failure")
        XCTAssertTrue(app.buttons["studioExport"].isEnabled, "Export is on again")

        // 6. Scrubbing from the clip strip and from the ruler.
        seekToStart()
        for (name, dy) in [("clip strip", -16.0), ("ruler", -57.0), ("lower lane", 40.0)] {
            let start = try XCTUnwrap(Double(debug("playhead")))
            var moved = 0.0
            try step("Drag 150 points left from the \(name)", screen: "Studio editor") {
                scrubForward(points: 150, dy: dy)
                moved = try XCTUnwrap(Double(debug("playhead")))
            }
            sleep(1)
            let settled = try XCTUnwrap(Double(debug("playhead")))
            print(String(format: "STUDIO-DEVICE scrub from the %@: %.3f → %.3f (settled %.3f)", name, start, moved, settled))
            XCTAssertEqual(settled, moved, accuracy: 0.001, "the playhead settles after a drag from the \(name)")
            // The ruler scrubs since prompt 324 (the phone's first pass found it did not).
            XCTAssertEqual(moved - start, 3, accuracy: 0.6, "a 150-point drag from the \(name) moves the playhead 3 s")
        }
        closeStudio()
    }

    /// Prompt 310, owed on device 7: "Save to original" with a text overlay — the baked clip shows the
    /// text as the preview did. Three pictures of the paused preview at 0 s, the same frame of the video:
    /// before the text, with the live text (drawn by the compositor), and after the save (the text
    /// stands down from the project and is in the video's pixels). In the text's box the last two match
    /// and differ from the first.
    func testSaveToOriginalWithATextOverlay() throws {
        openSession(named: sessionName)
        try openStudio(offset: 60)
        seekToStart()
        let preview = any("studioPreview")
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        sleep(1)
        let plain = XCUIScreen.main.screenshot()

        let addText = app.buttons["studioAddText"]
        let bar = app.scrollViews["studioActionBar"]
        for _ in 0 ..< 3 where !addText.isHittable {
            guard guardFront(before: "swipe the action bar") else { return }
            bar.swipeLeft()
        }
        let alert = app.alerts["Add text"]
        step("Tap Text", screen: "Add text alert", until: alert) { addText.tap() }
        step("Type \"SNAPPET 310\" and tap Add", screen: "Studio editor") {
            alert.textFields.firstMatch.tap()
            alert.textFields.firstMatch.typeText("SNAPPET 310")
            alert.buttons["Add"].tap()
        }
        // The canvas sits inside the preview, whose identifier replaces the chip's own: find the
        // text by its accessibility label and value.
        let chip = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == 'Text overlay' AND value == 'SNAPPET 310'")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "the text is on the canvas")
        // Deselect (an empty spot of the canvas), so no selection ring is in the picture.
        deselectOnThePreview()
        XCTAssertFalse(chip.isSelected, "the text is not selected")
        XCTAssertEqual(try XCTUnwrap(Double(debug("playhead"))), 0, accuracy: 0.001, "still at the start")
        let box = chip.frame.insetBy(dx: -6, dy: -6)
        let live = XCUIScreen.main.screenshot()
        observed("Read: the live text's box \(Int(box.minX)),\(Int(box.minY)) \(Int(box.width))×\(Int(box.height)) pt",
                 screen: "Studio editor")

        try saveToOriginal()
        let saved = try XCTUnwrap(visibleClip())
        XCTAssertEqual(saved.rowBaked, true, "the clip is baked")
        seekToStart()
        XCTAssertFalse(chip.exists, "the text stands down: it is in the baked video's pixels")
        sleep(1)
        let baked = XCUIScreen.main.screenshot()

        let textShows = try ScreenshotPixels.meanDifference(plain, live, in: box)
        let bakedVsLive = try ScreenshotPixels.meanDifference(live, baked, in: box)
        let bakedVsPlain = try ScreenshotPixels.meanDifference(plain, baked, in: box)
        let line = String(format: "text box mean |Δ| (0–255): live vs no text %.2f; baked vs live %.2f; baked vs no text %.2f",
                          textShows, bakedVsLive, bakedVsPlain)
        print("STUDIO-DEVICE text bake: \(line)")
        observed("Read: \(line)", screen: "Studio editor")
        XCTAssertGreaterThan(textShows, 4, "the live text changes its box")
        XCTAssertGreaterThan(bakedVsPlain, 4, "the baked video has the text")
        XCTAssertLessThan(bakedVsLive, textShows / 3, "the baked text is where and as the live text was")
        closeStudio()
    }

    /// Prompt 311, owed on device 7: "Save to original" with the heart-rate tile — the baked clip shows
    /// the tile as the preview did. As the text check: three pictures of the paused preview at 0 s
    /// (no tile, the live tile drawn by the compositor, the baked video after the save, where the
    /// live tile stands down), compared in the tile's box. The tile reads the same second in both.
    func testSaveToOriginalWithAHeartRateTile() throws {
        openSession(named: sessionName)
        try openStudio(offset: 60)
        seekToStart()
        let preview = any("studioPreview")
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        sleep(1)
        let plain = XCUIScreen.main.screenshot()

        addHeartRateTile()
        // The tile's frame on the canvas carries what it shows ("90 BPM"); the preview's identifier
        // replaces its own.
        let tile = app.staticTexts.matching(NSPredicate(format: "identifier == 'studioPreview' AND label CONTAINS 'BPM'"))
            .firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 5), "the tile is on the preview")
        deselectOnThePreview()
        seekToStart()
        let liveReading = try reading()
        let box = tile.frame.insetBy(dx: -6, dy: -6)
        let liveLabel = tile.label
        sleep(1)
        let live = XCUIScreen.main.screenshot()
        observed("Read: the live tile \"\(liveLabel)\" (\(String(format: "%.2f", liveReading.bpm)) bpm), box "
                 + "\(Int(box.minX)),\(Int(box.minY)) \(Int(box.width))×\(Int(box.height)) pt", screen: "Studio editor")

        try saveToOriginal()
        let saved = try XCTUnwrap(visibleClip())
        XCTAssertEqual(saved.rowBaked, true, "the clip is baked")
        seekToStart()
        sleep(1)
        let liveTileAfter = app.staticTexts.matching(NSPredicate(format: "identifier == 'studioPreview' AND label CONTAINS 'BPM'"))
            .firstMatch.exists
        let baked = XCUIScreen.main.screenshot()

        let tileShows = try ScreenshotPixels.meanDifference(plain, live, in: box)
        let bakedVsLive = try ScreenshotPixels.meanDifference(live, baked, in: box)
        let bakedVsPlain = try ScreenshotPixels.meanDifference(plain, baked, in: box)
        let line = String(format: "tile box mean |Δ| (0–255): live vs no tile %.2f; baked vs live %.2f; baked vs no tile %.2f; "
                          + "live tile drawn after the save: %@", tileShows, bakedVsLive, bakedVsPlain,
                          liveTileAfter ? "yes" : "no")
        print("STUDIO-DEVICE tile bake: \(line)")
        observed("Read: \(line)", screen: "Studio editor")
        // Recorded, not asserted: the canvas may keep the tile's frame for editing. A second tile drawn
        // over the baked one would darken the glass, which the pixel check below catches.
        XCTAssertGreaterThan(tileShows, 4, "the live tile changes its box")
        XCTAssertGreaterThan(bakedVsPlain, 4, "the baked video has the tile")
        XCTAssertLessThan(bakedVsLive, tileShows / 3, "the baked tile is where and as the live tile was")
        closeStudio()
    }

    // MARK: The guided eye-check tour (prompt 319f)

    /// The person's checks by eye, on the seed's test-owned clip: the test sets up each screen and
    /// then holds there (the person may touch the phone) until the Mac pushes `tmp/eyetour-go-<n>`
    /// into this runner's container (`xcrun devicectl device copy to … --domain-identifier
    /// com.snappet.uitests.xctrunner`). Nothing is asserted about what the person sees: they answer
    /// on the Mac. Opt-in on top of the Photos seed's own opt-in: `TEST_RUNNER_SNAPPET_EYE_TOUR=1`.
    /// `TEST_RUNNER_SNAPPET_EYE_TOUR_FROM=<n>` lets stops before n pass at once (a rerun after the person
    /// answered them). Go files left by an earlier tour are removed first, so none releases a stop.
    func testGuidedEyeCheckTour() throws {
        startTour()
        openSession(named: sessionName)
        try openStudio(offset: 60)
        seekToStart()
        addHeartRateTile()
        hold(1, "the heart-rate tile on the paused preview: drag it and let go")

        let play = app.buttons["studioPlayPause"]
        step("Tap Play", screen: "Studio editor — playing") { play.tap(); usleep(500_000) }
        hold(2, "playing with the tile: the bpm counts along")

        addTextFromTheBar("SNAPPET")
        hold(3, "a text and the tile: drag and pinch them")

        deselectOnThePreview()
        pauseIfPlaying()
        seekToStart()
        hold(4, "before Save to original: the live text and tile at the start")

        try saveToOriginal()
        seekToStart()
        hold(5, "after Save to original: the baked text and tile at the start")
        // The person may have left for another app (Photos, to compare) after the last answer: the
        // checks are done, so the tour ends without acting, and the clean-up runs as always.
        if app.state == .runningForeground { closeStudio() }
    }

    // MARK: The guided improvements tour (prompt 319g)

    /// The person's checks by eye of what #517–#519 changed (prompts 329–331), held like the 319f tour
    /// (same opt-ins, go files and `TEST_RUNNER_SNAPPET_EYE_TOUR_FROM`), on the seed's `save` clip:
    /// the feed's tile look, the Studio's tile starting in it, corner handles on a small text and on
    /// the selected tile, one-tap fades, and the Studio's tile winning in the feed before and after
    /// "Save to original". Not here: a sticker (the Studio has no way to add one) and a climb tag
    /// (the seed is a gym session; Climb is off without climb info). Nothing is asserted about what
    /// the person sees.
    func testGuidedImprovementsTour() throws {
        startTour()

        // 1. The feed's look: the seed saves a feed default of a hero card at the top (prompt 331).
        try showTheSeededPost()
        hold(1, "the Clips feed, the seeded post's first clip: its heart-rate tile in the feed's look "
             + "(the test's feed default, a hero card at the top) — is a hero-card tile drawn at the top of the clip?")

        // 2. The Studio's tile starts from that look.
        openSession(named: sessionName)
        try openStudio(offset: 60)
        seekToStart()
        addHeartRateTile()
        print("EYETOUR studio tile \(debug("tile"))")
        hold(2, "the Studio on that clip, the heart-rate tile just switched on — does it start in the same look "
             + "as the feed's tile at stop 1 (hero card, same stats and colours, at the top)?")

        // 3. A small text, selected: four corner handles (prompt 329).
        pauseIfPlaying()
        addTextFromTheBar("Hi")
        let chip = textChip("Hi")
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "the text is on the canvas")
        let size = app.sliders["overlaySize"]
        XCTAssertTrue(size.waitForExistence(timeout: 5), "the selected text's panel shows its Size slider")
        step("Drag the Size slider to its smallest (50 %)", screen: "Studio editor") {
            size.adjust(toNormalizedSliderPosition: 0)
            usleep(600_000)
        }
        print("EYETOUR text \(debug("selectedOverlay"))")
        hold(3, "a small text (\"Hi\", Size at its 50 % minimum), selected — does it show four corner handles, "
             + "and the tile none? Drag a corner, also from just outside the box: does it grow and shrink about "
             + "its centre, following your finger? (Its middle still moves it; Undo takes a resize back.)")

        // 4. The tile is selectable: its handles show and the text's go.
        // From here the text is found as the canvas's one text, whatever it says: the person may
        // have edited it at stop 3 (prompt 333; "Hi" by value then failed the tour at stop 5).
        let text = theOnlyTextChip()
        pauseIfPlaying()
        let tile = app.staticTexts.matching(NSPredicate(format: "identifier == 'studioPreview' AND label CONTAINS 'BPM'"))
            .firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 5), "the tile is on the preview")
        step("Tap the heart-rate tile (select it)", screen: "Studio editor") {
            tapMiddle(of: tile)
            usleep(600_000)
        }
        hold(4, "the heart-rate tile, tapped — is the tile selected, with its four corner handles, and the text's "
             + "handles gone? Does a corner drag resize the tile?")

        // 5. One-tap fades on the text (prompt 330). Its window is 0–3 s, so a play from 0 shows both.
        pauseIfPlaying()
        seekToStart()
        let fadeIn = app.buttons["overlayFadeIn"], fadeOut = app.buttons["overlayFadeOut"]
        XCTAssertTrue(text.exists, "the text is on the canvas at 0 s")
        step("Tap the text (select it)", screen: "Studio editor", until: fadeIn) { tapMiddle(of: text) }
        for (button, title) in [(fadeIn, "Fade in"), (fadeOut, "Fade out")] where button.value as? String != "On" {
            step("Tap \(title)", screen: "Studio editor") { button.tap(); usleep(600_000) }
        }
        print("EYETOUR text \(debug("selectedOverlay"))")
        seekToStart()
        step("Tap Play", screen: "Studio editor — playing") { app.buttons["studioPlayPause"].tap(); usleep(300_000) }
        hold(5, "the text with Fade in and Fade out on, playing from 0 s — does it fade in over its first half "
             + "second and out over its last (it shows 0–3 s; drag back to 0 and play to see it again)? Are there "
             + "dark wedges at both ends of its bar on the timeline?")

        // 6. A Studio edit of the tile wins in the feed (prompt 331): another design, then the feed.
        // The text is still selected from stop 5, so the overlay panel stands where the action bar was.
        pauseIfPlaying()
        showTheActionBar()
        setHeartRateTile(on: true, design: "ring")
        print("EYETOUR studio tile \(debug("tile"))")
        closeStudio()
        try showTheSeededPost()
        hold(6, "the Clips feed after the Studio, where the tile is now the Ring design — does the post draw the "
             + "Studio's Ring tile on its clips (swipe the carousel), not the hero card of stop 1?")

        // 7. After "Save to original" (319f's save, on the seed's own clip): the tile is in the video.
        try reopenStudio(offset: 60)
        pauseIfPlaying()
        try saveToOriginal()
        closeStudio()
        try showTheSeededPost()
        // The person may have swiped the carousel at stop 6: back to the first clip, the one just baked.
        showTheFirstClip()
        // The last stop is in the feed: nothing is left to close after it, so a person who went to
        // another app (Photos, to compare) after answering does not fail the tour; the clean-up runs.
        hold(7, "the Clips feed after Save to original on the first clip — does it show Baked ✓, with the Ring "
             + "tile and the fading text in its video (play it), the tile drawn once (no second tile over it), "
             + "and do the other two clips still draw the Ring tile?")
    }

    // MARK: The guided follow-ups tour (prompt 336)

    /// The codes the person points the phone at in `testGuidedFollowUpsTour2Scans`, as the app's share
    /// sheets would draw them (the https form of `SharedRoutine.encoded`, `SharedLineup.encoded` and
    /// `KilterClimbLink.encoded`). The test target cannot import the app, so they are text here:
    /// `SnappetTests/GuidedTourSeamTests` builds the three values with the app's encoders, checks that
    /// these strings read back as them (and that this file holds the same strings), and writes the PNGs
    /// for the Mac's screen (`testWritesTheCodePictures`).
    enum TourCodes {
        /// "Tour Leg Day": Bodyweight Squat 3 × 12, Push-ups 3 × 10.
        static let routine = "https://harshal2802.github.io/Snappet/open/routine/v1/q1bKU7JSCskvLVLwSU1XcEmsVNJRSlWyiq5WqgBKOOWnVJanZqZnlMQHF5YmlgAli4DChkZARomSlZmBjlKxkpVxrQ5EeUBpcUZpQTFMlQGaqthaAA"
        /// "Tour Friend Fest": a whole lineup (one day, one stage, two sets) of a festival no seed installs.
        static let festival = "https://harshal2802.github.io/Snappet/open/festival/v1/bZBNa8MwDED_itHZATfp2izXjl5GGVvGLqMH4SjDLLGHrQ5GyH-fnPZQSm_SQ09fEzA08B5OUe2jI9-pPSUGDd_Q9Dgk0vADzQRDsMgueCk-oFWtjUReysR4QibBpSm3hdkWKyPYdUJG56lgaV1U1Uagx5HuDzuxfen7RNySDb5L0BgNHf5J8DlBYvyic3hpcUCXh4twxhjZpXxIa9GrZ5musxUF1dXmsXoojVl2veR1bcysr7zXN7ULw0CW3S_dyLn4Sl6Xa5GP8zFveHt5pot77yl9iCPyB8W0PHI1z_8"
        /// A climb id no catalog has, at 40°.
        static let kilter = "https://harshal2802.github.io/Snappet/open/kilter/climb/0336C0DE0336C0DE0336C0DE0336C0DE?angle=40"
        static let routineName = "Tour Leg Day"
        static let festivalName = "Tour Friend Fest"
        static let festivalPackID = "mine-tour-336"
        static let kilterClimbID = "0336C0DE0336C0DE0336C0DE0336C0DE"
    }

    private var isFollowUpsStudioTour: Bool { name.contains("testGuidedFollowUpsTour1Studio") }
    private var isFollowUpsScansTour: Bool { name.contains("testGuidedFollowUpsTour2Scans") }
    /// Prompt 341: the two code pictures only (no test videos), picked in the photo picker by the person.
    private var isCodesFromPhotosTour: Bool { name.contains("testGuidedCodesFromPhotosTour") }
    /// Stop 4 opens the system photo picker, which shows the person's library on the phone's screen
    /// (the test takes no picture of it and picks nothing): only when asked for.
    private var wantsPhotoPick: Bool { ProcessInfo.processInfo.environment["SNAPPET_EYE_TOUR_PHOTO_PICK"] == "1" }

    override var extraArguments: [String] {
        if isCodesFromPhotosTour { return ["-uiTestStudioDeviceCodes"] }
        guard isFollowUpsStudioTour else { return [] }
        // The landscape clip, the in-app preview of a shared video, and (asked for) the code photo.
        return ["-uiTestStudioDeviceTour", "-uiTestClipSharePreview"]
            + (wantsPhotoPick ? ["-uiTestStudioDeviceCodePhoto"] : [])
    }
    override var expectedAssetCount: Int { isCodesFromPhotosTour ? 2 : isFollowUpsStudioTour ? 4 : 3 }
    override var optionalAssetCount: Int { isFollowUpsStudioTour && wantsPhotoPick ? 1 : 0 }
    /// The camera stops need no test videos: the plain test store, with Festival's seeded lineup.
    override var argumentsWithoutThePhotosSeed: [String]? {
        isFollowUpsScansTour ? ["-uiTestFreshStore", "-uiTestSeedFestivalPlan"] : nil
    }
    /// The dry run on the simulator: prompt 306's generated clips stand in for the Photos seed, and the
    /// routine's canned scan for the camera.
    override var simulatorDryRunArguments: [String]? {
        if isFollowUpsStudioTour { return ["-uiTestSeedStudioHRTiming", "-uiTestClipSharePreview"] }
        if isFollowUpsScansTour { return ["-uiTestFreshStore", "-uiTestSeedFestivalPlan", "-uiTestRoutineScanSample"] }
        // The two canned scans stand in for the photo picker.
        if isCodesFromPhotosTour { return ["-uiTestFreshStore", "-uiTestKilterScanSample", "-uiTestHouseholdScanSample"] }
        return nil
    }

    /// The session, its upright unbaked clip and where that clip and the landscape clip are in the
    /// post's carousel (clips in the order they were filmed). On the phone: the Photos seed with
    /// `-uiTestStudioDeviceTour` (save +60, sibling +120, wide +170, replace +200). In a dry run:
    /// prompt 306's seed (D +30 baked, A +60, C +120 baked, B +200 baked), which has no landscape clip.
    private struct TourClips {
        let session: String
        let offset: Int
        let page: Int
        let widePage: Int?
    }
    private var tourClips: TourClips {
        isDryRun ? TourClips(session: "HR Timing Check", offset: 60, page: 2, widePage: nil)
            : TourClips(session: sessionName, offset: 60, page: 1, widePage: 3)
    }

    /// Part 1 of the third tour, on the Photos seed (stops 1–4): what #522 (prompt 333) and #523
    /// (prompt 334) changed, held like the earlier tours (same opt-ins, go files and
    /// `TEST_RUNNER_SNAPPET_EYE_TOUR_FROM`).
    ///
    /// 1. The Studio: a text selected, then the heart-rate tile tapped. Before the hold the test reads
    ///    that the tile did not move and that Undo takes back the text (so the tap added no step).
    /// 2. "Share with heart rate" on the upright clip from its Clips post, the tile set to the Ring
    ///    design in the Studio first. The shared file plays in the test's preview
    ///    (`-uiTestClipSharePreview`, `ClipSharePreviewSeam`) over the post it came from.
    /// 3. The same on the seed's landscape clip with the Broadcast design, shared three times in a row.
    /// 4. Only with `TEST_RUNNER_SNAPPET_EYE_TOUR_PHOTO_PICK=1`: "Choose from Photos" in a routine's
    ///    Share → Scan tab; the person picks the code photo the seed added (the test deletes it after).
    ///
    /// Not here: an HDR clip, an iCloud-only clip and a clip filmed sideways (the seed draws its videos in
    /// code), a clip with sound, the system share sheet itself, and the app's memory over the shares.
    func testGuidedFollowUpsTour1Studio() throws {
        startTour()
        let clips = tourClips

        // 1. A tap on the tile with a text selected (prompt 333, finding 4).
        var studioIsOpen = false
        if runs(1) {
            openSession(named: clips.session)
            try openStudio(offset: clips.offset)
            seekToStart()
            addHeartRateTile()
            pauseIfPlaying()
            addTextFromTheBar("Hi")
            let text = theOnlyTextChip()
            XCTAssertTrue(text.waitForExistence(timeout: 5), "the text is on the canvas")
            let panel = app.sliders["overlaySize"]
            XCTAssertTrue(panel.waitForExistence(timeout: 5), "the new text is selected: its panel shows the Size slider")
            let tile = app.staticTexts.matching(NSPredicate(format: "identifier == 'studioPreview' AND label CONTAINS 'BPM'"))
                .firstMatch
            XCTAssertTrue(tile.waitForExistence(timeout: 5), "the tile is on the preview")
            let before = debug("tile")
            step("Tap the heart-rate tile (the text is selected)", screen: "Studio editor") {
                tapMiddle(of: tile)
                usleep(600_000)
            }
            let after = debug("tile")
            check(after == before, "the tap did not move the tile (\(before) → \(after))")
            check(!panel.exists, "the text's panel went when the tile was tapped (the tile took the selection)")
            // The last step before the tap was "add the text": if Undo takes the text back, the tap added none.
            let undo = app.buttons["studioUndo"], redo = app.buttons["studioRedo"]
            if undo.waitForExistence(timeout: 5), undo.isEnabled {
                step("Tap Undo once", screen: "Studio editor") { undo.tap(); usleep(700_000) }
                check(!text.exists, "Undo after the tap took back the text: the tap on the tile added no undo step")
                check(debug("tile") == before, "Undo did not move the tile (\(debug("tile")))")
                if redo.exists, redo.isEnabled {
                    step("Tap Redo (the text is back)", screen: "Studio editor") { redo.tap(); usleep(700_000) }
                }
            } else {
                check(false, "Undo is on after adding the tile and a text")
            }
            if !text.exists { addTextFromTheBar("Hi") }
            XCTAssertTrue(text.waitForExistence(timeout: 5), "the text is on the canvas again")
            if !panel.exists {
                step("Tap the text (select it)", screen: "Studio editor", until: panel) { tapMiddle(of: text) }
            }
            step("Tap the heart-rate tile again (the text is selected)", screen: "Studio editor") {
                tapMiddle(of: tile)
                usleep(600_000)
            }
            print("EYETOUR studio tile \(debug("tile"))")
            hold(1, "the Studio, paused at 0 s: a text \"Hi\" was selected and the test then tapped the heart-rate tile. "
                 + "On the phone: tap the text, then tap the tile, as often as you like. — Does the tile get selected "
                 + "at once (its four corner handles show, the text's go) without jumping or moving?")
            studioIsOpen = true
        }

        // 2. The Ring design (a gauge), then "Share with heart rate" on that clip from its post.
        if runs(2) {
            if !studioIsOpen {
                // A resumed run left stop 1 out: nothing has opened the Studio yet.
                openSession(named: clips.session)
                try openStudio(offset: clips.offset)
                seekToStart()
            }
            pauseIfPlaying()
            setHeartRateTile(on: true, design: "ring")
            print("EYETOUR studio tile \(debug("tile"))")
            closeStudio()
            try showTheSeededPost()
            showAClipThatSharesWithHeartRate(preferred: clips.page)
            let upright = try shareWithHeartRate("the upright clip")
            print(String(format: "EYETOUR share upright: %.1f s to the preview; %@", upright.seconds, upright.facts))
            check(!upright.facts.hasPrefix("no video"), "the shared file has a video track (\(upright.facts))")
            hold(2, "the shared video of the upright clip, playing in the test's preview sheet (\(upright.facts)); the Clips "
                 + "post it came from is behind the sheet. On the phone: watch it, scrub it; drag the sheet down to half "
                 + "height by its grabber to see the post's tile above it (do not tap Done). — Is the tile in the shared "
                 + "video the post's tile (the Ring design, same place at the top, same stats and colours), does its number "
                 + "match the post's at the same second (it reads 90 at 0 s, 95 at 10 s, 100 at 20 s), does the ring's arc "
                 + "move in steps with the number, and is the picture no darker than the post's?")
            closeSharePreview()
        }

        // 3. The landscape clip, with a design that has a zone bar, shared three times in a row.
        if !runs(3) {
            // Left out whole: stop 4 needs nothing of it.
        } else if let widePage = clips.widePage {
            try reopenStudio(offset: clips.offset, session: clips.session)
            pauseIfPlaying()
            setHeartRateTile(on: true, design: "scorebug")
            print("EYETOUR studio tile \(debug("tile"))")
            closeStudio()
            try showTheSeededPost()
            showClip(widePage)
            var times: [Double] = []
            var facts = ""
            for round in 1 ... 3 {
                let shared = try shareWithHeartRate("the landscape clip, share \(round) of 3")
                times.append(shared.seconds)
                facts = shared.facts
                if round < 3 { closeSharePreview() }
            }
            let timesText = times.map { String(format: "%.1f s", $0) }.joined(separator: ", ")
            print("EYETOUR share landscape: \(timesText) to the preview; \(facts)")
            check(facts.hasPrefix("320 × 180"), "the landscape clip's shared file is upright landscape at its own size (\(facts))")
            check((times.last ?? 0) < max(10, 3 * (times.first ?? 0)),
                  "the third share was not much slower than the first (\(timesText))")
            hold(3, "the shared video of the LANDSCAPE clip in the preview sheet (\(facts)); it was shared three times "
                 + "in a row (\(timesText)). The post is behind the sheet, showing its third clip. — Is the video "
                 + "landscape and upright (not turned or stretched), with the Broadcast band across its width where the "
                 + "post draws it (the seed's feed look puts it at the top), does its zone bar change in steps as the "
                 + "number climbs (145 at 0 s to about 165 at the end), and did the app stay quick over the three shares?")
            closeSharePreview()
        } else {
            print("EYETOUR SKIP 3 (a dry run: the simulator seed has no landscape clip)")
        }

        // 4. Choose from Photos, with the code photo the seed added (prompt 335).
        if isDryRun || !wantsPhotoPick {
            print("EYETOUR SKIP 4 (opt-in: TEST_RUNNER_SNAPPET_EYE_TOUR_PHOTO_PICK=1; the photo picker shows the person's library)")
        } else if seededIDs["code"] == nil {
            print("EYETOUR SKIP 4 (the seed could not add its code photo)")
        } else {
            if try openARoutinesShareScanTab(stop: 4) {
                XCTFail("stop 4: a code in front of the camera was read before \"Choose from Photos\" could be tapped. "
                        + "Point the phone away from any code and run again with TEST_RUNNER_SNAPPET_EYE_TOUR_FROM=4")
                return
            }
            let choose = app.buttons["routine.share.photos"]
            XCTAssertTrue(choose.waitForExistence(timeout: 10), "the Scan tab offers Choose from Photos")
            // From here the person's library may be on screen: no screenshot until the picker is known to be gone.
            noScreenshotsWhile = "the photo picker (the person's library)"
            guard guardFront(before: "tap Choose from Photos") else { return }
            choose.tap()
            hold(4, "the system photo picker, opened from a routine's Share → Scan tab. On the phone: pick the NEWEST "
                 + "picture, a QR code on white that the test added just now (it deletes it at the end). — Is the "
                 + "import preview for \"Tour Photo Routine\" showing over the Gym Tracker's Routines?")
            try importTheScannedRoutine(named: "Tour Photo Routine", stop: 4)
        }
        finishTour()
    }

    /// Part 2 of the third tour (stops 5–7): the three scanners prompt 335 changed, on the REAL camera.
    /// No test videos: the test store with Festival's seeded lineup, nothing written to Photos. At each
    /// stop the test opens the scanner and holds while the person points the phone at a code on the
    /// Mac's screen (`TourCodes`); after the go it checks the landing.
    ///
    /// 5. A routine → Share → Scan, `routine.png` → the import preview over Routines; then imports it.
    /// 6. Festival, the seeded lineup → ⋯ → Scan a code, `festival.png` → the import confirm; then imports it.
    /// 7. Kilter → More → Scan QR code, `kilter.png` → "Climb not in your catalog" (a test launch's
    ///    catalog folder is empty).
    ///
    /// The camera must already be allowed for Snappet: the test does not answer that prompt, and a stop
    /// whose scanner shows the permission view fails with that as its message.
    func testGuidedFollowUpsTour2Scans() throws {
        startTour()

        // 5. A routine code, from a routine's share sheet.
        if runs(5) {
            let readAtOnce = try openARoutinesShareScanTab(stop: 5)
            let routineCamera = readAtOnce || requireTheCamera(stop: 5)
            var routineName = TourCodes.routineName
            if isDryRun {
                // The simulator has no camera: prompt 335's canned scan goes through the same `found`.
                routineName = "Scanned Leg Day"
                let sample = app.buttons["routine.share.scan.sample"]
                step("Tap Sample (a dry run's stand-in for the camera)", screen: "Gym Tracker — Routines") {
                    sample.tap()
                    usleep(800_000)
                }
            }
            let ask = "is the import preview for \"\(TourCodes.routineName)\" (Bodyweight Squat, Push-ups) showing over the Gym "
                + "Tracker's Routines, not the App Library?"
            if readAtOnce {
                hold(5, "a routine's Share sheet was opened on its Scan tab and the code was READ AT ONCE: a code was already "
                     + "in front of the camera, so the sheet has closed by itself. Nothing to point at. — With routine.png "
                     + "as that code: " + ask)
            } else {
                hold(5, "a routine's Share sheet on its Scan tab, the REAL camera running" + (routineCamera ? "" : " (NOT running)")
                     + ". On the phone: point it at routine.png on the Mac's screen. — Did the share sheet close by itself and "
                     + ask)
            }
            try importTheScannedRoutine(named: routineName, stop: 5)
        }

        // 6. A lineup code, from a lineup's share sheet.
        if runs(6) {
            openModule("festival", title: "Festival")
            let lineup = app.buttons["festival.lineup.snappet-test-festival"]
            let menu = app.buttons["festival.share.menu"]
            XCTAssertTrue(lineup.waitForExistence(timeout: 15), "Festival lists the seeded lineup")
            step("Tap the seeded lineup", screen: "Festival schedule", until: menu, timeout: 15) { lineup.tap() }
            let scanItem = app.buttons["Scan a code"]
            step("Tap ⋯ (share)", screen: "Festival share menu", until: scanItem) { menu.tap() }
            let festivalPhotos = app.buttons["festival.share.photos"]
            let festivalPicker = app.segmentedControls["festival.share.modePicker"]
            let festivalConfirm = app.buttons["festival.import.confirm"]
            step("Tap \"Scan a code\"", screen: "Share lineup") {
                usleep(500_000)   // the menu is still opening
                scanItem.tap()
            }
            var festivalReadAtOnce = try scannerOrLanding(stop: 6, scanner: festivalPicker, landing: festivalConfirm,
                                                          landingName: "the import confirm")
            if !festivalReadAtOnce, !festivalPhotos.waitForExistence(timeout: 3) {
                if festivalConfirm.exists || !festivalPicker.exists {
                    // The sheet went while the test looked for its Scan tab: a code in view was read.
                    festivalReadAtOnce = try scannerOrLanding(stop: 6, scanner: festivalPhotos, landing: festivalConfirm,
                                                              landingName: "the import confirm")
                } else {
                    // Seen on the simulator: the first "Scan a code" of a launch opens the sheet on My Code.
                    note("stop 6: \"Scan a code\" opened the share sheet on My Code, not on Scan; the test tapped Scan itself")
                    step("Tap Scan (the sheet opened on My Code)", screen: "Share lineup — Scan") {
                        festivalPicker.buttons["Scan"].tap()
                    }
                    festivalReadAtOnce = try scannerOrLanding(stop: 6, scanner: festivalPhotos, landing: festivalConfirm,
                                                              landingName: "the import confirm")
                }
            }
            let festivalCamera = festivalReadAtOnce || requireTheCamera(stop: 6)
            let festivalAsk = "is the import confirm \"Add a lineup\" for \"\(TourCodes.festivalName)\" "
                + "(a lineup · 2 sets · from the code, no download) showing?"
            if festivalReadAtOnce {
                hold(6, "Festival, the seeded lineup's Share sheet was opened on its Scan tab and the code was READ AT ONCE: a "
                     + "code was already in front of the camera, so the sheet has closed by itself. Nothing to point at. — "
                     + "With festival.png as that code: " + festivalAsk)
            } else {
                hold(6, "Festival, the seeded lineup's Share sheet on its Scan tab, the REAL camera running"
                     + (festivalCamera ? "" : " (NOT running)") + ". On the phone: point it at festival.png on the Mac's screen. — "
                     + "Did the share sheet close by itself and " + festivalAsk)
            }
            if isDryRun {
                closeAScannerSheet("Done")
            } else {
                let confirm = festivalConfirm
                let installed = app.buttons["festival.lineup.\(TourCodes.festivalPackID)"]
                if !confirm.waitForExistence(timeout: 10), !installed.exists {
                    XCTFail("stop 6: no import confirm after the scan (no \"festival.import.confirm\" button), and "
                            + "\"\(TourCodes.festivalName)\" is not installed. Share sheet still up: \(festivalPhotos.exists)")
                    return
                }
                if confirm.exists {
                    check(app.staticTexts[TourCodes.festivalName].exists, "the import confirm names the scanned lineup")
                    step("Tap the import button", screen: "Festival") { confirm.tap(); usleep(800_000) }
                }
                let name = app.staticTexts[TourCodes.festivalName]
                check(installed.waitForExistence(timeout: 10) || name.waitForExistence(timeout: 5),
                      "\"\(TourCodes.festivalName)\" is installed after the import")
            }
        }

        // 7. A climb code, in Kilter's scanner.
        if runs(7) {
            openModule("kilter", title: "Kilter Board")
            let more = app.buttons["kilter.more"]
            let scan = app.buttons["kilter.scan"]
            XCTAssertTrue(more.waitForExistence(timeout: 15), "Kilter shows its More menu")
            step("Tap More", screen: "Kilter More menu", until: scan) { more.tap() }
            let kilterPhotos = app.buttons["kilter.scanner.photos"]
            let kilterAlert = app.alerts["Climb not in your catalog"]
            step("Tap \"Scan QR code\"", screen: "Scan climb") {
                usleep(500_000)   // the menu is still opening
                scan.tap()
            }
            let kilterReadAtOnce = try scannerOrLanding(stop: 7, scanner: kilterPhotos, landing: kilterAlert,
                                                        landingName: "the \"Climb not in your catalog\" alert")
            let kilterCamera = kilterReadAtOnce || requireTheCamera(stop: 7)
            let kilterAsk = "is the alert \"Climb not in your catalog\" showing (a test launch has no catalog, so that is "
                + "the right landing)?"
            if kilterReadAtOnce {
                hold(7, "Kilter's \"Scan climb\" sheet was opened and the code was READ AT ONCE: a code was already in front "
                     + "of the camera, so the sheet has closed by itself. Nothing to point at; do not tap OK. — With kilter.png "
                     + "as that code: " + kilterAsk)
            } else {
                hold(7, "Kilter's \"Scan climb\" sheet, the REAL camera running" + (kilterCamera ? "" : " (NOT running)")
                     + ". On the phone: point it at kilter.png on the Mac's screen. — Did the sheet close by itself and "
                     + kilterAsk)
            }
            if isDryRun {
                closeAScannerSheet("Cancel")
            } else {
                let alert = kilterAlert
                if alert.waitForExistence(timeout: 10) {
                    let said = alert.staticTexts.allElementsBoundByIndex.map { $0.label }.joined(separator: " | ")
                    print("EYETOUR kilter alert: \(said)")
                    check(said.contains(TourCodes.kilterClimbID), "the alert names the scanned climb's id")
                    step("Tap OK", screen: "Kilter") { alert.buttons["OK"].tap() }
                } else {
                    // Answered and closed by the person already, or the scan never landed: say which it looks like.
                    check(!kilterPhotos.exists, "stop 7: the scanner sheet is gone after the scan")
                    check(false, "stop 7: the \"Climb not in your catalog\" alert was not showing after the go "
                          + "(fine only if it was closed on the phone before answering)")
                }
            }
        }
        finishTour()
    }

    /// The fourth tour (prompt 341), two stops: a Kilter climb's code and a Household invite's code, each read
    /// from a picture in Photos through that scanner's "Choose from Photos". The seed adds the two pictures
    /// (captioned KILTER / HOUSEHOLD, the newest in the library) and nothing else; they are deleted at the end.
    /// The test opens the picker and holds; the person taps the captioned picture and answers. The test takes
    /// no picture of the picker and taps nothing in it.
    ///
    /// 1. Kilter → More → Scan QR code → Choose from Photos, the KILTER picture → "Climb not in your catalog"
    ///    naming the climb (a test launch has no catalog).
    /// 2. Household → Household → Join a household → Scan an invite code → Choose from Photos, the HOUSEHOLD
    ///    picture → "Join Tour House?". The test then closes the join sheet; nothing is joined.
    func testGuidedCodesFromPhotosTour() throws {
        startTour()

        // 1. A climb's code, in Kilter's scanner.
        if runs(1) {
            openModule("kilter", title: "Kilter Board")
            let more = app.buttons["kilter.more"]
            let scan = app.buttons["kilter.scan"]
            XCTAssertTrue(more.waitForExistence(timeout: 15), "Kilter shows its More menu")
            step("Tap More", screen: "Kilter More menu", until: scan) { more.tap() }
            let photos = app.buttons["kilter.scanner.photos"]
            step("Tap \"Scan QR code\"", screen: "Scan climb", until: photos, timeout: 10) {
                usleep(500_000)   // the menu is still opening
                scan.tap()
            }
            XCTAssertTrue(photos.exists, "Kilter's scanner offers Choose from Photos")
            let alert = app.alerts["Climb not in your catalog"]
            if isDryRun {
                let sample = app.buttons["kilter.scan.sample"]
                step("Tap Sample (a dry run's stand-in for the photo picker)", screen: "Kilter") { sample.tap(); usleep(800_000) }
            } else {
                // From here the person's library may be on screen: no screenshot until the picker is known to be gone.
                noScreenshotsWhile = "the photo picker (the person's library)"
                guard guardFront(before: "tap Choose from Photos") else { return }
                photos.tap()
            }
            hold(1, "the system photo picker, opened from Kilter's \"Scan climb\" sheet. On the phone: tap the picture "
                 + "captioned \"KILTER test code\" (one of the two newest; the test added it and deletes it at the end). "
                 + "— Is the alert \"Climb not in your catalog\" showing?")
            if alert.waitForExistence(timeout: 10) {
                noScreenshotsWhile = nil
                let said = alert.staticTexts.allElementsBoundByIndex.map { $0.label }.joined(separator: " | ")
                print("EYETOUR kilter alert: \(said)")
                if !isDryRun {
                    check(said.contains(StudioDevicePhotosSeedCodes.climbID), "stop 1: the alert names the picture's climb")
                }
                step("Tap OK", screen: "Kilter") { alert.buttons["OK"].tap(); usleep(600_000) }
                check(!photos.exists, "stop 1: the scanner sheet is gone")
            } else {
                check(false, "stop 1: the \"Climb not in your catalog\" alert was not showing after the go "
                      + "(fine only if it was closed on the phone before answering)")
                if !photos.exists, more.exists { noScreenshotsWhile = nil }
                closeAScannerSheet("Cancel")
            }
        }

        // 2. An invite's code, in Household's join scanner.
        if runs(2) {
            openModule("household", title: "Household")
            let section = app.segmentedControls["household.section"].buttons["Household"]
            let join = app.buttons["household.members.join"]
            XCTAssertTrue(section.waitForExistence(timeout: 15), "Household shows its sections")
            step("Tap the Household section", screen: "Household — Household", until: join) { section.tap() }
            let scan = app.buttons["household.join.scan"]
            step("Tap \"Join a household\"", screen: "Join a household", until: scan) { join.tap() }
            let photos = app.buttons["household.join.scanner.photos"]
            step("Tap \"Scan an invite code\"", screen: "Scan invite", until: photos, timeout: 10) { scan.tap() }
            XCTAssertTrue(photos.exists, "the join scanner offers Choose from Photos")
            let house = isDryRun ? "Sample House" : StudioDevicePhotosSeedCodes.householdName
            if isDryRun {
                let sample = app.buttons["household.join.scan.sample"]
                step("Tap Sample (a dry run's stand-in for the photo picker)", screen: "Join a household") {
                    sample.tap(); usleep(800_000)
                }
            } else {
                noScreenshotsWhile = "the photo picker (the person's library)"
                guard guardFront(before: "tap Choose from Photos") else { return }
                photos.tap()
            }
            hold(2, "the system photo picker, opened from Household's \"Scan invite\" sheet. On the phone: tap the "
                 + "picture captioned \"HOUSEHOLD test code\". — Is the question \"Join \(house)?\" showing, with a "
                 + "field for your name? (Do not tap Join.)")
            let question = app.staticTexts["Join \(house)?"]
            let close = app.buttons["household.join.close"]
            if question.waitForExistence(timeout: 10) {
                noScreenshotsWhile = nil
                check(app.buttons["household.join.confirm"].exists, "stop 2: the question has its Join button")
                check(!photos.exists, "stop 2: the scanner sheet is gone")
            } else {
                check(false, "stop 2: \"Join \(house)?\" was not showing after the go")
                if !photos.exists, close.exists { noScreenshotsWhile = nil }
                closeAScannerSheet("Cancel")
            }
            if close.waitForExistence(timeout: 5) {
                step("Tap Cancel (nothing is joined)", screen: "Household — Household") { close.tap(); usleep(800_000) }
            }
            check(join.waitForExistence(timeout: 8), "stop 2: back on Household with nothing joined")
        }
        finishTour()
    }

    /// What prompt 341's two pictures carry (`StudioDevicePhotosSeed.codePhotoClimb` / `codePhotoInvite`; the app's
    /// types are not in the UI-test target).
    private enum StudioDevicePhotosSeedCodes {
        static let climbID = "0341C0DE0341C0DE0341C0DE0341C0DE"
        static let householdName = "Tour House"
    }

    // MARK: The follow-ups tour's steps

    private var failedChecks: [String] = []

    /// A reading the tour makes itself. A failed one is printed and kept, and fails the test at its end
    /// (`finishTour`): the person's remaining stops still run.
    private func check(_ passed: Bool, _ what: String) {
        print("EYETOUR CHECK \(passed ? "ok" : "FAILED") — \(what)")
        if !passed { failedChecks.append(what) }
    }

    private func finishTour() {
        for (index, what) in notes.enumerated() { print("EYETOUR NOTE \(index + 1) of \(notes.count) — \(what)") }
        XCTAssertTrue(failedChecks.isEmpty, "the tour's own readings that failed: \(failedChecks.joined(separator: "; "))")
    }

    /// Drags the post's carousel until its counter reads "<wanted>/…".
    private func showClip(_ wanted: Int) {
        let feed = app.scrollViews["clips.feed"]
        let counter = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[0-9]+/[0-9]+")).firstMatch
        let current: () -> Int? = { counter.exists ? Int(String(counter.label.split(separator: "/").first ?? "")) : nil }
        for _ in 0 ..< 8 {
            guard let now = current(), now != wanted else { break }
            guard guardFront(before: "drag the carousel"), let page = visiblePage(in: feed) else { break }
            let f = page.frame
            let forward = now < wanted
            step("Drag the carousel \(forward ? "left" : "right") (clip \(now) → \(wanted))", screen: "Clips feed") {
                let from = app.coordinate(withNormalizedOffset: .zero)
                    .withOffset(CGVector(dx: f.minX + f.width * (forward ? 0.85 : 0.15), dy: f.midY))
                from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: f.width * (forward ? -0.7 : 0.7), dy: 0)),
                           withVelocity: .default, thenHoldForDuration: 0.1)
                usleep(800_000)
            }
        }
        XCTAssertEqual(current(), wanted, "the carousel shows clip \(wanted) of the post (its counter reads "
                       + "\"\(counter.exists ? counter.label : "nothing")\")")
    }

    /// Drags the feed until `element` is clear of the tab bar (the post's action row sits under its clip).
    private func bringIntoTheFeed(_ element: XCUIElement) {
        let feed = app.scrollViews["clips.feed"]
        for _ in 0 ..< 4 {
            guard element.exists else { return }
            let tabBar = app.tabBars.firstMatch
            let bottom = min(feed.frame.maxY, tabBar.exists ? tabBar.frame.minY : feed.frame.maxY) - 12
            let over = element.frame.maxY - bottom
            guard over > 0, guardFront(before: "drag the feed") else { return }
            let distance = min(260, over + 40)
            step("Drag the feed up \(Int(distance)) points (the post's buttons)", screen: "Clips feed") {
                let from = feed.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
                from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -distance)),
                           withVelocity: .slow, thenHoldForDuration: 0.3)
                usleep(600_000)
            }
        }
    }

    /// The post's share button on the clip that is showing, which must offer "Share with heart rate";
    /// waits for the test's preview of the shared file (`ClipSharePreviewSeam`). Returns the seconds from
    /// the tap to the preview and the file's facts ("540 × 960 px · 40.0 s · no sound").
    private func shareWithHeartRate(_ what: String) throws -> (seconds: Double, facts: String) {
        guard let share = shareButtonOfThePostOnScreen() else {
            XCTFail("\(what): the post on screen has no share button")
            throw TourStop.cannotGoOn
        }
        bringIntoTheFeed(share)
        guard share.label == "Share with heart rate" else {
            XCTFail("\(what): the post offers \"\(share.label)\", not \"Share with heart rate\" (a baked clip, a reel, "
                    + "or a clip with no heart rate is showing)")
            throw TourStop.cannotGoOn
        }
        let done = app.buttons["clips.share.preview.done"]
        let alert = app.alerts.firstMatch
        let systemSheet = app.otherElements["ActivityListView"]
        var seconds = 0.0
        step("Tap Share with heart rate (\(what))", screen: "Shared video preview") {
            let started = Date()
            share.tap()
            let deadline = started.addingTimeInterval(240)
            while Date() < deadline, !done.exists, !alert.exists, !systemSheet.exists { usleep(200_000) }
            seconds = Date().timeIntervalSince(started)
        }
        if alert.exists {
            let said = alert.staticTexts.allElementsBoundByIndex.map { $0.label }.joined(separator: " | ")
            XCTFail("\(what): the share was not prepared — \(said)")
            throw TourStop.cannotGoOn
        }
        if systemSheet.exists {
            XCTFail("\(what): the system share sheet opened, not the test's preview (launch argument -uiTestClipSharePreview)")
            throw TourStop.cannotGoOn
        }
        guard done.exists else {
            XCTFail(String(format: "%@: no shared video after %.0f s (no preview, no alert)", what, seconds))
            throw TourStop.cannotGoOn
        }
        let facts = app.staticTexts["clips.share.preview.facts"]
        let read = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND label != 'reading…'"),
                                             object: facts)
        _ = XCTWaiter().wait(for: [read], timeout: 15)
        return (seconds, facts.exists ? facts.label : "facts not read")
    }

    private enum TourStop: Error { case cannotGoOn }

    /// The feed may hold more than one post (its Activities level splits a session), each with a share
    /// button: the one that belongs to the carousel on screen is the nearest one under it.
    private func shareButtonOfThePostOnScreen() -> XCUIElement? {
        let feed = app.scrollViews["clips.feed"]
        guard let page = visiblePage(in: feed) else { return nil }
        let top = page.frame.maxY - 20
        _ = app.buttons.matching(identifier: "clips.post.share").firstMatch.waitForExistence(timeout: 10)
        return app.buttons.matching(identifier: "clips.post.share").allElementsBoundByIndex
            .filter { $0.exists && $0.frame.minY >= top }
            .min { $0.frame.minY < $1.frame.minY }
    }

    /// Shows `preferred` in the carousel; if that clip does not offer "Share with heart rate" (a baked
    /// clip of the simulator's seed), tries the post's other clips. Fails when none offers it.
    private func showAClipThatSharesWithHeartRate(preferred: Int) {
        let counter = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[0-9]+/[0-9]+")).firstMatch
        let count = counter.exists ? Int(String(counter.label.split(separator: "/").last ?? "")) ?? 1 : 1
        for page in [preferred] + (1 ... max(1, count)).filter({ $0 != preferred }) {
            if count > 1 { showClip(min(page, count)) }
            if shareButtonOfThePostOnScreen()?.label == "Share with heart rate" { return }
        }
        XCTFail("no clip of the post on screen offers \"Share with heart rate\"")
    }

    private var notes: [String] = []

    /// Something the tour saw that is not what it checks, kept for its end (`finishTour` prints them).
    private func note(_ what: String) {
        print("EYETOUR NOTE — \(what)")
        notes.append(what)
    }

    /// Done on the preview sheet, if it is still up (the person may have closed it at a stop).
    private func closeSharePreview() {
        let done = app.buttons["clips.share.preview.done"]
        guard done.exists else { return }
        step("Tap Done on the shared video's preview", screen: "Clips feed") {
            done.tap()
            let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: done)
            _ = XCTWaiter().wait(for: [gone], timeout: 10)
            usleep(500_000)
        }
    }

    /// The Apps tab, back out of whatever mini-app its stack shows to the App Library, then the mini-app.
    private func openModule(_ id: String, title: String) {
        let anyCard = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'moduleCard.'")).firstMatch
        step("Tap the Apps tab", screen: currentScreen) {
            app.tabBars.buttons["Apps"].tap()
            usleep(600_000)
        }
        for _ in 0 ..< 5 where !anyCard.exists {
            let back = app.navigationBars.buttons.element(boundBy: 0)
            guard back.exists else { break }
            step("Tap Back (towards the App Library)", screen: currentScreen) { back.tap(); usleep(800_000) }
        }
        XCTAssertTrue(anyCard.waitForExistence(timeout: 10), "the App Library is showing (to open \(title))")
        let card = app.buttons["moduleCard.\(id)"]
        // Its frame, not `isHittable` (which throws on the phone for an element scrolled off screen).
        let inView = { () -> Bool in
            guard card.exists else { return false }
            let tabBar = self.app.tabBars.firstMatch
            let bottom = tabBar.exists ? tabBar.frame.minY : self.app.frame.maxY
            return card.frame.midY > 120 && card.frame.midY < bottom - 20
        }
        for _ in 0 ..< 10 where !inView() {
            guard guardFront(before: "scroll the App Library") else { return }
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(inView(), "the App Library shows \(title)'s card")
        step("Tap \(title)", screen: title) { card.tap(); usleep(800_000) }
    }

    /// Gym Tracker → Routines → the first routine → Share → the Scan tab. True when a code already in
    /// front of the camera was read at once (the sheet is gone and the import preview is up).
    @discardableResult
    private func openARoutinesShareScanTab(stop: Int) throws -> Bool {
        openModule("workout-log", title: "Gym Tracker")
        let routines = app.segmentedControls.buttons["Routines"]
        XCTAssertTrue(routines.waitForExistence(timeout: 15), "the Gym Tracker shows its sections")
        let row = app.buttons.matching(identifier: "routineRow").firstMatch
        step("Tap Routines", screen: "Gym Tracker — Routines", until: row, timeout: 15) { routines.tap() }
        let share = app.buttons["routine.share"]
        step("Tap the first routine", screen: "Routine detail", until: share, timeout: 15) { row.tap() }
        let picker = app.segmentedControls["routine.share.modePicker"]
        step("Tap Share (the QR button)", screen: "Share routine — My Code", until: picker, timeout: 15) { share.tap() }
        let photos = app.buttons["routine.share.photos"]
        step("Tap Scan", screen: "Share routine — Scan") { picker.buttons["Scan"].tap() }
        return try scannerOrLanding(stop: stop, scanner: photos, landing: app.buttons["routine.import.confirm"],
                                    landingName: "the import preview")
    }

    /// After a scanner was opened: waits until the scanner (`scanner`, something only it shows) or what a
    /// read code lands on (`landing`) is on screen (prompt 338). A code that is already in front of the
    /// camera is read within a second, and the sheet closes before the test has seen it: that is not a
    /// failure. Returns true for it, with an `EYETOUR NOTE`; false when the scanner is up and stays up
    /// for two seconds. Fails the stop when neither shows.
    private func scannerOrLanding(stop: Int, scanner: XCUIElement, landing: XCUIElement, landingName: String,
                                  timeout: TimeInterval = 15) throws -> Bool {
        var found = DeviceTourRules.ScannerArrival.waiting
        let deadline = Date().addingTimeInterval(timeout)
        while found == .waiting, Date() < deadline {
            found = DeviceTourRules.arrival(scannerUp: scanner.exists, landingUp: landing.exists)
            if found == .waiting { usleep(300_000) }
        }
        // The scanner is up: a code in view would be read now. Give it two seconds before asking the person.
        let settle = Date().addingTimeInterval(2)
        while found == .scanner, Date() < settle {
            usleep(300_000)
            if landing.exists { found = .readAtOnce }
        }
        switch found {
        case .scanner:
            return false
        case .readAtOnce:
            note("stop \(stop): a code was already in front of the camera when the scanner opened and was read at "
                 + "once; \(landingName) is showing")
            observed("Wait: \(landingName) is up (the code was read at once)", screen: currentScreen)
            return true
        case .waiting:
            XCTFail("stop \(stop): \(Int(timeout)) s after opening the scanner neither the scanner nor \(landingName) "
                    + "is on screen")
            throw TourStop.cannotGoOn
        }
    }

    /// True when the scanner on screen runs the camera. The scanner draws "Camera access" (never asked) or
    /// "Camera is off" (denied) in its place; the test does not answer for the person, so on the phone
    /// that fails the stop, with what to do. In a dry run the simulator has no camera: noted, and false.
    @discardableResult
    private func requireTheCamera(stop: Int) -> Bool {
        let noCamera = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label IN {'Camera access', 'Camera is off'}")).firstMatch
        guard noCamera.waitForExistence(timeout: 3) else { return true }
        if isDryRun {
            print("EYETOUR DRY \(stop): the scanner shows \"\(noCamera.label)\" (the simulator has no camera)")
        } else {
            XCTFail("stop \(stop): the scanner shows \"\(noCamera.label)\" instead of the camera. Allow the camera for "
                    + "Snappet in Settings (the test does not answer that prompt), then run again with "
                    + "TEST_RUNNER_SNAPPET_EYE_TOUR_FROM=\(stop)")
        }
        return false
    }

    /// After a routine was scanned (or picked from Photos): the import preview must be up over the Gym
    /// Tracker's Routines; import it and find it in the list. The person may have tapped "Add to my
    /// routines" already: then only the list is checked.
    private func importTheScannedRoutine(named name: String, stop: Int) throws {
        let confirm = app.buttons["routine.import.confirm"]
        let listed = app.buttons.matching(identifier: "routineRow")
            .matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        if !confirm.waitForExistence(timeout: 10), !listed.exists {
            let sheetUp = app.segmentedControls["routine.share.modePicker"].exists
            let library = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'moduleCard.'")).firstMatch.exists
            XCTFail("stop \(stop): no import preview after the scan (no \"Add to my routines\" button) and no "
                    + "\"\(name)\" in Routines. Share sheet still up: \(sheetUp); on the App Library: \(library)")
            throw TourStop.cannotGoOn
        }
        // The picker, if stop 4 opened one, is gone once the preview (or the list) shows.
        noScreenshotsWhile = nil
        if confirm.exists {
            observed("Wait: the import preview is up", screen: "Import routine")
            check(app.staticTexts[name].exists, "stop \(stop): the import preview is \"\(name)\"'s")
            step("Tap \"Add to my routines\"", screen: "Gym Tracker — Routines") { confirm.tap(); usleep(800_000) }
        }
        check(listed.waitForExistence(timeout: 15), "stop \(stop): \"\(name)\" is in Routines after the import")
        check(app.buttons["routines.add"].exists, "stop \(stop): the scan ended on the Gym Tracker's Routines")
        check(!app.buttons["moduleCard.workout-log"].exists, "stop \(stop): the Gym Tracker stayed in the stack (not the App Library)")
    }

    /// A dry run closes the scanner it could not use.
    private func closeAScannerSheet(_ button: String) {
        let close = app.buttons[button].firstMatch
        guard close.exists else { return }
        step("Tap \(button) (a dry run: nothing was scanned)", screen: currentScreen) { close.tap(); usleep(800_000) }
    }

    /// The Clips tab, scrolled until the seeded post's carousel is on screen (frames, not `isHittable`).
    private func showTheSeededPost() throws {
        let feed = app.scrollViews["clips.feed"]
        step("Tap the Clips tab", screen: "Clips feed", until: feed, timeout: 15) { app.tabBars.buttons["Clips"].tap() }
        // Whichever page of the carousel is showing (the person may have swiped it).
        let onScreen = { self.visiblePage(in: feed) != nil }
        for _ in 0 ..< 6 where !onScreen() {
            guard guardFront(before: "scroll the Clips feed") else { return }
            step("Swipe the feed up to the seeded post", screen: "Clips feed") { feed.swipeUp(); usleep(500_000) }
        }
        XCTAssertTrue(onScreen(), "the seeded post is on screen")
    }

    /// The page of the seeded post's carousel whose middle is on screen, judged by frames.
    private func visiblePage(in feed: XCUIElement) -> XCUIElement? {
        let screen = feed.frame
        let pages = app.descendants(matching: .any).matching(identifier: "clips.post.page").allElementsBoundByIndex
        return pages.first { page in
            let f = page.frame
            return page.exists && screen.contains(CGPoint(x: f.midX, y: f.midY))
        }
    }

    /// Drags the carousel right until its counter reads "1/…" (the first clip). The counter shows on a
    /// post with more than one clip, as the seed's has; a drag by most of the page's width moves one page.
    private func showTheFirstClip() {
        let feed = app.scrollViews["clips.feed"]
        let first = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '1/'")).firstMatch
        for _ in 0 ..< 4 where !first.exists {
            guard guardFront(before: "swipe the carousel"), let page = visiblePage(in: feed) else { break }
            let f = page.frame
            step("Drag the carousel right (towards the first clip)", screen: "Clips feed") {
                let from = app.coordinate(withNormalizedOffset: .zero)
                    .withOffset(CGVector(dx: f.minX + f.width * 0.15, dy: f.midY))
                from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: f.width * 0.7, dy: 0)),
                           withVelocity: .default, thenHoldForDuration: 0.1)
                usleep(800_000)
            }
        }
        XCTAssertTrue(first.exists, "the carousel shows the post's first clip")
    }

    /// With an overlay selected the overlay panel stands where the action bar was (`StudioEditorView`):
    /// its Done deselects, or else an empty spot of the preview does, whatever the person left selected.
    private func showTheActionBar() {
        let bar = app.scrollViews["studioActionBar"]
        guard !bar.exists else { return }
        let done = app.buttons["Done"].firstMatch
        if done.exists {
            step("Tap Done on the overlay panel (deselect)", screen: "Studio editor", until: bar, timeout: 5) { done.tap() }
        } else {
            deselectOnThePreview()
            XCTAssertTrue(bar.waitForExistence(timeout: 5), "the action bar is back")
        }
    }

    /// Back to the session the Gym Tracker tab left open (or open it again), then the clip.
    private func reopenStudio(offset: Int, session: String? = nil) throws {
        let thumb = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == 'mediaThumb' AND label == %@", "Video at +\(offset)s")).firstMatch
        step("Tap the Apps tab (back to the session)", screen: "Session detail") {
            app.tabBars.buttons["Apps"].tap()
            _ = thumb.waitForExistence(timeout: 5)
        }
        if !thumb.exists { openSession(named: session ?? sessionName) }
        try openStudio(offset: offset)
    }

    private func textChip(_ text: String) -> XCUIElement {
        // The canvas sits inside the preview, whose identifier replaces the chip's own.
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == 'Text overlay' AND value == %@", text)).firstMatch
    }

    /// The text overlay on the canvas, whatever it says: for a guided tour's stops after one where
    /// the person may have edited the text. The tours put one text on the canvas; the tests that
    /// check a text's wording use `textChip(_:)`.
    private func theOnlyTextChip() -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Text overlay'")).firstMatch
    }

    /// A tap at the middle of an element's frame, in screen coordinates (no hit-test of the element).
    private func tapMiddle(of element: XCUIElement) {
        let f = element.frame
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: f.midX, dy: f.midY)).tap()
    }

    /// Deselect by tapping the preview where nothing is: the point of a 9 × 9 grid over the preview
    /// that is farthest from the tile, every overlay, every resize handle and the seed's debug
    /// buttons, read from their frames now. A fixed spot no longer works: since prompt 331 the tile
    /// starts where the feed draws it (the seed's hero card at the top left), where the old tap was.
    private func deselectOnThePreview() {
        // The preview's identifier is on everything inside it too: the preview is the largest.
        let inPreview = app.descendants(matching: .any).matching(identifier: "studioPreview").allElementsBoundByIndex
        guard let preview = inPreview.map({ $0.frame }).max(by: { $0.width * $0.height < $1.width * $1.height }),
              preview.width > 0 else { XCTFail("no preview to tap"); return }
        let obstacles = app.descendants(matching: .any).matching(NSPredicate(format:
            "label ENDSWITH ' overlay' OR label BEGINSWITH 'Resize' OR (identifier == 'studioPreview' AND label CONTAINS 'BPM') "
            + "OR identifier IN {'studioHRTile', 'studioDebug.revertInPhotos', 'studioDevice.deleteTestAssets'}"))
            .allElementsBoundByIndex.map({ $0.frame }).filter { !$0.isEmpty && $0 != preview }
        func clearance(_ p: CGPoint) -> CGFloat {
            var best = CGFloat.greatestFiniteMagnitude
            for r in obstacles {
                let dx: CGFloat = max(r.minX - p.x, 0, p.x - r.maxX)
                let dy: CGFloat = max(r.minY - p.y, 0, p.y - r.maxY)
                best = min(best, hypot(dx, dy))
            }
            return best
        }
        var grid: [CGPoint] = []
        for i in 1 ... 9 {
            for j in 1 ... 9 {
                let x: CGFloat = preview.minX + preview.width * CGFloat(i) / 10
                let y: CGFloat = preview.minY + preview.height * CGFloat(j) / 10
                grid.append(CGPoint(x: x, y: y))
            }
        }
        guard let spot = grid.max(by: { clearance($0) < clearance($1) }) else { return }
        // The handles' frames are their touch targets, and an unselected item takes touches only in its
        // own box (prompt 329), so a spot a finger's half-width clear of every frame selects nothing.
        XCTAssertGreaterThan(clearance(spot), 12, "an empty spot on the preview \(preview) clear of \(obstacles)")
        step("Tap an empty spot of the preview (deselect)", screen: "Studio editor") {
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: spot.x, dy: spot.y)).tap()
            usleep(800_000)
        }
    }

    // MARK: Tour plumbing (prompts 319f, 319g)

    /// Go files left by an earlier tour are removed, so none releases a stop; `EYE_TOUR_FROM` is read.
    private func startTour() {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
        for n in 1 ... 9 { try? FileManager.default.removeItem(at: tmp.appendingPathComponent("eyetour-go-\(n)")) }
        tourFrom = DeviceTourRules.firstStop(ProcessInfo.processInfo.environment["SNAPPET_EYE_TOUR_FROM"])
    }

    /// False when the person answered `stop` in an earlier run (`TEST_RUNNER_SNAPPET_EYE_TOUR_FROM`,
    /// `DeviceTourRules.isAnswered`): the third tour then leaves the stop out whole, its set-up, its
    /// hold and what follows the hold (prompt 338). What follows a scan stop needs the person's scan,
    /// which a new launch does not have; and no stop of that tour needs an earlier one's result.
    /// (The 319f and 319g tours build each stop on the one before and nothing in them needs what the
    /// person did, so they run an answered stop's steps and only its hold passes at once.)
    private func runs(_ stop: Int) -> Bool {
        guard DeviceTourRules.isAnswered(stop: stop, from: tourFrom) else { return true }
        print("EYETOUR SKIP \(stop) (answered before: TEST_RUNNER_SNAPPET_EYE_TOUR_FROM=\(tourFrom))")
        return false
    }

    /// The person may have played the preview at a stop; the button's label says which ("Pause" while playing).
    private func pauseIfPlaying() {
        let play = app.buttons["studioPlayPause"]
        if play.exists, play.label.localizedCaseInsensitiveContains("pause") {
            step("Tap Pause", screen: "Studio editor") { play.tap(); usleep(500_000) }
        }
    }

    /// The action bar's Text → type → Add; the new text is selected.
    private func addTextFromTheBar(_ text: String) {
        showTheActionBar()
        // The HR tool may have left the bar at its far end: Text is off to the left. Its frame, not
        // `isHittable` (which throws for an element scrolled off screen), says when it is in view.
        let addText = app.buttons["studioAddText"]
        let bar = app.scrollViews["studioActionBar"]
        let inView = { addText.exists && bar.frame.insetBy(dx: 8, dy: 0).contains(addText.frame) }
        // A swipe flings past it (the phone, first tour): drag the bar by just what is missing.
        for _ in 0 ..< 6 where !inView() {
            guard guardFront(before: "drag the action bar"), addText.exists else { break }
            let b = bar.frame, t = addText.frame
            let dx: CGFloat = t.maxX > b.maxX - 8 ? -(t.maxX - b.maxX + 40)
                : t.minX < b.minX + 8 ? (b.minX - t.minX + 40) : 0
            guard dx != 0 else { break }   // in the bar's width but not its height: dragging will not help
            // From the bar's middle, 150 points either way stays on a 375-point screen.
            let clamped = max(-150, min(150, dx))
            step("Drag the action bar \(Int(clamped)) points towards Text", screen: "Studio editor") {
                let from = bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: clamped, dy: 0)),
                           withVelocity: .slow, thenHoldForDuration: 0.3)
                usleep(500_000)
            }
        }
        XCTAssertTrue(inView(), "Text is in view on the action bar")
        let alert = app.alerts["Add text"]
        step("Tap Text", screen: "Add text alert", until: alert) { addText.tap() }
        step("Type \"\(text)\" and tap Add", screen: "Studio editor") {
            alert.textFields.firstMatch.tap()
            alert.textFields.firstMatch.typeText(text)
            alert.buttons["Add"].tap()
        }
    }

    private var tourFrom = 1

    /// A tour holds for a person, so it must never start its seed unasked: skip before the launch.
    /// (Prompt 336: on the simulator `TEST_RUNNER_SNAPPET_EYE_TOUR_DRY=1` asks for a tour's dry run,
    /// and a tour whose stops were all answered before is skipped whole.)
    override func setUpWithError() throws {
        let environment = ProcessInfo.processInfo.environment
        let asked = environment["SNAPPET_EYE_TOUR"] == "1"
            || (!TestStoreGuard.isRealDevice && environment["SNAPPET_EYE_TOUR_DRY"] == "1")
        if name.contains("testGuided"), !asked {
            throw XCTSkip("opt-in: TEST_RUNNER_SNAPPET_EYE_TOUR=1; holds for a person at each stop")
        }
        if isFollowUpsStudioTour,
           DeviceTourRules.isAnswered(part: 1 ... 4, from: DeviceTourRules.firstStop(environment["SNAPPET_EYE_TOUR_FROM"])) {
            throw XCTSkip("stops 1–4 were answered before (TEST_RUNNER_SNAPPET_EYE_TOUR_FROM)")
        }
        try super.setUpWithError()
    }

    /// Holds on the current screen until the Mac says go. No answer in 20 minutes stops the tour (a
    /// forgotten run must not go on to Save to original with nobody watching); the clean-up still runs.
    private func hold(_ stop: Int, _ what: String) {
        observed("Stop \(stop) — \(what)", screen: currentScreen)
        print("EYETOUR STOP \(stop) \(what)")
        guard !DeviceTourRules.isAnswered(stop: stop, from: tourFrom) else {
            print("EYETOUR GO \(stop) (answered before)")
            return
        }
        // A dry run on the simulator has no person to wait for (prompt 336).
        guard !isDryRun else { print("EYETOUR GO \(stop) (dry run)"); return }
        let go = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("eyetour-go-\(stop)")
        let deadline = Date().addingTimeInterval(20 * 60)
        while Date() < deadline, !FileManager.default.fileExists(atPath: go.path) { usleep(500_000) }
        guard FileManager.default.fileExists(atPath: go.path) else {
            XCTFail("no answer at stop \(stop) within 20 minutes; the tour stops here")
            return
        }
        try? FileManager.default.removeItem(at: go)
        print("EYETOUR GO \(stop)")
    }

    // MARK: Steps

    private func assertTileStarts(atCapture capture: Double) throws {
        seekToStart()
        let r = try reading()
        let line = String(format: "t=%.3f bpm %.2f expected %.2f", r.time, r.bpm, ramp(capture + r.time))
        print("STUDIO-DEVICE second save: \(line)")
        observed("Read: after the second save \(line)", screen: "Studio editor")
        XCTAssertEqual(r.bpm, ramp(capture + r.time), accuracy: bpmTolerance,
                       "after the second save the tile reads the session at \(capture + r.time) s")
    }

    private func saveToOriginal() throws {
        openExportMenu()
        let bake = app.buttons["studioBakeRevertible"]
        XCTAssertTrue(bake.waitForExistence(timeout: 5), "Save to original is offered for one clip")
        step("Tap \"Save to original\"", screen: "Photos permission alert") {
            bake.tap()
            _ = springboard.alerts.firstMatch.waitForExistence(timeout: 30)
        }
        let savedAlert = app.alerts["Saved to original"]
        let deadline = Date().addingTimeInterval(120)
        while Date() < deadline, !savedAlert.exists {
            tapPhotosButton(["Modify"])
            if app.alerts.firstMatch.exists, !savedAlert.exists {
                let text = app.alerts.firstMatch.staticTexts.allElementsBoundByIndex.map { $0.label }
                observed("Alert: \(text.joined(separator: " | "))", screen: "Couldn't save alert")
                XCTFail("the save stopped: \(text)")
                return
            }
            usleep(500_000)
        }
        XCTAssertTrue(savedAlert.exists, "the save finished")
        observed("Wait: the save finished", screen: "Saved to original alert")
        step("Tap OK", screen: "Studio editor") {
            savedAlert.buttons["OK"].tap()
            waitFor("studioDebug.phase", "ready", timeout: 30)
        }
    }

    private func exportAsNewVideo() throws {
        openExportMenu()
        let state = any("studioDebug.export")
        step("Tap \"Export as new video\"", screen: "Share sheet") {
            app.buttons["studioExportNew"].tap()
            let finished = expectation(for: NSPredicate(format: "label == 'exported' OR label BEGINSWITH 'failed'"),
                                       evaluatedWith: state)
            wait(for: [finished], timeout: 180)
            _ = app.otherElements["ActivityListView"].waitForExistence(timeout: 8)
        }
        XCTAssertEqual(state.label, "exported")
    }

    private func openExportMenu() {
        let export = app.buttons["studioExport"]
        let on = expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: export)
        wait(for: [on], timeout: 30)
        step("Tap Export", screen: "Export menu", until: app.buttons["studioExportNew"], timeout: 5) { export.tap() }
    }

    /// Drag the selected clip's leading trim handle to the right.
    /// Trim about `seconds` off the start of the selected clip: drag the handle (50 points a second at
    /// the default zoom), read the trim back, and drag again for what is missing — a synthesized drag on
    /// the phone is sometimes not taken. Ends within half a second of the target.
    private func trimStart(by seconds: Double) throws {
        let target = try XCTUnwrap(visibleClip()).trimStart + seconds
        for _ in 0 ..< 6 {
            let now = try XCTUnwrap(visibleClip()).trimStart
            let missing = target - now
            if abs(missing) < 0.5 { return }
            trimStart(points: CGFloat(min(200, max(-200, missing * 50))))
        }
    }

    private func trimStart(points: CGFloat) {
        // Every element of the timeline carries the timeline's identifier (the outer one wins), and the
        // two trim handles are images labelled like their clip: the leading one is the left-most.
        let handles = app.images.matching(NSPredicate(format: "label BEGINSWITH 'Video clip' AND label CONTAINS 'selected'"))
        XCTAssertTrue(handles.firstMatch.waitForExistence(timeout: 8), "the selected clip shows its trim handles")
        guard let handle = handles.allElementsBoundByIndex.min(by: { $0.frame.minX < $1.frame.minX }) else {
            XCTFail("no trim handle"); return
        }
        // Not its centre: with the playhead at the clip's start, the 2-point playhead line is drawn over
        // the handle's middle and takes the touch (it scrubs instead).
        let from = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5))
        step("Drag the start trim handle \(Int(points)) points right", screen: "Studio editor") {
            from.press(forDuration: 0.15, thenDragTo: from.withOffset(CGVector(dx: points, dy: 0)),
                       withVelocity: .slow, thenHoldForDuration: 0.2)
            usleep(600_000)
        }
    }

    /// Back to 0 s by dragging the ruler to the right, from just right of the playhead line (prompt 319g).
    /// Not the lane under the clip: that is the overlays' lane, where a drag on a text's bar moves the
    /// text's time window instead of the playhead. Not the clip strip: a start within 22 points of the
    /// selected clip's edge is a trim (`StudioTimelineTouch.target`), and just after the clip's start
    /// that is right of the playhead. A drag that starts above the strip always scrubs (prompt 324; the
    /// ruler scrub is checked in `testExportCancelAndScrubbing`). Reads the playhead after each drag.
    private func seekToStart() {
        let playhead = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Playhead'")).firstMatch
        for _ in 0 ..< 15 {
            guard let t = Double(debug("playhead")), t > 0.001 else { break }
            guard playhead.waitForExistence(timeout: 5) else { XCTFail("no playhead"); return }
            let line = playhead.frame
            let start = CGPoint(x: line.midX + 12, y: line.midY - 57)   // −57: the ruler, above the strip
            // The drag ends on screen (about 3.5 s of timeline on a 390-point screen); the loop does the rest.
            let room = app.frame.maxX - start.x - 8
            let distance = min(room, CGFloat(t) * 50 + 20)
            step("Drag the ruler \(Int(distance)) points right (back towards the start)", screen: "Studio editor") {
                let from = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: start.x, dy: start.y))
                from.press(forDuration: 0.15, thenDragTo: from.withOffset(CGVector(dx: distance, dy: 0)),
                           withVelocity: .slow, thenHoldForDuration: 0.4)
                usleep(400_000)
            }
        }
        let now = Double(debug("playhead")) ?? -1
        print("STUDIO-DEVICE seek to start: playhead \(now)")
        XCTAssertEqual(now, 0, accuracy: 0.05, "the playhead is back at the start")
    }

    /// Drag the timeline to the left from the playhead's line, `dy` points below its middle:
    /// −16 is on the clip strip, −57 the ruler, +40 the lane under the clip.
    private func scrubForward(points: CGFloat, dy: CGFloat = 40) {
        let playhead = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Playhead'")).firstMatch
        XCTAssertTrue(playhead.waitForExistence(timeout: 5))
        let from = playhead.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .withOffset(CGVector(dx: points / 2, dy: dy))
        from.press(forDuration: 0.15, thenDragTo: from.withOffset(CGVector(dx: -points, dy: 0)),
                   withVelocity: .slow, thenHoldForDuration: 0.4)
        usleep(400_000)
    }

    private func addHeartRateTile() { setHeartRateTile(on: true) }

    /// `design`: a `HRTileTemplate` raw value to pick in the sheet once the tile is on (prompt 319g).
    private func setHeartRateTile(on: Bool, design: String? = nil) {
        showTheActionBar()
        let bar = app.scrollViews["studioActionBar"]
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        let tool = app.buttons["studioHRTool"]
        step("Swipe the action bar to the HR tool", screen: "Studio editor", until: tool, timeout: 5) {
            for _ in 0 ..< 3 { bar.swipeLeft() }
        }
        let enable = app.switches["hrTileEnable"]
        step("Tap the HR tool", screen: "Heart-rate tile sheet", until: enable, timeout: 5) { tool.tap() }
        let want = on ? "1" : "0"
        if enable.value as? String != want {
            step("Switch the heart-rate tile \(on ? "on" : "off")", screen: "Heart-rate tile sheet") {
                enable.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
            }
        }
        XCTAssertEqual(enable.value as? String, want)
        if on, let design {
            let card = app.buttons["studioTileTemplate.\(design)"]
            XCTAssertTrue(card.waitForExistence(timeout: 5), "the sheet offers the \(design) design")
            step("Pick the \(design) tile design", screen: "Heart-rate tile sheet") { card.tap(); usleep(500_000) }
        }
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
    }

    private struct Reading { let time: Double; let bpm: Double }

    private func reading() throws -> Reading {
        let bpmElement = any("studioDebug.previewBPM")
        let has = expectation(for: NSPredicate(format: "label != 'none'"), evaluatedWith: bpmElement)
        wait(for: [has], timeout: 10)
        var time = try XCTUnwrap(Double(debug("playhead")))
        var bpm = try XCTUnwrap(Double(bpmElement.label))
        for _ in 0 ..< 5 {
            let timeAfter = try XCTUnwrap(Double(debug("playhead")))
            if timeAfter == time { break }
            time = timeAfter
            bpm = try XCTUnwrap(Double(bpmElement.label))
        }
        return Reading(time: time, bpm: bpm)
    }

    // MARK: Getting there

    private func debug(_ name: String) -> String { any("studioDebug.\(name)").label }

    private func waitForLabel(_ element: XCUIElement, prefix: String, timeout: TimeInterval) {
        let e = expectation(for: NSPredicate(format: "label BEGINSWITH %@ OR label BEGINSWITH 'failed'", prefix),
                            evaluatedWith: element)
        wait(for: [e], timeout: timeout)
    }


    private func openStudio(offset: Int) throws {
        let thumb = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == 'mediaThumb' AND label == %@", "Video at +\(offset)s")).firstMatch
        for _ in 0 ..< 8 where !(thumb.exists && thumb.isHittable) {
            guard guardFront(before: "scroll to the clip") else { return }
            app.swipeUp()
        }
        XCTAssertTrue(thumb.waitForExistence(timeout: 5), "the clip at +\(offset)s is in the session")
        step("Tap the clip at +\(offset)s (Edit this clip)", screen: "Studio editor") {
            thumb.tap()
            XCTAssertTrue(app.buttons["studioClose"].waitForExistence(timeout: 10), "the clip opens in the Studio")
            waitFor("studioDebug.phase", "ready", timeout: 60)
        }
    }

    private func closeStudio() {
        step("Tap Close (×)", screen: "Session detail") {
            app.buttons["studioClose"].tap()
            let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.buttons["studioClose"])
            wait(for: [gone], timeout: 10)
        }
    }

    private func closeShareSheet() {
        let sheet = app.otherElements["ActivityListView"]
        _ = sheet.waitForExistence(timeout: 8)
        step("Close the share sheet", screen: "Studio editor") {
            for name in ["Close", "header.closeButton"] where app.buttons[name].exists {
                app.buttons[name].tap()
                return
            }
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            from.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
        }
    }

    // MARK: The app's read-outs

    private struct ClipSummary: Decodable, CustomStringConvertible {
        let localIdentifier: String
        let visible: Bool
        let trimStart: Double
        let trimEnd: Double?
        let speed: Double
        let sourceSeconds: Double
        let rowBaked: Bool?
        let rowHasMap: Bool?
        let rowOffsetSec: Double?
        var description: String {
            "clip(trim \(trimStart)–\(trimEnd.map { "\($0)" } ?? "end"), source \(sourceSeconds) s, "
                + "baked \(rowBaked.map { "\($0)" } ?? "-"), map \(rowHasMap.map { "\($0)" } ?? "-"), "
                + "offset \(rowOffsetSec.map { "\($0)" } ?? "-"))"
        }
    }

    private func clips() throws -> [ClipSummary] {
        try JSONDecoder().decode([ClipSummary].self, from: Data(debug("clips").utf8))
    }

    private func visibleClip() throws -> ClipSummary? { try clips().first { $0.visible } }

    private func clip(_ localIdentifier: String?) throws -> ClipSummary? {
        try clips().first { $0.localIdentifier == localIdentifier }
    }

    private struct PlacedHR: Decodable {
        let startSec: Double
        let durationSec: Double
        let samples: [[Double]]
        let hasTile: Bool
    }
    private struct Probe: Decodable, CustomStringConvertible {
        let localIdentifier: String
        let hasEditedRendition: Bool?
        let currentDuration: Double?
        var description: String { "probe(edited \(String(describing: hasEditedRendition)), \(String(describing: currentDuration)) s)" }
    }
    private struct Check: Decodable, CustomStringConvertible {
        let rows: Int
        let answered: Bool
        let reverted: Int
        let seconds: Double
        var description: String { "check(rows \(rows), answered \(answered), reverted \(reverted), \(seconds) s)" }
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

    private func bpm(in samples: [[Double]], at t: Double) throws -> Double {
        let after = try XCTUnwrap(samples.firstIndex { $0[0] >= t })
        guard after > 0 else { return samples[0][1] }
        let a = samples[after - 1], b = samples[after]
        return a[1] + (b[1] - a[1]) * (t - a[0]) / (b[0] - a[0])
    }
}
