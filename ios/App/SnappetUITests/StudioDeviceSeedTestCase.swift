import XCTest

/// The launch, the system prompts and the clean-up shared by the device tests that put test videos
/// into Photos (prompt 319): `StudioPhotosDeviceUITests` and `ReelHRDeviceUITests`.
///
/// `setUpWithError` skips on the simulator and without `TEST_RUNNER_SNAPPET_DEVICE_STUDIO=1`, launches
/// with `-uiTestSeedStudioDevicePhotos` plus `extraArguments`, waits until the seed has written its
/// videos, and reads their identifiers (`seededIDs`). (Prompt 336: a test may launch without the Photos
/// seed, `argumentsWithoutThePhotosSeed`, and a guided tour may be run dry on the simulator,
/// `simulatorDryRunArguments`.) `tearDownWithError` takes the end screenshot
/// (`DeviceStepTestCase`) and then deletes the videos: in the same launch through the seed's delete
/// button (prompt 320's owned-asset rule allows exactly those), or, if that cannot be reached, with
/// the fallback clean-up launch (only assets in the seed's record that the seed provably made: its
/// 2001 date, made in the last day, or the seed's own code photo). Prompt 338: when the delete button
/// reports that the record still names assets of an EARLIER run, the clean-up launch runs as well. The
/// person's settings are put back at the end of the bundle by prompt 320's `PrefsRestoreAtEnd`.
class StudioDeviceSeedTestCase: DeviceStepTestCase {
    var app: XCUIApplication!
    var springboard: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.springboard") }
    /// `key=localIdentifier` pairs the seed reported (`save`/`sibling`/`replace`, or `<day>@<offset>`).
    var seededIDs: [String: String] = [:]
    private var launchedOnTestStore = false

    /// Arguments added to the seed argument (e.g. `-uiTestStudioDeviceReels`).
    var extraArguments: [String] { [] }
    var expectedAssetCount: Int { 3 }
    /// Assets the seed may add on top of `expectedAssetCount` (prompt 336: the tour's code photo, which
    /// the seed leaves out when it cannot be made).
    var optionalAssetCount: Int { 0 }

    /// Prompt 336: a test of this class that needs no test videos (the tour's camera scans) gives its
    /// whole launch arguments here, which must put the app on the test store. Nothing is written into
    /// Photos and nothing is deleted after. `nil`: the Photos seed.
    var argumentsWithoutThePhotosSeed: [String]? { nil }

    /// Prompt 336: with `TEST_RUNNER_SNAPPET_EYE_TOUR_DRY=1` a tour's driving code runs on the simulator,
    /// on these launch arguments (a simulator seed in place of the Photos seed), with no person and no
    /// holds. `nil`: the test is device only.
    var simulatorDryRunArguments: [String]? { nil }
    /// True in a simulator dry run: no Photos seed, no holds, no camera.
    private(set) var isDryRun = false

    override func setUpWithError() throws {
        try super.setUpWithError()
        #if targetEnvironment(simulator)
        guard ProcessInfo.processInfo.environment["SNAPPET_EYE_TOUR_DRY"] == "1",
              let arguments = simulatorDryRunArguments else {
            throw XCTSkip("writes test videos into Photos — device only")
        }
        isDryRun = true
        launchWithoutThePhotosSeed(arguments)
        #else
        guard ProcessInfo.processInfo.environment["SNAPPET_DEVICE_STUDIO"] == "1" else {
            throw XCTSkip("opt-in: set TEST_RUNNER_SNAPPET_DEVICE_STUDIO=1; writes test videos into Photos and deletes them after")
        }
        if let arguments = argumentsWithoutThePhotosSeed {
            launchWithoutThePhotosSeed(arguments)
            return
        }
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += ["-uiTestSeedStudioDevicePhotos"] + extraArguments
        app.launchOnTestStore()
        stepApp = app   // every step checks Snappet is in front before it acts (prompt 319)
        launchedOnTestStore = true
        launched(screen: "Home")
        let seed = any("studioDevice.seed")
        XCTAssertTrue(seed.waitForExistence(timeout: 10))
        let done = expectation(for: NSPredicate(format: "label == 'ready' OR label BEGINSWITH 'failed'"),
                               evaluatedWith: seed)
        wait(for: [done], timeout: 180)
        observed("Wait: the seed wrote its test videos into Photos (\(seed.label))", screen: "Home")
        XCTAssertEqual(seed.label, "ready", "the seed wrote its videos into Photos")
        seededIDs = Dictionary(uniqueKeysWithValues: (seed.value as? String ?? "").split(separator: ";").compactMap { pair in
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            return parts.count == 2 ? (parts[0], parts[1]) : nil
        })
        XCTAssertTrue((expectedAssetCount ... expectedAssetCount + optionalAssetCount).contains(seededIDs.count),
                      "the test-owned assets: \(seededIDs)")
        print("STUDIO-DEVICE seeded \(seededIDs)")
        #endif
    }

    /// A launch on the test store that writes nothing into Photos (`launchOnTestStore` still refuses a
    /// launch that is not isolated from the person's data). The clean-up has nothing to delete.
    private func launchWithoutThePhotosSeed(_ arguments: [String]) {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += arguments
        app.launchOnTestStore()
        stepApp = app
        launched(screen: "Home")
    }

    /// The end shot first, then the clean-up, also after a failure.
    override func tearDownWithError() throws {
        try super.tearDownWithError()
        if launchedOnTestStore { deleteTestAssets() }
    }

    func any(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    // MARK: Photos' own prompts

    /// Taps the first of `labels` on a system (springboard) alert, if one is up. True when tapped.
    @discardableResult
    func tapPhotosButton(_ labels: [String]) -> Bool {
        // Only Snappet's own Photos prompt is answered; any other alert stops the test (prompt 319).
        guard let (button, title) = systemAlertButton(labels) else { return false }
        let label = button.label
        print("STUDIO-DEVICE system alert: \(title), answered \(label)")
        step("Answer iOS \"\(title)\" — \(label)",
             screen: currentScreen == "Photos permission alert" ? "Studio editor" : currentScreen) {
            button.tap()
            usleep(800_000)
        }
        return true
    }

    func answerPhotos(_ labels: [String], within seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if tapPhotosButton(labels) { return }
            usleep(500_000)
        }
        XCTFail("iOS never asked (\(labels))")
    }

    // MARK: Clean-up

    func deleteTestAssets() {
        // The clean-up must run to its end whatever failed before it: a failure in here must not stop it.
        continueAfterFailure = true
        switch deleteInThisLaunch() {
        case .cleaned: return
        case .cleanedButAnEarlierRunIsRecorded:
            // This launch may delete only what it made (prompt 320). What an earlier run left is in the
            // seed's record; the clean-up launch deletes what of it the seed provably made (prompt 338).
            print("STUDIO-DEVICE an earlier run's test assets are still recorded: running the clean-up launch too")
            deleteInACleanUpLaunch()
        case .notCleaned:
            deleteInACleanUpLaunch()
        }
    }

    private enum SameLaunchCleanUp { case cleaned, cleanedButAnEarlierRunIsRecorded, notCleaned }

    /// The seed's status word, read from whichever delete button (or the marker) exists; "" when none does.
    /// Never fails: an element that is gone (behind iOS's own prompt) is read as "".
    private func statusWord(_ query: XCUIElementQuery) -> String {
        let element = query.firstMatch
        return element.exists ? element.label : ""
    }

    private func deleteInThisLaunch() -> SameLaunchCleanUp {
        guard app.state == .runningForeground else { return .notCleaned }
        // An alert of the app's own may be up after a failure; close it with its last button.
        for _ in 0 ..< 3 where app.alerts.firstMatch.exists {
            let alert = app.alerts.firstMatch
            alert.buttons.element(boundBy: max(0, alert.buttons.count - 1)).tap()
            usleep(500_000)
        }
        let buttons = app.descendants(matching: .any).matching(identifier: "studioDevice.deleteTestAssets")
        guard let button = buttons.allElementsBoundByIndex.first(where: { $0.exists && $0.isHittable }),
              guardFront(before: "tap the test's delete button") else { return .notCleaned }
        button.tap()
        let deadline = Date().addingTimeInterval(60)
        var result = ""
        while Date() < deadline {
            tapPhotosButton(["Delete"])
            result = statusWord(buttons)   // the button's label is the seed's status word
            if result.hasPrefix("cleaned") || result.hasPrefix("failed") { break }
            usleep(500_000)
        }
        print("STUDIO-DEVICE clean-up in the test's launch: \(result.isEmpty ? "no answer" : result)")
        observed("Clean-up — \(result.isEmpty ? "no answer" : result)", screen: currentScreen)
        guard result.hasPrefix("cleaned") else { return .notCleaned }
        return DeviceTourRules.namesAnEarlierRun(result) ? .cleanedButAnEarlierRunIsRecorded : .cleaned
    }

    /// The clean-up launch (the fallback, and after a run that left assets behind): the app deletes the
    /// assets in the seed's record that the seed provably made (`StudioDevicePhotosSeed.mayDeleteLeftover`:
    /// the seed's 2001 date, made in the last day, or the seed's own code photo) and names any other.
    private func deleteInACleanUpLaunch() {
        let cleaner = XCUIApplication()
        cleaner.launchArguments = ["-uiTestSeedStudioDevicePhotos", "-uiTestStudioDeviceCleanup"]
        guard cleaner.launchCheckingTestStore() == nil else {
            XCTFail("clean-up launch not on the test store; the test videos are still in Photos")
            return
        }
        observed("Clean-up: launch with -uiTestStudioDeviceCleanup", screen: "Home")
        let marker = cleaner.descendants(matching: .any).matching(identifier: "studioDevice.seed")
        let deadline = Date().addingTimeInterval(90)
        var result = ""
        while Date() < deadline {
            tapPhotosButton(["Delete"])
            result = statusWord(marker)
            if result.hasPrefix("cleaned") || result.hasPrefix("failed") { break }
            usleep(500_000)
        }
        if result.isEmpty { result = "no marker" }
        print("STUDIO-DEVICE clean-up launch: \(result)")
        observed("Clean-up: \(result)", screen: "Home")
        XCTAssertTrue(result.hasPrefix("cleaned"), "the test videos were deleted: \(result)")
        cleaner.terminate()
    }

    // MARK: Small helpers

    func waitFor(_ id: String, _ label: String, timeout: TimeInterval) {
        let e = expectation(for: NSPredicate(format: "label == %@", label), evaluatedWith: any(id))
        wait(for: [e], timeout: timeout)
    }

    /// App Library → Gym Tracker → History → a session by name (the 2001 sessions are the oldest).
    func openSession(named name: String) {
        XCTAssertTrue(app.tabBars.buttons["Apps"].waitForExistence(timeout: 10))
        let card = app.buttons["moduleCard.workout-log"]
        step("Tap the Apps tab", screen: "App Library", until: card, timeout: 8) { app.tabBars.buttons["Apps"].tap() }
        let history = app.segmentedControls.buttons["History"]
        step("Tap Gym Tracker", screen: "Gym Tracker", until: history, timeout: 8) { card.tap() }
        let row = app.staticTexts[name]
        step("Tap History, scroll to \"\(name)\"", screen: "Gym Tracker — History") {
            history.tap()
            for _ in 0 ..< 15 where !(row.exists && row.isHittable) {
                guard guardFront(before: "scroll History") else { return }
                app.swipeUp()
            }
        }
        XCTAssertTrue(row.waitForExistence(timeout: 8), "\(name) is in History")
        step("Tap \"\(name)\"", screen: "Session detail") { row.tap() }
    }
}
