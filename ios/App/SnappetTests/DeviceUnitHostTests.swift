import XCTest
@testable import Snappet

/// The `SnappetDeviceUnit` scheme runs a unit test on the person's phone, where the test host is the
/// app itself. The scheme launches it with `-uiTestFreshStore`, so it is a TEST LAUNCH (prompt 320):
/// the in-memory store, no backup, no Health, no Photos. This test proves the host got the argument;
/// run it first in every device unit run. Skipped under the other schemes.
final class DeviceUnitHostTests: XCTestCase {
    func testTheDeviceUnitHostIsATestLaunch() throws {
        guard ProcessInfo.processInfo.environment["SNAPPET_DEVICE_UNIT"] == "1" else {
            throw XCTSkip("only under the SnappetDeviceUnit scheme")
        }
        print("DEVICE-UNIT host arguments: \(ProcessInfo.processInfo.arguments.dropFirst())")
        XCTAssertTrue(UITestStore.onTestLaunch, "the test host is a test launch")
        XCTAssertTrue(UITestStore.isFreshStore(ProcessInfo.processInfo.arguments), "the host is on the in-memory store")
    }
}
