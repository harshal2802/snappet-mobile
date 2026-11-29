import XCTest

/// Waits and taps that hold on a slow simulator (prompt 267). On the CI runner one XCUITest step can take 1–3 s and
/// "wait for the app to idle" up to a minute, so a fixed number of quick queries no longer fits inside the app's own
/// timings. Each helper waits on the condition it needs instead of on time.
extension XCUIApplication {
    /// Taps `button` until `next` exists. A toolbar button tapped while its screen is still sliding in is dropped
    /// (seen on CI: Quick Start tapped, the Gym Tracker home stayed), so tap again while `button` is still there
    /// and `next` hasn't come. Returns whether `next` came; the caller asserts, so the message stays in the test.
    @discardableResult
    func tap(_ button: XCUIElement, until next: XCUIElement, timeout: TimeInterval = 6, tries: Int = 3) -> Bool {
        for _ in 0..<tries {
            if next.exists { return true }
            // `button` gone: the tap took and the next screen is on its way.
            guard button.waitForExistence(timeout: timeout) else { return next.waitForExistence(timeout: timeout) }
            button.tap()
            if next.waitForExistence(timeout: timeout) { return true }
        }
        return next.exists
    }

    /// Quick Start from the Gym Tracker home: the empty session opens (its overall timer shows).
    @discardableResult
    func startQuickSession() -> Bool {
        tap(buttons["workout.quickStart"], until: descendants(matching: .any)["overallWorkoutTimer"], timeout: 8)
    }

    /// Scrolls until `el` exists and is hittable. A `List` only realizes rows near the viewport, so an element
    /// further down does not exist in the accessibility tree yet; how far down depends on what sits above it
    /// (seen on CI: the finished session's recap cards filled the first screen). Direction-aware once it exists,
    /// so an overshoot scrolls back. Returns `el`; the caller asserts.
    @discardableResult
    func scrollIntoView(_ el: XCUIElement, swipes: Int = 8) -> XCUIElement {
        var n = 0
        while !el.waitForExistence(timeout: n == 0 ? 3 : 1) && n < swipes { swipeUp(velocity: .slow); n += 1 }
        n = 0
        while el.exists && !el.isHittable && n < 4 {
            if el.frame.midY < frame.midY { swipeDown(velocity: .slow) } else { swipeUp(velocity: .slow) }
            n += 1
        }
        return el
    }

    /// Scrolls `el` into view (`scrollIntoView`), waits until it can take a tap, then taps it (prompt 328). The
    /// screen it sits on may still be sliding in, under a sheet or under the keyboard when the previous step returns;
    /// on a busy Mac (load average 200+) that took longer than the 4–6 s the per-class helpers waited. `timeout` is
    /// only a ceiling: the tap happens as soon as the element is hittable. The first wait is long and without a
    /// swipe, so a slow screen is not scrolled past before it has drawn.
    func tapWhenReady(_ el: XCUIElement, timeout: TimeInterval = UITestWait.ceiling, swipes: Int = 8,
                      file: StaticString = #filePath, line: UInt = #line) {
        if !el.waitForExistence(timeout: timeout / 2) {
            var n = 0
            while !el.waitForExistence(timeout: 2) && n < swipes { swipeUp(velocity: .slow); n += 1 }
        }
        XCTAssertTrue(el.exists, "\(el) should exist", file: file, line: line)
        scrollIntoView(el, swipes: 0)
        XCTAssertTrue(el.waitUntilHittable(timeout: timeout / 2), "\(el) should be hittable", file: file, line: line)
        el.tap()
    }
}

/// Timeouts for the waits below (prompt 328). They are ceilings, not delays: every wait returns as soon as its
/// condition holds, so a quiet Mac pays nothing for them.
enum UITestWait {
    /// What a screen, sheet or settled label gets before the test gives up. A full suite on a Mac at load 200–330
    /// took up to ~10 s for one step; 30 s is three times that.
    static let ceiling: TimeInterval = 30
}

extension XCUIElement {
    /// Waits until `predicate` (evaluated against this element: `label`, `value`, `exists`, `isHittable`,
    /// `isSelected`, …) holds. Use it for a label or value that changes after the step that caused it (a derived
    /// field, a score, a status line) instead of reading it once straight away.
    @discardableResult
    func waitUntil(_ predicate: NSPredicate, timeout: TimeInterval = UITestWait.ceiling) -> Bool {
        let exp = XCTNSPredicateExpectation(predicate: predicate, object: self)
        return XCTWaiter().wait(for: [exp], timeout: timeout) == .completed
    }

    /// Waits until this element exists and its label is `label`.
    @discardableResult
    func waitUntilLabel(_ label: String, timeout: TimeInterval = UITestWait.ceiling) -> Bool {
        waitUntil(NSPredicate(format: "exists == true AND label == %@", label), timeout: timeout)
    }

    /// Waits until this element exists and its value (a text field's text) is `value`.
    @discardableResult
    func waitUntilValue(_ value: String, timeout: TimeInterval = UITestWait.ceiling) -> Bool {
        waitUntil(NSPredicate(format: "exists == true AND value == %@", value), timeout: timeout)
    }

    /// Waits until this element exists and can be tapped (on screen, not covered, not mid-animation).
    @discardableResult
    func waitUntilHittable(timeout: TimeInterval = UITestWait.ceiling) -> Bool {
        waitUntil(NSPredicate(format: "exists == true AND hittable == true"), timeout: timeout)
    }
}
