import XCTest

/// Prompt 319: the Studio render check (prompt 304) and the overlay reference capture, on a real
/// iPhone. Unlike `StudioSelfCheckUITests` (the simulator, timed export off) the check runs WITH the
/// 20 s timed export, twice in one launch (the second run must not be slower or use more memory).
/// Each finished run leaves its report, and the frames of every failing check, in the app's
/// temporary folder (`tmp/studio-self-check/`), to be pulled with
/// `xcrun devicectl device copy from … --domain-type appDataContainer --domain-identifier com.snappet.app --source tmp/studio-self-check`.
/// The capture leaves its files in `tmp/studio-overlay-reference/`. Nothing is read from or
/// written to Photos. Every action leaves a screenshot (`DeviceStepTestCase`). Opt-in, device only
/// (a run takes several minutes):
///
///     TEST_RUNNER_SNAPPET_DEVICE_STUDIO=1 xcodebuild test-without-building -scheme SnappetDevice … \
///       -destination 'id=<udid>' -only-testing:SnappetUITests/StudioSelfCheckDeviceUITests
final class StudioSelfCheckDeviceUITests: DeviceStepTestCase {
    var app: XCUIApplication!

    override func setUpWithError() throws {
        try super.setUpWithError()
        #if targetEnvironment(simulator)
        throw XCTSkip("the device numbers and the overlay reference come from a phone; StudioSelfCheckUITests covers the simulator")
        #else
        guard ProcessInfo.processInfo.environment["SNAPPET_DEVICE_STUDIO"] == "1" else {
            throw XCTSkip("opt-in: set TEST_RUNNER_SNAPPET_DEVICE_STUDIO=1 (several minutes on the phone)")
        }
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += ["-uiTestSeedRoutineHistory"]
        app.launchOnTestStore()
        stepApp = app   // every step checks Snappet is in front before it acts (prompt 319)
        launched(screen: "Home")
        let hatch = app.buttons["buddy.hatch"]
        step("Tap the Home tab", screen: "Home", until: hatch, timeout: 8) { app.tabBars.buttons["Home"].tap() }
        step("Hatch the buddy", screen: "Home", until: app.buttons["buddy.open"], timeout: 10) { hatch.tap() }
        let settings = app.buttons["home.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        let entry = app.buttons["settings.studioSelfCheck"]
        step("Tap Settings", screen: "Settings", until: entry, timeout: 6) { settings.tap() }
        step("Tap Studio render check", screen: "Studio render check",
             until: app.buttons["studioSelfCheck.run"], timeout: 6) { entry.tap() }
        #endif
    }

    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    /// Two runs with the timed export. Asserts only that each run finished and timed its export;
    /// the verdict per scene is read from the pulled reports (the device limits are not tightened
    /// yet, prompt 304 "Owed on device" 1).
    func testCheckTwiceWithTheTimedExport() throws {
        let run = app.buttons["studioSelfCheck.run"]
        let status = any("studioSelfCheck.status")
        XCTAssertEqual(app.switches["studioSelfCheck.timedToggle"].value as? String, "1", "the timed export is on")
        for index in 1 ... 2 {
            // Back to the top (stops as soon as Run is on screen: a swipe down at the top closes Settings).
            for _ in 0 ..< 12 where !(run.exists && run.isHittable) {
                guard guardFront(before: "scroll to Run the check") else { return }
                app.swipeDown(velocity: .slow)
            }
            step("Tap \"Run the check\" (run \(index), with the 20 s export)", screen: "Studio render check — running") {
                run.tap()
                let started = expectation(for: NSPredicate(format: "value == 'running'"), evaluatedWith: status)
                wait(for: [started], timeout: 20)
            }
            let finished = expectation(for: NSPredicate(format: "value == 'pass' OR value == 'fail'"), evaluatedWith: status)
            wait(for: [finished], timeout: 900)
            let words = any("studioSelfCheck.results").value as? String ?? ""
            // Read the verdict now: the list is lazy, and its top row is gone once scrolled past.
            let verdict = status.value as? String ?? "?", summary = status.label
            let timing = any("studioSelfCheck.timing")
            step("Scroll to the timed export", screen: "Studio render check") {
                for _ in 0 ..< 10 where !(timing.exists && timing.isHittable) { app.swipeUp() }
            }
            print("STUDIO-SELFCHECK run \(index): \(verdict) — \(summary)")
            print("STUDIO-SELFCHECK run \(index) scenes: \(words)")
            print("STUDIO-SELFCHECK run \(index) timing: \(timing.label)")
            observed("Wait: run \(index) \(verdict) — \(timing.label)", screen: "Studio render check")
            XCTAssertFalse(timing.label.contains("Not run yet") || timing.label.contains("Failed"),
                           "run \(index) timed its export: \(timing.label)")
        }
    }

    /// The overlay reference (prompt 304 1a): renders through today's export and saves 12 files.
    func testCaptureOverlayReference() throws {
        let capture = app.buttons["studioSelfCheck.captureReference"]
        step("Scroll to Capture overlay reference", screen: "Studio render check") {
            for _ in 0 ..< 8 where !capture.isHittable { app.swipeUp() }
        }
        XCTAssertTrue(capture.waitForExistence(timeout: 4))
        let captureStatus = any("studioSelfCheck.captureStatus")
        step("Tap Capture overlay reference", screen: "Studio render check") {
            capture.tap()
            let captured = expectation(for: NSPredicate(format: "value BEGINSWITH 'saved' OR value BEGINSWITH 'failed'"),
                                       evaluatedWith: captureStatus)
            wait(for: [captured], timeout: 600)
        }
        print("STUDIO-SELFCHECK capture: \(captureStatus.value as? String ?? "?") — \(captureStatus.label)")
        XCTAssertEqual(captureStatus.value as? String, "saved 12", captureStatus.label)
        XCTAssertTrue(captureStatus.label.contains("12 files saved"), captureStatus.label)
        XCTAssertFalse(captureStatus.label.contains("not a reference"), "a phone's capture is the reference")
    }
}
