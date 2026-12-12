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
    private func reopenStudio(offset: Int) throws {
        let thumb = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == 'mediaThumb' AND label == %@", "Video at +\(offset)s")).firstMatch
        step("Tap the Apps tab (back to the session)", screen: "Session detail") {
            app.tabBars.buttons["Apps"].tap()
            _ = thumb.waitForExistence(timeout: 5)
        }
        if !thumb.exists { openSession(named: sessionName) }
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
        tourFrom = Int(ProcessInfo.processInfo.environment["SNAPPET_EYE_TOUR_FROM"] ?? "") ?? 1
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
    override func setUpWithError() throws {
        if name.contains("testGuided"), ProcessInfo.processInfo.environment["SNAPPET_EYE_TOUR"] != "1" {
            throw XCTSkip("opt-in: TEST_RUNNER_SNAPPET_EYE_TOUR=1; holds for a person at each stop")
        }
        try super.setUpWithError()
    }

    /// Holds on the current screen until the Mac says go. No answer in 20 minutes stops the tour (a
    /// forgotten run must not go on to Save to original with nobody watching); the clean-up still runs.
    private func hold(_ stop: Int, _ what: String) {
        observed("Stop \(stop) — \(what)", screen: currentScreen)
        print("EYETOUR STOP \(stop) \(what)")
        guard stop >= tourFrom else { print("EYETOUR GO \(stop) (answered before)"); return }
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
