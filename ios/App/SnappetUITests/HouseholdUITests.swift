import XCTest

/// Household P1 (prompt 156): add a chore, set the house goal, tick the chore, and watch the goal move.
/// Persistence across launches is covered by `HouseholdStoreTests` (UI tests run on an in-memory store).
final class HouseholdUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += ["-uiTestFreshStore", "-uiTestHouseholdScanSample"]
        app.launchOnTestStore()
    }

    private func openHousehold() {
        app.tabBars.buttons["Apps"].tap()
        let card = app.scrollToModuleCard("household")
        XCTAssertTrue(card.exists, "App Library should have the Household card")
        card.tap()
        XCTAssertTrue(app.navigationBars["Household"].waitForExistence(timeout: 6), "Household root should open")
    }

    func testAddChoreSetGoalTickAndTheGoalMoves() {
        openHousehold()

        app.buttons["household.empty.add"].tap()
        let name = app.textFields["household.editor.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 4))
        name.tap()
        name.typeText("Dishes")
        app.buttons["household.editor.repeats"].tap()
        app.buttons["Daily"].firstMatch.tap()
        app.buttons["household.editor.save"].tap()

        let check = app.buttons["household.check.Dishes"]
        XCTAssertTrue(check.waitForExistence(timeout: 4), "the new daily chore is yours today")

        app.buttons["household.goal.card"].tap()
        let stepper = app.steppers["household.goal.target"]
        XCTAssertTrue(stepper.waitForExistence(timeout: 4))
        for _ in 0..<15 { stepper.buttons.element(boundBy: 0).tap() }   // decrement 20 → 5
        let reward = app.textFields["household.goal.reward"]
        reward.tap()
        reward.typeText("Pizza")
        app.buttons["household.goal.save"].tap()

        // The goal card is one button; its texts read as its label.
        let card = app.buttons["household.goal.card"]
        func cardSays(_ text: String) -> Bool {
            let e = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", text), object: card)
            return XCTWaiter.wait(for: [e], timeout: 4) == .completed
        }
        XCTAssertTrue(cardSays("House goal 0 / 5 this week"), card.label)

        check.tap()
        XCTAssertTrue(cardSays("House goal 1 / 5 this week"), "ticking moves the goal: \(card.label)")

        // Untick puts it back.
        app.buttons["household.check.Dishes"].tap()
        XCTAssertTrue(cardSays("House goal 0 / 5 this week"), card.label)
    }

    func testStarterChoresFillTheBoard() {
        openHousehold()
        app.buttons["household.empty.starter"].tap()
        XCTAssertTrue(app.buttons["household.check.Dishes"].waitForExistence(timeout: 4))
        let claim = app.buttons["household.claim.Clean the fridge"]
        var tries = 0
        while !claim.exists && tries < 4 { app.swipeUp(); tries += 1 }   // below the pet card
        XCTAssertTrue(claim.exists, "never-done fridge is up for grabs")
        app.segmentedControls["household.section"].buttons["All chores"].tap()
        XCTAssertTrue(app.staticTexts["Water plants"].waitForExistence(timeout: 4))
        app.segmentedControls["household.section"].buttons["Week"].tap()
        XCTAssertTrue(app.staticTexts["The house this week"].waitForExistence(timeout: 4)
                      || app.staticTexts["THE HOUSE THIS WEEK"].exists)
    }

    /// Household P2 (prompt 157): the Household section, the invite sheet's one-time code, and the
    /// join sheet's paste-a-link path (a bad link can't be used).
    func testHouseholdSectionInviteAndJoinSheets() {
        openHousehold()
        app.segmentedControls["household.section"].buttons["Household"].tap()
        XCTAssertTrue(app.buttons["household.members.invite"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["You (you)"].exists || app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "(you)")).firstMatch.exists, "you're the first member")

        app.buttons["household.members.invite"].tap()
        XCTAssertTrue(app.images["household.invite.qr"].waitForExistence(timeout: 6), "a one-time QR")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "works once")).firstMatch.exists)
        XCTAssertTrue(app.buttons["household.invite.copy"].exists)
        app.buttons["household.invite.done"].tap()

        app.buttons["household.members.join"].tap()
        let link = app.textFields["household.join.link"]
        XCTAssertTrue(link.waitForExistence(timeout: 4))
        link.tap()
        link.typeText("https://example.com/not-an-invite")
        XCTAssertFalse(app.buttons["household.join.useLink"].isEnabled, "only a household invite link works")
        app.buttons["household.join.close"].tap()
    }

    /// Prompt 339: an invite read by the join sheet's scanner closes the scanner and shows the join question for
    /// that household. The canned-scan button stands in for the camera (`-uiTestHouseholdScanSample`). Join itself
    /// needs the other phone (the two-simulator `HouseholdE2ETests`).
    func testScanningAnInviteShowsTheJoinQuestion() {
        openHousehold()
        app.segmentedControls["household.section"].buttons["Household"].tap()
        XCTAssertTrue(app.buttons["household.members.join"].waitForExistence(timeout: 4))
        app.buttons["household.members.join"].tap()
        XCTAssertTrue(app.buttons["household.join.scan"].waitForExistence(timeout: 4))
        app.buttons["household.join.scan"].tap()
        let sample = app.buttons["household.join.scan.sample"]
        XCTAssertTrue(sample.waitForExistence(timeout: 6))
        sample.tap()

        XCTAssertTrue(app.staticTexts["Join Sample House?"].waitForExistence(timeout: 6),
                      "the join question names the scanned household")
        XCTAssertTrue(app.buttons["household.join.confirm"].exists)
        XCTAssertFalse(sample.exists, "the scanner has closed")
        XCTAssertFalse(app.buttons["household.join.confirm"].isEnabled, "Join waits for your name")
        app.buttons["household.join.close"].tap()
        XCTAssertTrue(app.buttons["household.members.join"].waitForExistence(timeout: 4))
    }

    /// Prompt 340: the join scanner offers Choose from Photos, and another kind of Snappet code read there (a
    /// routine) is opened where it belongs with nothing of Household left on top of it.
    func testTheJoinScannerOffersPhotosAndHandsOnAnotherKindOfCode() {
        openHousehold()
        app.segmentedControls["household.section"].buttons["Household"].tap()
        app.buttons["household.members.join"].tap()
        XCTAssertTrue(app.buttons["household.join.scan"].waitForExistence(timeout: 4))
        app.buttons["household.join.scan"].tap()
        XCTAssertTrue(app.buttons["household.join.scanner.photos"].waitForExistence(timeout: 6),
                      "the join scanner offers Choose from Photos")

        let other = app.buttons["household.join.scan.other"]
        XCTAssertTrue(other.waitForExistence(timeout: 6))
        other.tap()
        let confirm = app.buttons["routine.import.confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), "the routine's import preview opens")
        XCTAssertTrue(app.staticTexts["Scanned Leg Day"].exists)
        XCTAssertFalse(app.buttons["household.join.close"].exists, "the join sheet is not left open")
        XCTAssertTrue(confirm.isHittable, "nothing covers the preview")
    }

    /// Prompt 339: a pasted invite link (what "Copy invite link" copies) reaches the same join question.
    func testAPastedInviteLinkShowsTheJoinQuestion() {
        openHousehold()
        app.segmentedControls["household.section"].buttons["Household"].tap()
        app.buttons["household.members.join"].tap()
        let link = app.textFields["household.join.link"]
        XCTAssertTrue(link.waitForExistence(timeout: 4))
        link.tap()
        link.typeText("snappet://household/join?v=1&h=5a3b1c00-0000-4000-8000-000000000339&n=Typed%20House"
                      + "&t=OTk5OTk5OTk5OTk5OTk5OTk5OTk5OTk5OTk5OTk5OTk&e=4102444800")
        XCTAssertTrue(app.buttons["household.join.useLink"].isEnabled)
        app.buttons["household.join.useLink"].tap()
        XCTAssertTrue(app.staticTexts["Join Typed House?"].waitForExistence(timeout: 6))
        app.buttons["household.join.close"].tap()
    }

    /// Household P3 (prompt 158): the pet card leads Today, its screen shows mood and pause, and the
    /// weekly recap opens from Week.
    func testHousePetScreenAndRecap() {
        openHousehold()
        app.buttons["household.empty.starter"].tap()
        let pet = app.buttons["household.pet"]
        XCTAssertTrue(pet.waitForExistence(timeout: 4), "the house pet leads Today")
        XCTAssertTrue(pet.label.contains("Biscuit"), pet.label)
        pet.tap()
        XCTAssertTrue(app.staticTexts["household.pet.mood"].waitForExistence(timeout: 4))
        let pause = app.switches["household.pet.pause"]
        XCTAssertTrue(pause.waitForExistence(timeout: 4))
        pause.switches.firstMatch.exists ? pause.switches.firstMatch.tap() : pause.tap()
        XCTAssertTrue(app.staticTexts["Dozing while you're away"].waitForExistence(timeout: 4), "paused: the pet dozes")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        app.segmentedControls["household.section"].buttons["Week"].tap()
        let recap = app.buttons["household.week.recap"]
        XCTAssertTrue(recap.waitForExistence(timeout: 4))
        recap.tap()
        XCTAssertTrue(app.staticTexts["household.recap.total"].waitForExistence(timeout: 4), "the recap sheet")
        app.buttons["household.recap.close"].tap()
    }

    /// Household P4 (prompt 159): start a power hour, tick a chore, see the count, end it.
    func testPowerHourStartCountAndEnd() {
        openHousehold()
        app.buttons["household.empty.starter"].tap()
        let start = app.buttons["household.powerHour.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 4))
        start.tap()
        app.buttons["household.powerHour.go"].tap()
        let count = app.staticTexts["household.powerHour.count"]
        XCTAssertTrue(count.waitForExistence(timeout: 4), "the banner replaces the start button")
        XCTAssertEqual(count.label, "0 of 10 chores")

        let check = app.buttons["household.check.Dishes"]
        var tries = 0
        while !check.isHittable && tries < 4 { app.swipeUp(); tries += 1 }
        check.tap()
        tries = 0
        while !count.isHittable && tries < 4 { app.swipeDown(); tries += 1 }
        XCTAssertTrue(app.staticTexts["1 of 10 chores"].waitForExistence(timeout: 4), "the tick counts")

        app.buttons["household.powerHour.end"].tap()
        XCTAssertTrue(app.buttons["household.powerHour.start"].waitForExistence(timeout: 4), "ended")
    }
}
