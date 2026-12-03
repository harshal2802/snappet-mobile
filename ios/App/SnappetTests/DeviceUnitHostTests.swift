import XCTest
@testable import Snappet

/// The `SnappetDeviceUnit` scheme runs a unit test on the person's phone, where the test host is the
/// app itself. The scheme launches it with `-uiTestFreshStore`, so it is a TEST LAUNCH (prompt 320):
/// the in-memory store, no backup, no Health, no Photos, and the person's settings saved to a
/// snapshot before anything touches them. This test proves the host got the argument, and arranges
/// for the settings to be put back from that snapshot when the test bundle finishes, so a unit-only
/// run on the phone ends with the settings as they were (`DeviceUnitPrefsRestore`). The scheme runs
/// only this class and the device checks it lists (`selectedTests` in `project.yml`). Skipped under
/// the other schemes.
final class DeviceUnitHostTests: XCTestCase {
    func testTheDeviceUnitHostIsATestLaunch() throws {
        guard ProcessInfo.processInfo.environment["SNAPPET_DEVICE_UNIT"] == "1" else {
            throw XCTSkip("only under the SnappetDeviceUnit scheme")
        }
        print("DEVICE-UNIT host arguments: \(ProcessInfo.processInfo.arguments.dropFirst())")
        XCTAssertTrue(UITestStore.onTestLaunch, "the test host is a test launch")
        XCTAssertTrue(UITestStore.isFreshStore(ProcessInfo.processInfo.arguments), "the host is on the in-memory store")
        DeviceUnitPrefsRestore.registerOnce()
        print("DEVICE-UNIT settings at launch: \(TestLaunchPrefs.launchOutcome)")
    }
}

/// Puts the person's settings back when the device unit run's test bundle finishes: the same
/// restore the UI-test helper's `-uiTestRestorePrefs` launch does, run in the test host itself (the
/// snapshot was saved by this launch, `TestLaunchPrefs.atLaunch`). If the run is cut short, the
/// next normal launch's fallback restores it (within 6 h). Nothing to do on the simulator.
final class DeviceUnitPrefsRestore: NSObject, XCTestObservation {
    nonisolated(unsafe) private static var registered = false

    static func registerOnce() {
        guard !registered else { return }
        registered = true
        XCTestObservationCenter.shared.addTestObserver(DeviceUnitPrefsRestore())
    }

    func testBundleDidFinish(_ testBundle: Bundle) {
        #if !targetEnvironment(simulator)
        let outcome = TestLaunchPrefs.run(isTestLaunch: true, restoreOnly: true, domains: TestLaunchPrefs.realDomains,
                                          file: TestLaunchPrefs.snapshotURL,
                                          settingsModifiedAt: TestLaunchPrefs.realSettingsModifiedAt)
        print("DEVICE-UNIT settings at the end: \(outcome)")
        #endif
    }
}
