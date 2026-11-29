import XCTest

/// A screenshot after every action of a device UI test (prompt 319), for the device test report
/// (`scripts/device-test-report.py`). Each one is an attachment kept always, named
///
///     <TestClass>.<testMethod>|<NN>|<action>|<screen>
///
/// `screen` names what the user sees (a navigation title, a sheet, an alert), the same words for
/// the same screen in every step, so the report can draw the screens as states and the actions
/// as the edges between them. Step 00 is "Launch"; the last is "End: passed" or
/// "End: FAILED — <reason>", taken at the moment of the first failure.
///
/// Subclass it, call `launched(screen:)` once the app is up, wrap each action in `step`, and call
/// `super.tearDownWithError()` before any clean-up of your own (the end shot comes first).
class DeviceStepTestCase: XCTestCase {
    private var stepNumber = 0
    private var stepsStarted = false
    private var endRecorded = false
    /// The last screen a step reached (the "from" state of the next one).
    private(set) var currentScreen = "Launch"

    /// `Class.method`, from XCTest's `-[Class method]`.
    var stepTestName: String {
        let trimmed = name.trimmingCharacters(in: CharacterSet(charactersIn: "-[]"))
        let parts = trimmed.split(separator: " ")
        return parts.count == 2 ? "\(parts[0]).\(parts[1])" : trimmed
    }

    /// The first screenshot, right after launch.
    func launched(screen: String) {
        stepsStarted = true
        stepNumber = 0
        shoot(action: "Launch", screen: screen)
    }

    /// Runs `body` (one user action), waits for `until` to appear when given (the next expected
    /// element, not a fixed sleep), and records the screen that resulted.
    func step(_ action: String, screen: String, until: XCUIElement? = nil, timeout: TimeInterval = 10,
              file: StaticString = #filePath, line: UInt = #line, _ body: () throws -> Void = {}) rethrows {
        if !stepsStarted { launched(screen: currentScreen) }
        guard frontIsSnappet(before: action, file: file, line: line) else { return }
        try body()
        if let until, !until.waitForExistence(timeout: timeout) {
            XCTFail("after \"\(action)\": \(until) did not appear", file: file, line: line)
        }
        stepNumber += 1
        shoot(action: action, screen: screen)
    }

    /// The app under test. Set it once launched: every step then checks, before its action, that this
    /// app is in front, so a tap can never land in another app (prompt 319: a stray notification banner
    /// once took a tap and opened the person's mail).
    var stepApp: XCUIApplication?

    /// Waits out a notification banner (it could take the tap), then requires `stepApp` to be in front.
    /// A system alert over Snappet leaves Snappet in front, so the prompts a test answers pass. On
    /// failure the test stops with "another app came to the front", and no screenshot is taken.
    private func frontIsSnappet(before action: String, file: StaticString, line: UInt) -> Bool {
        guard let stepApp else { return true }
        let banner = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            .otherElements.matching(identifier: "NotificationShortLookView").firstMatch
        let bannerDeadline = Date().addingTimeInterval(12)
        while banner.exists, Date() < bannerDeadline { usleep(500_000) }
        guard stepApp.state == .runningForeground else {
            frontLost = true
            XCTFail("another app came to the front before \"\(action)\"; stopped instead of tapping",
                    file: file, line: line)
            return false
        }
        return true
    }

    /// True once another app was found in front: no more screenshots (they would show that app).
    private(set) var frontLost = false

    /// A screenshot without an action of the test's own (a wait that ended, a system prompt).
    func observed(_ what: String, screen: String) {
        if !stepsStarted { launched(screen: currentScreen) }
        stepNumber += 1
        shoot(action: what, screen: screen)
    }

    private func shoot(action: String, screen: String) {
        currentScreen = screen
        // xcresulttool drops colons from attachment names: a dash says the same.
        let clean = { (s: String) in
            s.replacingOccurrences(of: "|", with: "/").replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: ": ", with: " — ").replacingOccurrences(of: ":", with: "-")
        }
        // Never photograph another app (prompt 319): the step is still recorded, as text.
        // The system share sheet lists the person's contacts: not photographed either.
        if screen == "Share sheet" {
            let note = XCTAttachment(string: "screenshot not taken: the share sheet shows the person's contacts")
            note.name = "\(stepTestName)|\(String(format: "%02d", stepNumber))|\(clean(action))|Share sheet (not photographed)"
            note.lifetime = .keepAlways
            add(note)
            return
        }
        if frontLost || (stepApp.map { $0.state != .runningForeground } ?? false) {
            let note = XCTAttachment(string: "screenshot not taken: another app was in front")
            note.name = "\(stepTestName)|\(String(format: "%02d", stepNumber))|\(clean(action))|screenshot removed — another app in front"
            note.lifetime = .keepAlways
            add(note)
            return
        }
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = "\(stepTestName)|\(String(format: "%02d", stepNumber))|\(clean(action))|\(clean(screen))"
        a.lifetime = .keepAlways
        add(a)
    }

    override func record(_ issue: XCTIssue) {
        if stepsStarted, !endRecorded {
            endRecorded = true
            stepNumber += 1
            let reason = issue.compactDescription.prefix(300)
            shoot(action: "End: FAILED — \(reason)", screen: currentScreen)
        }
        super.record(issue)
    }

    override func tearDownWithError() throws {
        if stepsStarted, !endRecorded {
            endRecorded = true
            stepNumber += 1
            shoot(action: "End: passed", screen: currentScreen)
        }
        try super.tearDownWithError()
    }
}
