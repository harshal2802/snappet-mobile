import XCTest

/// Prompt 330: the one-tap Fade in / Fade out of a Studio text, and the opacity keyframe button
/// in its panel. Each tap is checked by what it stored: the invisible read-out
/// `studioDebug.selectedOverlay` (the selected overlay's fades, keyframes and the opacity the
/// compositor draws it with at the playhead), which the heart-rate timing seed (prompt 306)
/// turns on. Undo and redo take one tap back at a time.
@MainActor
final class StudioOverlayFadeUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += ["-uiTestSeedStudioHRTiming"]
        app.launchOnTestStore()
    }

    func testFadeInAndOutAreOneTapEachAndUndoTakesOneBack() throws {
        try openStudio()
        addText("Fade me")

        let fadeIn = app.buttons["overlayFadeIn"], fadeOut = app.buttons["overlayFadeOut"]
        XCTAssertTrue(fadeIn.waitForExistence(timeout: 10), "the text's panel offers Fade in")
        XCTAssertTrue(fadeOut.exists, "and Fade out")
        XCTAssertEqual(fadeIn.value as? String, "Off")
        var overlay = try selected()
        XCTAssertNil(overlay["fadeInSec"], "a new text has no fade: \(overlay)")
        XCTAssertEqual(overlay["opacityAtPlayhead"] as? Double ?? -1, 1, accuracy: 0.001)

        // One tap: a half-second fade in from the text's start, so at the playhead (0 s, its
        // start) the compositor draws it at nothing.
        fadeIn.tap()
        overlay = try waitForSelected { $0["fadeInSec"] as? Double == 0.5 }
        XCTAssertEqual(overlay["opacityAtPlayhead"] as? Double ?? -1, 0, accuracy: 0.001, "\(overlay)")
        XCTAssertEqual((overlay["keyframes"] as? [Any])?.count, 0, "a fade adds no keyframes")
        XCTAssertEqual(fadeIn.value as? String, "On")

        // A second tap turns it off.
        fadeIn.tap()
        overlay = try waitForSelected { $0["fadeInSec"] == nil }
        XCTAssertEqual(fadeIn.value as? String, "Off")

        // Both on, then one undo takes the fade out back, and the fade in stays.
        fadeIn.tap()
        _ = try waitForSelected { $0["fadeInSec"] as? Double == 0.5 }
        fadeOut.tap()
        overlay = try waitForSelected { $0["fadeOutSec"] as? Double == 0.5 }
        XCTAssertEqual(overlay["fadeInSec"] as? Double, 0.5)
        app.buttons["studioUndo"].tap()
        overlay = try waitForSelected { $0["fadeOutSec"] == nil }
        XCTAssertEqual(overlay["fadeInSec"] as? Double, 0.5, "one undo is one tap: \(overlay)")
        app.buttons["studioRedo"].tap()
        _ = try waitForSelected { $0["fadeOutSec"] as? Double == 0.5 && $0["fadeInSec"] as? Double == 0.5 }

        // The Keyframe button: one keyframe at the playhead with the slider's opacity; one undo.
        let keyframe = app.buttons["overlayAddKeyframe"]
        XCTAssertTrue(keyframe.exists, "the panel keeps the manual keyframe")
        keyframe.tap()
        overlay = try waitForSelected { ($0["keyframes"] as? [Any])?.count == 1 }
        let key = try XCTUnwrap((overlay["keyframes"] as? [[String: Any]])?.first)
        XCTAssertEqual(key["t"] as? Double ?? -1, 0, accuracy: 0.05)
        XCTAssertEqual(key["v"] as? Double ?? -1, 1, accuracy: 0.001)
        XCTAssertTrue(app.buttons["overlayClearKeyframes"].exists, "a keyframe can be cleared")
        app.buttons["studioUndo"].tap()
        overlay = try waitForSelected { ($0["keyframes"] as? [Any])?.count == 0 }
        XCTAssertEqual(overlay["fadeInSec"] as? Double, 0.5, "the keyframe's undo leaves the fades")
        XCTAssertEqual(overlay["fadeOutSec"] as? Double, 0.5)

        // With nothing selected the transport's diamond reads as unavailable; a tap selects nothing
        // and adds nothing (the undone keyframe stays redoable: an edit would clear the redo).
        app.buttons["Done"].tap()
        XCTAssertTrue(waitFor("studioDebug.selectedOverlay", label: "none"))
        let diamond = app.buttons["studioKeyframe"]
        XCTAssertTrue(diamond.exists)
        XCTAssertEqual(diamond.value as? String, "Unavailable")
        XCTAssertTrue(app.buttons["studioRedo"].isEnabled, "the undone keyframe can be redone")
        diamond.tap()
        XCTAssertEqual(any("studioDebug.selectedOverlay").label, "none", "the tap selects nothing")
        XCTAssertTrue(app.buttons["studioRedo"].isEnabled, "and makes no edit (an edit would clear the redo)")
        closeStudio()
    }

    // MARK: Reading the overlay

    private func selected() throws -> [String: Any] {
        let label = any("studioDebug.selectedOverlay").label
        guard label != "none" else { return [:] }
        let object = try JSONSerialization.jsonObject(with: Data(label.utf8))
        return try XCTUnwrap(object as? [String: Any], label)
    }

    /// Polls the read-out until `condition` holds (an edit reaches it on the next update).
    private func waitForSelected(timeout: TimeInterval = 10,
                                 _ condition: @escaping ([String: Any]) -> Bool) throws -> [String: Any] {
        let element = any("studioDebug.selectedOverlay")
        let holds = NSPredicate { _, _ in
            guard let data = element.label.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
            return condition(object)
        }
        let met = XCTNSPredicateExpectation(predicate: holds, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [met], timeout: timeout), .completed,
                       "the selected overlay never matched: \(element.label)")
        return try selected()
    }

    private func waitFor(_ id: String, label: String) -> Bool {
        let met = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: any(id))
        return XCTWaiter().wait(for: [met], timeout: 10) == .completed
    }

    private func any(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    // MARK: Getting there

    private func addText(_ text: String) {
        let addText = app.buttons["studioAddText"]
        let bar = app.scrollViews["studioActionBar"]
        for _ in 0 ..< 3 where !addText.isHittable { bar.swipeLeft() }
        addText.tap()
        let alert = app.alerts["Add text"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "the Add text alert opens")
        alert.textFields.firstMatch.tap()
        alert.textFields.firstMatch.typeText(text)
        alert.buttons["Add"].tap()
    }

    /// App Library → Gym Tracker → History → the seeded session → clip A's thumbnail, and wait
    /// for the editor to be ready (as `StudioTimelineTouchUITests`).
    private func openStudio() throws {
        XCTAssertTrue(app.tabBars.buttons["Apps"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Apps"].tap()
        let card = app.buttons["moduleCard.workout-log"]
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        card.tap()
        let history = app.segmentedControls.buttons["History"]
        XCTAssertTrue(history.waitForExistence(timeout: 8))
        history.tap()
        let row = app.staticTexts["HR Timing Check"]
        XCTAssertTrue(row.waitForExistence(timeout: 8), "the seeded session is in History")
        row.tap()
        let thumb = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == 'mediaThumb' AND label == %@", "Video at +60s")).firstMatch
        for _ in 0 ..< 8 where !(thumb.exists && thumb.isHittable) { app.swipeUp() }
        XCTAssertTrue(thumb.waitForExistence(timeout: 5), "clip A's thumbnail is in the session")
        thumb.tap()
        XCTAssertTrue(app.buttons["studioClose"].waitForExistence(timeout: 10), "the Studio opens")
        XCTAssertTrue(waitForPhase("ready"), "the editor is ready")
    }

    private func waitForPhase(_ phase: String) -> Bool {
        let met = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", phase),
                                            object: any("studioDebug.phase"))
        return XCTWaiter().wait(for: [met], timeout: 45) == .completed
    }

    private func closeStudio() {
        app.buttons["studioClose"].tap()
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.buttons["studioClose"])
        wait(for: [gone], timeout: 10)
    }
}
