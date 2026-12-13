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
/// Safety on the person's phone (prompt 319): before every action the app under test (`stepApp`)
/// must be in front (`guardFront`); a screenshot is taken only of Snappet itself, never while
/// another app or the system share sheet (it lists the person's contacts) is showing; and a
/// system alert is answered only when it is the one expected (`systemAlertButton`). Device runs use
/// the `SnappetDevice` scheme, whose automatic (failure) screenshots are off.
///
/// Subclass it, set `stepApp` and call `launched(screen:)` once the app is up, wrap each action in
/// `step` (or a swipe that is not a step in `guardFront`), and call `super.tearDownWithError()`
/// before any clean-up of your own (the end shot comes first).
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

    /// The app under test. Set it once launched: every step then checks, before its action, that this
    /// app is in front, so a tap can never land in another app (prompt 319: a stray notification banner
    /// once took a tap and opened the person's mail).
    var stepApp: XCUIApplication?

    /// True once another app was found in front: no more screenshots (they would show that app).
    private(set) var frontLost = false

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
        guard guardFront(before: action, file: file, line: line) else { return }
        try body()
        if let until, !until.waitForExistence(timeout: timeout) {
            XCTFail("after \"\(action)\": \(until) did not appear", file: file, line: line)
        }
        stepNumber += 1
        shoot(action: action, screen: screen)
    }

    /// Waits out a notification banner (it could take the gesture), then requires `stepApp` to be in
    /// front. Call it before any tap, swipe or drag that is not inside a `step`. A system alert over
    /// Snappet leaves Snappet in front, so the prompts a test answers pass. On failure the test stops
    /// with "another app came to the front", and no more screenshots are taken.
    @discardableResult
    func guardFront(before action: String, file: StaticString = #filePath, line: UInt = #line) -> Bool {
        guard let stepApp else { return true }
        let banner = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            .otherElements.matching(identifier: "NotificationShortLookView").firstMatch
        let bannerDeadline = Date().addingTimeInterval(12)
        while banner.exists, Date() < bannerDeadline { usleep(500_000) }
        guard stepApp.state == .runningForeground else {
            frontLost = true
            XCTFail("another app came to the front before \"\(action)\"; stopped instead of acting",
                    file: file, line: line)
            return false
        }
        return true
    }

    /// The button `label` of the system alert that is up, but only when the alert is about Snappet
    /// and Photos (its title names Snappet, or speaks of videos, photos or the library). Any other
    /// alert fails the test instead of being answered: a button label alone could belong to anything.
    func systemAlertButton(_ labels: [String], file: StaticString = #filePath, line: UInt = #line) -> (XCUIElement, String)? {
        let alert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        guard alert.exists else { return nil }
        let title = alert.label
        let lowered = title.lowercased()
        let expected = lowered.contains("snappet")
            && (lowered.contains("video") || lowered.contains("photo") || lowered.contains("librar"))
        guard expected else {
            XCTFail("a system alert that is not Snappet's Photos prompt is up (\"\(title)\"); not answered",
                    file: file, line: line)
            return nil
        }
        for label in labels where alert.buttons[label].exists {
            return (alert.buttons[label], title)
        }
        return nil
    }

    /// A screenshot without an action of the test's own (a wait that ended, a system prompt).
    func observed(_ what: String, screen: String) {
        if !stepsStarted { launched(screen: currentScreen) }
        stepNumber += 1
        shoot(action: what, screen: screen)
    }

    /// Set while something of the person's own may be on the screen inside Snappet (prompt 336: the system
    /// photo picker, which shows their library): no screenshot is taken, also not the one at a failure.
    /// The value says why, for the step's note. `nil` again once that screen is known to be gone.
    var noScreenshotsWhile: String?

    /// Why a screenshot must not be taken now, or `nil` when it may.
    private var unsafeToPhotograph: String? {
        if let noScreenshotsWhile { return noScreenshotsWhile }
        if frontLost { return "another app in front" }
        let target = stepApp ?? XCUIApplication()
        if stepApp != nil, target.state != .runningForeground { return "another app in front" }
        // The system share sheet lists the person's contacts and apps, whatever the step is called.
        if target.otherElements["ActivityListView"].exists || target.otherElements["ActivityContentView"].exists {
            return "the share sheet"
        }
        return nil
    }

    private func shoot(action: String, screen: String) {
        currentScreen = screen
        // xcresulttool drops colons from attachment names: a dash says the same.
        let clean = { (s: String) in
            s.replacingOccurrences(of: "|", with: "/").replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: ": ", with: " — ").replacingOccurrences(of: ":", with: "-")
        }
        let prefix = "\(stepTestName)|\(String(format: "%02d", stepNumber))|\(clean(action))"
        // Never photograph another app or the share sheet (prompt 319): the step is kept, as text.
        if screen == "Share sheet" || unsafeToPhotograph != nil {
            let why = unsafeToPhotograph ?? "the share sheet"
            let note = XCTAttachment(string: "screenshot not taken: \(why) was showing")
            note.name = "\(prefix)|screenshot removed — \(why)"
            note.lifetime = .keepAlways
            add(note)
            return
        }
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = "\(prefix)|\(clean(screen))"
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
