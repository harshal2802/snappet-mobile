import XCTest

/// UI coverage for the **"Add a climb" follow-up** (prompt 81): the optional **Setter** field, the optional
/// **Photos** attach control, and the **"Log a previous climb"** re-log picker that surfaces the user's
/// distinct past climbs and prefills the form on selection.
///
/// Drives the real path — Quick Start → tap Climbing → confirm the Setter field + Photos attach affordance
/// are present in the Add-a-climb sheet → log a first climb (V3 "Cave Project", setter "Alex H.") → reopen
/// the sheet → expand "Log a previous climb" → pick the first row → assert the form prefilled (grade V3,
/// name + setter) → "Add climb" → assert a SECOND climb card now exists (a re-log is a brand-new climb, not
/// a mutation of history).
///
/// Fresh-store launch like the rest of SnappetUITests so the run never inherits a leftover active session.
final class PreviousClimbSetterPhotosTests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
        // `-uiTestClimbPhotoStub`: the attach control presents a stand-in for the system Photos picker (which
        // XCUITest cannot drive), from the same sheet as the real one.
        app.launchArguments += ["-uiTestFreshStore", "-uiTestClimbPhotoStub"]
        app.launchOnTestStore()
    }

    private func snap(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name; a.lifetime = .keepAlways; add(a)
    }

    /// Apps → Workout dashboard → Quick Start, landing in the routineless freeform player.
    private func openFreeformPlayer() {
        XCTAssertTrue(app.tabBars.buttons["Apps"].waitForExistence(timeout: 8))
        app.tabBars.buttons["Apps"].tap()
        let card = app.buttons["moduleCard.workout-log"]
        XCTAssertTrue(card.waitForExistence(timeout: 8), "the workout module card should be in the App Library")
        card.tap()
        let quick = app.buttons["workout.quickStart"]
        XCTAssertTrue(quick.waitForExistence(timeout: 6), "Quick Start should be on the dashboard")
        quick.tap()
        XCTAssertTrue(app.staticTexts["overallWorkoutTimer"].waitForExistence(timeout: 8)
            || app.otherElements["overallWorkoutTimer"].waitForExistence(timeout: 2),
            "the freeform player should open")
    }

    /// Open the add-exercise menu and tap "Climbing" (which presents the "Add a climb" sheet).
    private func tapAddClimbingMenuItem() {
        let menu = app.buttons["freeform.addExercise"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5), "Add exercise menu should exist")
        menu.tap()
        let opt = app.buttons["Climbing"]
        XCTAssertTrue(opt.waitForExistence(timeout: 4), "menu item Climbing should appear")
        opt.tap()
    }

    private func typeIn(_ field: XCUIElement, _ text: String) {
        XCTAssertTrue(field.waitForExistence(timeout: 4), "field should exist before typing")
        field.tap()
        field.typeText(text)
    }

    /// Tap any element matching `id` (robust to which trait SwiftUI exposes a control as).
    private func tapAny(_ id: String, timeout: TimeInterval = 5) {
        let el = app.descendants(matching: .any).matching(identifier: id).firstMatch
        XCTAssertTrue(el.waitForExistence(timeout: timeout), "\(id) should exist")
        el.tap()
    }

    /// Swipe the sheet up until an element matching `id` is in the tree (a SwiftUI `Form` renders
    /// off-screen sections lazily, so lower sections aren't queryable until scrolled near).
    @discardableResult
    private func revealElement(_ id: String, tries: Int = 5) -> XCUIElement {
        let el = app.descendants(matching: .any).matching(identifier: id).firstMatch
        var n = 0
        while !el.exists && n < tries { app.swipeUp(); n += 1 }
        return el
    }

    func testSetterPhotosAndReLogAPreviousClimb() {
        openFreeformPlayer()

        // 1) The Add-a-climb sheet now offers a Setter field and a Photos attach affordance (ADD mode).
        tapAddClimbingMenuItem()
        XCTAssertTrue(app.segmentedControls["addClimb.type"].waitForExistence(timeout: 6),
                      "the Add-a-climb sheet should present a TYPE picker")
        XCTAssertTrue(app.textFields["addClimb.setter"].waitForExistence(timeout: 4),
                      "the sheet should offer an optional Setter field")

        // Enter the climb identity (top/mid of the form): grade V3, name, setter.
        app.buttons["addClimb.rung.V3"].tap()
        XCTAssertEqual(app.staticTexts["addClimb.gradeValue"].label, "V3")
        typeIn(app.textFields["addClimb.name"], "Cave Project\n")   // \n dismisses the keyboard so the
        typeIn(app.textFields["addClimb.setter"], "Alex H.\n")      // next (lower) field re-renders in the Form
        snap("01-add-sheet-setter")

        // The Photos attach affordance lives lower in the form — scroll to reveal it (ADD mode).
        XCTAssertTrue(revealElement("addClimb.attachPhoto").exists,
                      "the sheet should offer a Photos attach affordance (ADD mode)")
        snap("02-photos-affordance")

        // "Add & log first attempt" (now in view after scrolling) → opens the inline outcome strip.
        let addAndLog = app.buttons["addClimb.addAndLog"]
        XCTAssertTrue(addAndLog.waitForExistence(timeout: 4), "the prominent CTA should be present")
        addAndLog.tap()
        let sent = app.buttons["freeform.outcome.sent"]
        XCTAssertTrue(sent.waitForExistence(timeout: 6), "the new card should open its inline outcome strip")
        sent.tap()
        sleep(1); snap("02-first-climb-logged")

        // 2) Reopen the sheet — the just-logged climb is now a "previous climb" (derived from this session).
        tapAddClimbingMenuItem()
        XCTAssertTrue(app.segmentedControls["addClimb.type"].waitForExistence(timeout: 6),
                      "the Add-a-climb sheet should reopen")
        // Expand "Log a previous climb" → its search + a row should appear.
        tapAny("addClimb.previousDisclosure")
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "addClimb.previousSearch")
            .firstMatch.waitForExistence(timeout: 4), "expanding should reveal the search field")
        let row = app.descendants(matching: .any).matching(identifier: "addClimb.previousRow.0").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 4), "the previous climb should appear as a row")
        snap("03-previous-list")

        // 3) Selecting it prefills the whole form (grade, name, setter) for a fresh re-log.
        row.tap()
        XCTAssertEqual(app.staticTexts["addClimb.gradeValue"].label, "V3",
                       "selecting a previous climb prefills its grade")
        XCTAssertEqual(app.textFields["addClimb.name"].value as? String, "Cave Project",
                       "selecting a previous climb prefills its name")
        XCTAssertEqual(app.textFields["addClimb.setter"].value as? String, "Alex H.",
                       "selecting a previous climb prefills its setter (the setter round-trips)")
        snap("04-prefilled")

        // Commit as a brand-new climb (not an edit) → a SECOND "Cave Project" card now exists.
        // "Add climb" sits at the bottom of the form — scroll to reveal it.
        let addBtn = revealElement("addClimb.add")
        XCTAssertTrue(addBtn.exists, "the 'Add climb' CTA should be present")
        addBtn.tap()
        // The pager auto-advances to the new climb's page; its title reads the re-logged name…
        let name = app.staticTexts["freeform.climbName"]
        XCTAssertTrue(name.waitForExistence(timeout: 6),
                      "re-logging a previous climb should land on the new climb's page")
        XCTAssertEqual(name.label, "Cave Project", "the re-logged climb keeps the previous climb's name")
        // …and the rail now has 2 exercise chips (overview · climb · climb · add = 4 chips), proving a
        // second distinct climb exists rather than the first being mutated (pager, prompt 109).
        let chips = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'freeform.rail.'"))
        XCTAssertGreaterThanOrEqual(chips.count, 4, "two climb chips should now be on the rail")
        snap("05-relogged-second-card")
    }

    // MARK: - One tap opens the photo picker, and it stays open (prompt 342)

    private func any(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    /// Quick Start → Climbing → the Add-a-climb sheet, ready for input.
    private func openAddClimbSheet() {
        openFreeformPlayer()
        tapAddClimbingMenuItem()
        XCTAssertTrue(app.segmentedControls["addClimb.type"].waitForExistence(timeout: 6),
                      "the Add-a-climb sheet should present a TYPE picker")
    }

    /// Scroll the form until the attach control can take a tap (it sits at the bottom, above the pinned buttons).
    private func attachControl() -> XCUIElement {
        let attach = revealElement("addClimb.attachPhoto")
        XCTAssertTrue(attach.exists, "the sheet should offer the Photos attach control")
        var n = 0
        while !attach.isHittable && n < 4 { app.swipeUp(); n += 1 }
        return attach
    }

    /// ONE tap on the attach control, then: the picker is up, it is still up `hold` seconds later (the session
    /// screen behind the sheet redraws about once a second, so this outlasts a few redraws), and it has appeared
    /// `opens` times in this launch. A picker that closes and comes back would count twice.
    private func tapAttachOnce(expectingOpens opens: Int, hold: TimeInterval = 3, step: String) {
        let attach = attachControl()
        print("ADD-CLIMB-PHOTO \(step): keyboard up at the tap = \(app.keyboards.firstMatch.exists), hittable = \(attach.isHittable)")
        attach.tap()
        let stub = any("addClimb.photoPicker.stub")
        let appeared = stub.waitForExistence(timeout: 5)
        print("ADD-CLIMB-PHOTO \(step): picker appeared after one tap = \(appeared)")
        XCTAssertTrue(appeared, "\(step): one tap should open the photo picker")
        Thread.sleep(forTimeInterval: hold)
        snap("picker-\(step)")
        print("ADD-CLIMB-PHOTO \(step): picker still up after \(hold)s = \(stub.exists), opens = \(any("addClimb.photoPicker.opens").label)")
        XCTAssertTrue(stub.exists, "\(step): the photo picker should stay open after one tap")
        XCTAssertEqual(any("addClimb.photoPicker.opens").label, "\(opens)",
                       "\(step): the picker should open exactly once per tap")
    }

    /// The reported bug: tapping the attach control made the picker flicker and it took a second tap. One tap
    /// must open it and keep it open — for the first photo and for "Attach more photos" — and closing it must
    /// leave the form as it was.
    func testOneTapOpensThePhotoPickerAndItStays() {
        openAddClimbSheet()
        app.buttons["addClimb.rung.V3"].tap()
        XCTAssertEqual(app.staticTexts["addClimb.gradeValue"].label, "V3")

        // 1) No photo yet: one tap.
        tapAttachOnce(expectingOpens: 1, step: "first-photo")
        any("addClimb.photoPicker.sample").tap()
        XCTAssertTrue(any("addClimb.photoPicker.stub").waitForNonExistence(timeout: 5),
                      "picking a photo should close the picker")
        XCTAssertTrue(any("addClimb.photo.0").waitForExistence(timeout: 4), "the picked photo should be in the strip")

        // 2) With a photo in the strip ("Attach more photos"): still one tap.
        tapAttachOnce(expectingOpens: 2, step: "more-photos")
        any("addClimb.photoPicker.cancel").tap()
        XCTAssertTrue(any("addClimb.photoPicker.stub").waitForNonExistence(timeout: 5),
                      "Cancel should close the picker")

        // 3) The form behind is as it was: the grade, and the one photo.
        XCTAssertTrue(any("addClimb.photo.0").exists, "cancelling should keep the photo already picked")
        XCTAssertFalse(any("addClimb.photo.1").exists, "cancelling should add no photo")
        for _ in 0..<4 where !app.staticTexts["addClimb.gradeValue"].exists { app.swipeDown() }
        XCTAssertEqual(app.staticTexts["addClimb.gradeValue"].label, "V3",
                       "opening and closing the picker should not reset the form")
    }

    /// The same single tap straight after typing, with the keyboard still up where the control is reachable
    /// above it (presenting a sheet puts the keyboard away and re-lays-out the form under it).
    func testOneTapOpensThePhotoPickerAfterTyping() {
        openAddClimbSheet()
        typeIn(app.textFields["addClimb.setter"], "Alex H.")   // no return: the keyboard stays up
        tapAttachOnce(expectingOpens: 1, step: "after-typing")
        any("addClimb.photoPicker.cancel").tap()
        XCTAssertTrue(any("addClimb.photoPicker.stub").waitForNonExistence(timeout: 5),
                      "Cancel should close the picker")
        for _ in 0..<4 where !app.textFields["addClimb.setter"].exists { app.swipeDown() }
        XCTAssertEqual(app.textFields["addClimb.setter"].value as? String, "Alex H.",
                       "opening and closing the picker should keep what was typed")
    }

    /// EXPERIMENT (not kept): the real system picker, with Photos access answered at launch. Observation only.
    func testEXPERIMENTRealPickerObservation() {
        app.terminate()
        app = XCUIApplication()
        app.launchArguments += ["-uiTestFreshStore", "-uiTestRequestPhotosAccess"]
        app.launchOnTestStore()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let labels = ["Allow Full Access", "Allow Access to All Photos", "Allow Full Library Access"]
        let deadline = Date().addingTimeInterval(40)
        var answered = false
        while Date() < deadline && !answered {
            for l in labels where springboard.buttons[l].exists {
                springboard.buttons[l].tap(); answered = true
                print("ADD-CLIMB-PHOTO real: answered the Photos dialog with \(l)")
                break
            }
            if !answered { Thread.sleep(forTimeInterval: 0.5) }
        }
        print("ADD-CLIMB-PHOTO real: Photos dialog answered = \(answered)")
        Thread.sleep(forTimeInterval: 2)
        openAddClimbSheet()
        for round in 1...2 {
            let attach = attachControl()
            print("ADD-CLIMB-PHOTO real round \(round): before tap hittable = \(attach.isHittable)")
            attach.tap()
            for tick in 0..<12 {
                Thread.sleep(forTimeInterval: 0.5)
                let dialog = labels.contains { springboard.buttons[$0].exists }
                print("ADD-CLIMB-PHOTO real round \(round) t=\(Double(tick + 1) * 0.5)s: attach exists = \(attach.exists), hittable = \(attach.exists && attach.isHittable), cancel = \(app.buttons["Cancel"].exists), navBars = \(app.navigationBars.allElementsBoundByIndex.map(\.identifier)), system dialog = \(dialog)")
                if dialog { for l in labels where springboard.buttons[l].exists { springboard.buttons[l].tap() } }
            }
            snap("real-picker-round-\(round)")
            // Close whatever is on top by dragging it down from its upper part.
            let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12))
            top.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
            Thread.sleep(forTimeInterval: 2)
            print("ADD-CLIMB-PHOTO real round \(round): after drag-down attach exists = \(attach.exists), type picker exists = \(app.segmentedControls["addClimb.type"].exists)")
            if !app.segmentedControls["addClimb.type"].exists { break }
        }
    }
}
