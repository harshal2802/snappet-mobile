import XCTest

/// Prompt 319: deletes test videos a device run left in Photos (a run that was stopped before its own
/// clean-up). Launches with `-uiTestSeedStudioDevicePhotos -uiTestStudioDeviceCleanup`: the app seeds
/// nothing and deletes the assets in its record (`tmp/studio-device-owned-assets.txt`) that carry the
/// seed's 2001 date (or made in the last day), then names any other it left. Answers iOS's one Delete
/// prompt. Opt-in, device only, with the `SnappetDevice` scheme.
final class StudioDeviceCleanUpUITests: DeviceStepTestCase {

    func testDeleteLeftoverTestVideos() throws {
        #if targetEnvironment(simulator)
        throw XCTSkip("device only")
        #else
        guard ProcessInfo.processInfo.environment["SNAPPET_DEVICE_STUDIO"] == "1" else {
            throw XCTSkip("opt-in: set TEST_RUNNER_SNAPPET_DEVICE_STUDIO=1")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestSeedStudioDevicePhotos", "-uiTestStudioDeviceCleanup"]
        app.launchOnTestStore()
        stepApp = app   // every step checks Snappet is in front before it acts (prompt 319)
        launched(screen: "Home")
        let marker = app.descendants(matching: .any).matching(identifier: "studioDevice.seed")
        var result = ""
        let deadline = Date().addingTimeInterval(90)
        while Date() < deadline {
            // Only Snappet's own Photos prompt is answered (prompt 319).
            if let (delete, title) = systemAlertButton(["Delete"]) {
                step("Answer iOS \"\(title)\" — Delete", screen: "Home") { delete.tap() }
            }
            let element = marker.firstMatch
            result = element.exists ? element.label : ""
            if result.hasPrefix("cleaned") || result.hasPrefix("failed") { break }
            usleep(500_000)
        }
        print("STUDIO-DEVICE clean-up launch: \(result)")
        observed("Clean-up — \(result)", screen: "Home")
        XCTAssertTrue(result.hasPrefix("cleaned"), result)
        #endif
    }
}
