import XCTest

/// Gives the app full Photos access on this simulator, by answering the system's dialog (prompt 322
/// follow-up). On the iOS 26.5 simulator `simctl privacy … grant photos` is stored but PhotoKit still
/// reports "not determined", so a tap is the only sure way (CI tries the `simctl` grant first; when it
/// is honoured, no dialog appears and this test has nothing to do). `ClipBakePhotosIsolationTests`
/// (unit tests) need the access; CI runs this test, then them, in the SnappetTests leg.
///
/// It does nothing unless `SNAPPET_GRANT_PHOTOS` is set (CI passes `TEST_RUNNER_SNAPPET_GRANT_PHOTOS=1`):
/// in the ordinary UI legs, full access would change what other tests see.
///
/// On the CI runner one tap on "Allow Full Access" left the button on screen (run 45980247869), so
/// the test looks again after every tap: it waits until the button can be tapped, taps it (the last
/// tries tap its centre by coordinate), and answers whatever dialog with an allow button comes next.
/// The alert can be in the tree before its buttons are (seen locally), so an alert with no allow
/// button gets 15 s before it counts as unexpected.
/// If the dialog never closes, it prints the system's and the app's element trees and attaches a
/// screenshot, so the log shows what was on screen.
@MainActor
final class PhotosAccessGrantUITests: XCTestCase {

    private let allowLabels = ["Allow Full Access", "Allow Access to All Photos", "Allow Full Library Access"]
    private let maxTaps = 5

    func testGrantFullPhotosAccess() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SNAPPET_GRANT_PHOTOS"] == "1",
                          "Grants Photos access only when SNAPPET_GRANT_PHOTOS=1 (CI's Photos step)")
        let app = XCUIApplication()
        app.launchArguments += ["-uiTestFreshStore", "-uiTestRequestPhotosAccess"]
        app.launch()

        // The dialog belongs to the system, not the app. The runner can take ~35 s to launch the app.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        var taps = 0
        var alertSeen: Date?
        let deadline = Date().addingTimeInterval(90)
        while Date() < deadline {
            if let allow = allowButton(in: springboard) {
                guard taps < maxTaps else { break }
                taps += 1
                _ = waitUntilHittable(allow, timeout: 5)
                let label = allow.label   // read before the tap: afterwards the element is gone
                if taps <= 2 {
                    allow.tap()
                } else {
                    allow.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                }
                print("PhotosAccessGrantUITests: tap \(taps) on \"\(label)\"")
                // Closed → look once more for a follow-up dialog, then done.
                if allow.waitForNonExistence(timeout: 8) {
                    Thread.sleep(forTimeInterval: 1.5)
                    if allowButton(in: springboard) == nil {
                        print("PhotosAccessGrantUITests: the Photos dialog closed after \(taps) tap(s)")
                        return
                    }
                }
                continue
            }
            if taps > 0 { return }   // answered, and nothing new came up
            // The alert shows up before its buttons are in the element tree (seen locally): give it 15 s.
            if springboard.alerts.firstMatch.exists {
                let since = alertSeen ?? Date()
                alertSeen = since
                if Date().timeIntervalSince(since) > 15 {
                    dumpScreen(springboard, app, why: "a system dialog with no allow button")
                    XCTFail("unexpected system dialog: \(springboard.alerts.firstMatch.label)")
                    return
                }
            }
            Thread.sleep(forTimeInterval: 0.5)
        }
        if taps > 0 {
            dumpScreen(springboard, app, why: "the Photos dialog stayed after \(taps) taps")
            XCTFail("the Photos dialog did not close after \(taps) taps (element trees printed above)")
        } else {
            // No dialog at all: access was already decided (a `simctl` grant that was honoured, or a rerun).
            // The isolation tests check the access themselves.
            print("PhotosAccessGrantUITests: no Photos dialog appeared (access already decided)")
        }
    }

    private func allowButton(in springboard: XCUIApplication) -> XCUIElement? {
        for label in allowLabels {
            let button = springboard.buttons[label].firstMatch
            if button.exists { return button }
        }
        return nil
    }

    private func waitUntilHittable(_ element: XCUIElement, timeout: TimeInterval) -> Bool {
        let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: element)
        return XCTWaiter().wait(for: [hittable], timeout: timeout) == .completed
    }

    private func dumpScreen(_ springboard: XCUIApplication, _ app: XCUIApplication, why: String) {
        print("PhotosAccessGrantUITests: \(why). Springboard tree:\n\(springboard.debugDescription)")
        print("PhotosAccessGrantUITests: app tree:\n\(app.debugDescription)")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "Photos dialog: \(why)"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
