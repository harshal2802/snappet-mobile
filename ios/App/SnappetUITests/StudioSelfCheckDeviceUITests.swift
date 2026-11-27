import XCTest

/// Prompt 319: the Studio render check (prompt 304) and the overlay reference capture, on a real
/// iPhone. Unlike `StudioSelfCheckUITests` (the simulator, timed export off) the check runs WITH the
/// 20 s timed export, twice in one launch (the second run must not be slower or use more memory).
/// Each finished run leaves its report, and the frames of every failing check, in the app's
/// temporary folder (`tmp/studio-self-check/`), to be pulled with
/// `xcrun devicectl device copy from … --domain-type appDataContainer --domain-identifier com.snappet.app --source tmp/studio-self-check`.
/// The capture leaves its files in `tmp/studio-overlay-reference/`. Nothing is read from or
/// written to Photos. Opt-in, device only (a run takes several minutes):
///
///     TEST_RUNNER_SNAPPET_DEVICE_STUDIO=1 xcodebuild test-without-building … \
///       -destination 'id=<udid>' -only-testing:SnappetUITests/StudioSelfCheckDeviceUITests
final class StudioSelfCheckDeviceUITests: XCTestCase {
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
        app.tabBars.buttons["Home"].tap()
        let hatch = app.buttons["buddy.hatch"]
        XCTAssertTrue(hatch.waitForExistence(timeout: 8))
        hatch.tap()
        XCTAssertTrue(app.buttons["buddy.open"].waitForExistence(timeout: 10))
        let settings = app.buttons["home.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        settings.tap()
        let entry = app.buttons["settings.studioSelfCheck"]
        XCTAssertTrue(entry.waitForExistence(timeout: 6))
        entry.tap()
        XCTAssertTrue(app.buttons["studioSelfCheck.run"].waitForExistence(timeout: 6))
        #endif
    }

    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    private func snap(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name; a.lifetime = .keepAlways; add(a)
    }

    /// Two runs with the timed export. Asserts only that each run finished and timed its export;
    /// the verdict per scene is read from the pulled reports (the device limits are not tightened
    /// yet, prompt 304 "Owed on device" 1).
    func testCheckTwiceWithTheTimedExport() throws {
        let run = app.buttons["studioSelfCheck.run"]
        let status = any("studioSelfCheck.status")
        XCTAssertEqual(app.switches["studioSelfCheck.timedToggle"].value as? String, "1", "the timed export is on")
        for index in 1 ... 2 {
            for _ in 0 ..< 4 where !run.isHittable { app.swipeDown(velocity: .slow) }
            run.tap()
            let started = expectation(for: NSPredicate(format: "value == 'running'"), evaluatedWith: status)
            wait(for: [started], timeout: 20)
            let finished = expectation(for: NSPredicate(format: "value == 'pass' OR value == 'fail'"), evaluatedWith: status)
            wait(for: [finished], timeout: 900)
            let words = any("studioSelfCheck.results").value as? String ?? ""
            let timing = any("studioSelfCheck.timing")
            print("STUDIO-SELFCHECK run \(index): \(status.value as? String ?? "?") — \(status.label)")
            print("STUDIO-SELFCHECK run \(index) scenes: \(words)")
            print("STUDIO-SELFCHECK run \(index) timing: \(timing.label)")
            snap("run-\(index)")
            XCTAssertFalse(timing.label.contains("Not run yet") || timing.label.contains("Failed"),
                           "run \(index) timed its export: \(timing.label)")
        }
    }

    /// The overlay reference (prompt 304 1a): renders through today's export and saves 12 files.
    func testCaptureOverlayReference() throws {
        let capture = app.buttons["studioSelfCheck.captureReference"]
        for _ in 0 ..< 8 where !capture.isHittable { app.swipeUp() }
        XCTAssertTrue(capture.waitForExistence(timeout: 4))
        let captureStatus = any("studioSelfCheck.captureStatus")
        capture.tap()
        let captured = expectation(for: NSPredicate(format: "value BEGINSWITH 'saved' OR value BEGINSWITH 'failed'"),
                                   evaluatedWith: captureStatus)
        wait(for: [captured], timeout: 600)
        print("STUDIO-SELFCHECK capture: \(captureStatus.value as? String ?? "?") — \(captureStatus.label)")
        XCTAssertEqual(captureStatus.value as? String, "saved 12", captureStatus.label)
        XCTAssertTrue(captureStatus.label.contains("12 files saved"), captureStatus.label)
        XCTAssertFalse(captureStatus.label.contains("not a reference"), "a phone's capture is the reference")
        snap("overlay-reference")
    }
}
