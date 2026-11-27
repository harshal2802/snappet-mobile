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
/// 3. reverts `save` the way Photos' "Revert to Original" does, then saves again: the app notices
///    the revert (a stop message, or the clip back at full length before the save) and the second
///    save reads from its new trim;
/// 4. "Replace original" on `replace` (answers iOS's delete prompt): reopened, the clip is still
///    baked and points at the new asset;
/// 5. starts an export at 4K and cancels it: the editor is unlocked;
/// 6. drags from the clip strip and from the ruler: the playhead moves and settles.
///
/// At the end (also after a failure) the app is launched with `-uiTestStudioDeviceCleanup`,
/// which deletes every asset the seed recorded (one iOS prompt; Recently Deleted). No other asset
/// is touched. Every action leaves a screenshot (`DeviceStepTestCase`). Opt-in, device only:
///
///     TEST_RUNNER_SNAPPET_DEVICE_STUDIO=1 xcodebuild test-without-building … \
///       -destination 'id=<udid>' -only-testing:SnappetUITests/StudioPhotosDeviceUITests
final class StudioPhotosDeviceUITests: DeviceStepTestCase {
    var app: XCUIApplication!
    private var springboard: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.springboard") }

    private let sessionName = "Studio Device Check"
    private func ramp(_ seconds: Double) -> Double { 60 + seconds / 2 }
    /// Half a second of the ramp (prompt 306).
    private let bpmTolerance = 0.25

    private var seededIDs: [String: String] = [:]
    private var launchedOnTestStore = false

    override func setUpWithError() throws {
        try super.setUpWithError()
        #if targetEnvironment(simulator)
        throw XCTSkip("writes test videos into Photos — device only")
        #else
        guard ProcessInfo.processInfo.environment["SNAPPET_DEVICE_STUDIO"] == "1" else {
            throw XCTSkip("opt-in: set TEST_RUNNER_SNAPPET_DEVICE_STUDIO=1; writes three test videos into Photos and deletes them after")
        }
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += ["-uiTestSeedStudioDevicePhotos"]
        app.launchOnTestStore()
        launchedOnTestStore = true
        launched(screen: "Home")
        let seed = any("studioDevice.seed")
        XCTAssertTrue(seed.waitForExistence(timeout: 10))
        let done = expectation(for: NSPredicate(format: "label == 'ready' OR label BEGINSWITH 'failed'"),
                               evaluatedWith: seed)
        wait(for: [done], timeout: 120)
        observed("Wait: the seed wrote 3 test videos into Photos (\(seed.label))", screen: "Home")
        XCTAssertEqual(seed.label, "ready", "the seed wrote its videos into Photos")
        seededIDs = Dictionary(uniqueKeysWithValues: (seed.value as? String ?? "").split(separator: ";").compactMap { pair in
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            return parts.count == 2 ? (parts[0], parts[1]) : nil
        })
        XCTAssertEqual(seededIDs.count, 3, "three test-owned assets: \(seededIDs)")
        print("STUDIO-DEVICE seeded \(seededIDs)")
        #endif
    }

    /// The end shot first (`DeviceStepTestCase`), then the clean-up launch, also after a failure.
    override func tearDownWithError() throws {
        try super.tearDownWithError()
        if launchedOnTestStore { deleteTestAssets() }
    }

    // MARK: The test

    func testPhotosRoundTripsOnTestOwnedClips() throws {
        try openSession()

        // 1. An edit on the sibling clip that the other clip's save must not touch.
        try openStudio(offset: 120)
        trimStart(points: 150)
        let siblingTrim = try XCTUnwrap(visibleClip()).trimStart
        XCTAssertEqual(siblingTrim, 3, accuracy: 0.6, "the sibling's start trim")
        print("STUDIO-DEVICE sibling trimStart \(siblingTrim)")
        closeStudio()

        // 2. Save to original after a ~10 s start trim.
        try openStudio(offset: 60)
        trimStart(points: 200); trimStart(points: 200); trimStart(points: 100)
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

        // 3. "Revert to Original", then save again.
        let revert = any("studioDebug.revertInPhotos")
        XCTAssertTrue(revert.waitForExistence(timeout: 5))
        step("Tap the debug \"Revert to Original\" (Photos' own revert, test asset only)", screen: "Photos permission alert") {
            revert.tap()
            _ = springboard.alerts.firstMatch.waitForExistence(timeout: 15)
        }
        answerPhotos(["Modify", "Revert", "Allow"], within: 30)
        waitForLabel(revert, prefix: "reverted", timeout: 30)
        XCTAssertEqual(revert.label, "reverted 1", "Photos reverted the test's asset")
        sleep(2)   // the return check (didBecomeActive after the system prompt), if it runs
        save = try XCTUnwrap(visibleClip())
        print("STUDIO-DEVICE after revert, before saving: \(save), total \(debug("total"))")
        observed("Wait: reverted; clip now \(save), total \(debug("total")) s", screen: "Studio editor")
        let restoredOnReturn = save.rowBaked == false
        trimStart(points: 250)
        let trim2 = try XCTUnwrap(visibleClip()).trimStart
        openExportMenu()
        step("Tap \"Save to original\" (after the revert)", screen: "Studio editor — checking") {
            app.buttons["studioBakeRevertible"].tap()
        }
        // Either the save stops with the message (the return check had not run), or the clip was
        // back at full length before the tap and the save goes ahead.
        var stoppedWith: String?
        let deadline = Date().addingTimeInterval(90)
        var saved = false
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
        print("STUDIO-DEVICE revert: restoredOnReturn=\(restoredOnReturn) stoppedWith=\(stoppedWith ?? "nil") saved=\(saved)")
        XCTAssertTrue(stoppedWith != nil || restoredOnReturn,
                      "a reverted clip is never saved on its stale trim without the app noticing")
        if stoppedWith != nil {
            XCTAssertFalse(saved, "nothing is saved on the first tap")
            waitFor("studioDebug.phase", "ready", timeout: 30)
            save = try XCTUnwrap(visibleClip())
            print("STUDIO-DEVICE after the stop message: \(save), total \(debug("total"))")
            XCTAssertNotEqual(save.rowBaked, true, "the stop message clears the baked flag")
            XCTAssertEqual(try XCTUnwrap(Double(debug("total"))), 40, accuracy: 0.3, "the clip has its full length")
            // The second save works.
            trimStart(points: 250)
            let trim3 = try XCTUnwrap(visibleClip()).trimStart
            try saveToOriginal()
            try assertTileStarts(atCapture: 60 + trim3)
        } else {
            XCTAssertTrue(saved, "the save on the restored clip goes ahead")
            try assertTileStarts(atCapture: 60 + trim2)
        }
        closeStudio()

        // 4. Replace original.
        try openStudio(offset: 200)
        trimStart(points: 100)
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

        // 5. Export progress and Cancel, on the sibling (never baked).
        try openStudio(offset: 120)
        let fourK = app.buttons["4K"]
        step("Tap the quality menu", screen: "Quality menu", until: fourK) { app.buttons["studioQuality"].tap() }
        step("Pick 4K", screen: "Studio editor") { fourK.tap() }
        openExportMenu()
        let progress = any("studioExportProgress")
        step("Tap \"Export as new video\" (4K)", screen: "Studio editor — exporting", until: progress, timeout: 20) {
            app.buttons["studioExportNew"].tap()
        }
        let cancel = app.buttons["studioExportCancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 3))
        step("Tap Cancel on the export's progress", screen: "Studio editor") {
            cancel.tap()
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
            XCTAssertEqual(moved - start, 3, accuracy: 0.6, "a 150-point drag from the \(name) moves the playhead 3 s")
        }
        closeStudio()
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
    private func trimStart(points: CGFloat) {
        let handle = app.descendants(matching: .any).matching(identifier: "timelineTrimLeading").firstMatch
        XCTAssertTrue(handle.waitForExistence(timeout: 8), "the selected clip shows its trim handles")
        let from = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        step("Drag the start trim handle \(Int(points)) points right", screen: "Studio editor") {
            from.press(forDuration: 0.15, thenDragTo: from.withOffset(CGVector(dx: points, dy: 0)),
                       withVelocity: .slow, thenHoldForDuration: 0.2)
            usleep(600_000)
        }
    }

    private func seekToStart() {
        for _ in 0 ..< 6 {
            guard let t = Double(debug("playhead")), t > 0.001 else { return }
            step("Drag the timeline back to the start", screen: "Studio editor") {
                scrubForward(points: -min(380, CGFloat(t) * 50 + 20))
            }
        }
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

    private func addHeartRateTile() {
        let bar = app.scrollViews["studioActionBar"]
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        let tool = app.buttons["studioHRTool"]
        step("Swipe the action bar to the HR tool", screen: "Studio editor", until: tool, timeout: 5) {
            for _ in 0 ..< 3 { bar.swipeLeft() }
        }
        let enable = app.switches["hrTileEnable"]
        step("Tap the HR tool", screen: "Heart-rate tile sheet", until: enable, timeout: 5) { tool.tap() }
        if enable.value as? String == "0" {
            step("Switch the heart-rate tile on", screen: "Heart-rate tile sheet") {
                enable.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
            }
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

    // MARK: Photos' own prompts

    /// Taps the first of `labels` on a system (springboard) alert, if one is up. True when tapped.
    @discardableResult
    private func tapPhotosButton(_ labels: [String]) -> Bool {
        let alert = springboard.alerts.firstMatch
        guard alert.exists else { return false }
        print("STUDIO-DEVICE system alert: \(alert.label) buttons: \(alert.buttons.allElementsBoundByIndex.map { $0.label })")
        for label in labels where alert.buttons[label].exists {
            step("Answer iOS \"\(alert.label)\": \(label)", screen: "Studio editor") {
                alert.buttons[label].tap()
                usleep(800_000)
            }
            return true
        }
        return false
    }

    private func answerPhotos(_ labels: [String], within seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if tapPhotosButton(labels) { return }
            usleep(500_000)
        }
        XCTFail("iOS never asked (\(labels))")
    }

    /// The clean-up launch: deletes the assets the seed recorded, answering iOS's one prompt.
    private func deleteTestAssets() {
        let cleaner = XCUIApplication()
        cleaner.launchArguments = ["-uiTestSeedStudioDevicePhotos", "-uiTestStudioDeviceCleanup"]
        guard cleaner.launchCheckingTestStore() == nil else {
            XCTFail("clean-up launch not on the test store; the test videos are still in Photos")
            return
        }
        observed("Clean-up: launch with -uiTestStudioDeviceCleanup", screen: "Home")
        let seed = cleaner.descendants(matching: .any).matching(identifier: "studioDevice.seed").firstMatch
        let deadline = Date().addingTimeInterval(90)
        while Date() < deadline {
            if seed.exists, seed.label.hasPrefix("cleaned") || seed.label.hasPrefix("failed") { break }
            tapPhotosButton(["Delete"])
            usleep(500_000)
        }
        let result = seed.exists ? seed.label : "no marker"
        print("STUDIO-DEVICE clean-up: \(result)")
        observed("Clean-up: \(result)", screen: "Home")
        XCTAssertTrue(result.hasPrefix("cleaned"), "the test videos were deleted: \(result)")
        cleaner.terminate()
    }

    // MARK: Getting there

    private func any(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func debug(_ name: String) -> String { any("studioDebug.\(name)").label }

    private func waitFor(_ id: String, _ label: String, timeout: TimeInterval) {
        let e = expectation(for: NSPredicate(format: "label == %@", label), evaluatedWith: any(id))
        wait(for: [e], timeout: timeout)
    }

    private func waitForLabel(_ element: XCUIElement, prefix: String, timeout: TimeInterval) {
        let e = expectation(for: NSPredicate(format: "label BEGINSWITH %@ OR label BEGINSWITH 'failed'", prefix),
                            evaluatedWith: element)
        wait(for: [e], timeout: timeout)
    }

    /// App Library → Gym Tracker → History → the seeded session (the oldest, at the bottom).
    private func openSession() throws {
        XCTAssertTrue(app.tabBars.buttons["Apps"].waitForExistence(timeout: 10))
        let card = app.buttons["moduleCard.workout-log"]
        step("Tap the Apps tab", screen: "App Library", until: card, timeout: 8) { app.tabBars.buttons["Apps"].tap() }
        let history = app.segmentedControls.buttons["History"]
        step("Tap Gym Tracker", screen: "Gym Tracker", until: history, timeout: 8) { card.tap() }
        let row = app.staticTexts[sessionName]
        step("Tap History, scroll to the seeded session", screen: "Gym Tracker — History") {
            history.tap()
            for _ in 0 ..< 15 where !(row.exists && row.isHittable) { app.swipeUp() }
        }
        XCTAssertTrue(row.waitForExistence(timeout: 8), "the seeded session is in History")
        step("Tap \"\(sessionName)\"", screen: "Session detail") { row.tap() }
    }

    private func openStudio(offset: Int) throws {
        let thumb = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == 'mediaThumb' AND label == %@", "Video at +\(offset)s")).firstMatch
        for _ in 0 ..< 8 where !(thumb.exists && thumb.isHittable) { app.swipeUp() }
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
