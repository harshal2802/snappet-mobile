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
        try body()
        if let until, !until.waitForExistence(timeout: timeout) {
            XCTFail("after \"\(action)\": \(until) did not appear", file: file, line: line)
        }
        stepNumber += 1
        shoot(action: action, screen: screen)
    }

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
