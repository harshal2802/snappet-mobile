import XCTest

/// UI coverage for the end-of-session note (prompt 345): the finish screen offers "How did it go?", a typed
/// note is kept with the session, and the session's detail shows it.
///
/// Dictation needs a microphone and the on-device recognizer, so it is not driven here; the Record button is
/// only checked to be there. Fresh in-memory store every launch; waits are on conditions, not on time.
final class WorkoutSessionFeedbackUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += ["-uiTestFreshStore"]
    }

    private func snap(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name; a.lifetime = .keepAlways; add(a)
    }

    func testANoteTypedOnTheFinishScreenIsKeptWithTheSession() {
        app.launchOnTestStore()
        XCTAssertTrue(app.tabBars.buttons["Apps"].waitForExistence(timeout: 15))
        app.tabBars.buttons["Apps"].tap()
        let card = app.buttons["moduleCard.workout-log"]
        XCTAssertTrue(card.waitForExistence(timeout: 10), "the workout module card should be in the App Library")
        card.tap()
        XCTAssertTrue(app.startQuickSession(), "the Quick Session should open")

        // One timed set through the full-screen timer, so there is a session to finish.
        app.tapWhenReady(app.buttons["freeform.addExercise"])
        app.tapWhenReady(app.buttons["Timed exercise"])
        app.tapWhenReady(app.buttons["timed.suggested.seed.freehold"])
        let start = app.buttons["holdTimer.start"]
        XCTAssertTrue(app.tap(app.buttons["freeform.startTimer"], until: start, timeout: 8))
        let stop = app.buttons["holdTimer.stop"]
        XCTAssertTrue(app.tap(start, until: stop, timeout: 8), "Start should begin the run")
        XCTAssertTrue(app.staticTexts["holdTimer.time"].waitUntil(NSPredicate(format: "label != '0:00'")),
                      "the timer should count up")
        stop.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "freeform.setRow").firstMatch
                        .waitForExistence(timeout: 10), "the timed set should be logged")

        // Finish → the summary, with the note card.
        app.tapWhenReady(app.buttons["freeform.finish"])
        XCTAssertTrue(app.staticTexts["Workout Complete"].waitForExistence(timeout: 8),
                      "Finish should open the completion summary")
        let field = app.descendants(matching: .any).matching(identifier: "feedback.text").firstMatch
        app.scrollIntoView(field)
        if !field.exists { print(app.debugDescription) }   // the screen as the test saw it, for the log
        XCTAssertTrue(field.exists, "the finish screen should offer a note")
        XCTAssertTrue(app.buttons["feedback.mic"].exists, "the note can be dictated")
        snap("01-note-card")

        // Type a note; the card says it is saved.
        field.tap()
        field.typeText("Felt strong today")
        let status = app.staticTexts["feedback.status"]
        XCTAssertTrue(status.waitUntilLabel("Saved with this session."), status.label)
        snap("02-note-typed")

        // The session's detail shows the note.
        app.tapWhenReady(app.buttons["freeform.viewDetail"])
        let note = app.descendants(matching: .any).matching(identifier: "session.feedback").firstMatch
        app.scrollIntoView(note)
        XCTAssertTrue(note.exists, "the session's detail should show the note")
        XCTAssertTrue(app.staticTexts["Felt strong today"].exists, "the note's words should be shown")
        snap("03-note-on-detail")
    }
}
