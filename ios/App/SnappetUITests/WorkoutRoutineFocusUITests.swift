import XCTest

/// UI coverage for the routine-play changes of prompts 342–343:
/// - the **full-screen hold timer** ("Start timer" on a simple timed exercise): Start, Pause, Resume, Stop & log;
/// - **routine focus mode**: a routine opens on one drill with no rail of exercise tabs, "Normal view" brings
///   the pager back and the nav's focus button returns; a test launch without `-uiTestRoutineFocus` still
///   opens a routine on the pager;
/// - the **Order & sets** quick edit on a routine's detail: move a block, save, and it is still moved.
///
/// Fresh in-memory store every launch. Waits are on conditions, not on time (conventions, prompt 267).
final class WorkoutRoutineFocusUITests: XCTestCase {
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

    private var railChips: XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'freeform.rail.'"))
    }

    /// Apps → the Gym Tracker's home.
    private func openWorkoutTracker() {
        XCTAssertTrue(app.tabBars.buttons["Apps"].waitForExistence(timeout: 15))
        app.tabBars.buttons["Apps"].tap()
        let card = app.buttons["moduleCard.workout-log"]
        XCTAssertTrue(card.waitForExistence(timeout: 10), "the workout module card should be in the App Library")
        card.tap()
        XCTAssertTrue(app.buttons["workout.quickStart"].waitForExistence(timeout: 10),
                      "the Gym Tracker home should open")
    }

    /// Routines → the first routine's detail (a starter routine on a fresh store).
    private func openFirstRoutineDetail() {
        let routines = app.segmentedControls.buttons["Routines"]
        XCTAssertTrue(routines.waitForExistence(timeout: 10))
        routines.tap()
        let row = app.buttons.matching(identifier: "routineRow").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "a starter routine should be listed")
        XCTAssertTrue(app.tap(row, until: app.buttons["Start Workout"], timeout: 8),
                      "the routine's detail should open")
    }

    // MARK: - The full-screen hold timer (prompt 342)

    func testFullScreenTimerPausesResumesAndLogs() {
        app.launchOnTestStore()
        openWorkoutTracker()
        XCTAssertTrue(app.startQuickSession(), "the Quick Session should open")

        // Timed exercise → the seeded "Free hold" (an open count-up, so nothing ends the set but Stop & log).
        app.tapWhenReady(app.buttons["freeform.addExercise"])
        app.tapWhenReady(app.buttons["Timed exercise"])
        app.tapWhenReady(app.buttons["timed.suggested.seed.freehold"])

        // The page's main button is Start timer; Add set (the half-height sheet) is still there.
        let startTimer = app.buttons["freeform.startTimer"]
        XCTAssertTrue(startTimer.waitForExistence(timeout: 10), "a simple timed exercise should offer Start timer")
        XCTAssertTrue(app.buttons["freeform.addSet"].exists, "Add set should still be offered")
        let start = app.buttons["holdTimer.start"]
        XCTAssertTrue(app.tap(startTimer, until: start, timeout: 8), "Start timer should open the full-screen timer")
        snap("01-timer-ready")
        XCTAssertFalse(app.segmentedControls["logset.durationMode"].exists,
                       "the full-screen timer is not the log sheet")

        // Start → running: Pause and Stop & log.
        let pause = app.buttons["holdTimer.pause"]
        XCTAssertTrue(app.tap(start, until: pause, timeout: 8), "Start should begin the run")
        XCTAssertTrue(pause.waitUntilLabel("Pause"), "a running timer offers Pause")
        XCTAssertTrue(app.buttons["holdTimer.stop"].exists, "a running timer offers Stop & log")

        // Let it run past two seconds so the frozen readout is not 0:00, then pause: the time stops.
        let time = app.staticTexts["holdTimer.time"]
        XCTAssertTrue(time.waitUntil(NSPredicate(format: "label != '0:00' AND label != '0:01'")),
                      "the timer should count up")
        pause.tap()
        XCTAssertTrue(pause.waitUntilLabel("Resume"), "Pause should flip the control to Resume")
        let frozen = time.label
        snap("02-timer-paused")
        sleep(2)   // real time passes; a paused timer must not move
        XCTAssertEqual(time.label, frozen, "a paused timer keeps its time")

        // Resume → running again, then Stop & log closes the timer and logs the set.
        pause.tap()
        XCTAssertTrue(pause.waitUntilLabel("Pause"), "Resume should run the timer again")
        app.buttons["holdTimer.stop"].tap()
        XCTAssertTrue(start.waitForNonExistence(timeout: 8) && pause.waitForNonExistence(timeout: 8),
                      "Stop & log should close the full-screen timer")
        let row = app.descendants(matching: .any).matching(identifier: "freeform.setRow").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the timed set should be logged")
        snap("03-logged")
    }

    // MARK: - Routine focus mode (prompt 343)

    func testARoutineOpensInFocusModeAndSwitchesToTheNormalViewAndBack() {
        app.launchArguments += ["-uiTestRoutineFocus"]
        app.launchOnTestStore()
        openWorkoutTracker()
        openFirstRoutineDetail()
        let exit = app.buttons["focus.exit"]
        XCTAssertTrue(app.tap(app.buttons["Start Workout"], until: exit, timeout: 10),
                      "a routine should open in focus mode")
        snap("01-focus")
        XCTAssertTrue(app.staticTexts["focus.drillName"].exists, "focus mode names the drill")
        let position = app.staticTexts["focus.position"]
        XCTAssertTrue(position.label.hasPrefix("Drill 1 of "), position.label)
        XCTAssertEqual(railChips.count, 0, "focus mode hides the rail of exercise tabs")
        XCTAssertFalse(app.buttons["freeform.addExercise"].exists, "focus mode hides the dock")

        // › steps to the next drill.
        app.buttons["focus.next"].tap()
        XCTAssertTrue(position.waitUntil(NSPredicate(format: "label BEGINSWITH 'Drill 2 of '")), position.label)

        // Normal view: the pager, on the same drill, with its rail and dock.
        exit.tap()
        XCTAssertTrue(app.buttons["freeform.addExercise"].waitForExistence(timeout: 8),
                      "Normal view should bring the pager back")
        XCTAssertGreaterThan(railChips.count, 0, "the pager shows the rail")
        snap("02-normal-view")

        // …and the nav's focus button returns to focus mode.
        XCTAssertTrue(app.tap(app.buttons["freeform.focus"], until: exit, timeout: 8),
                      "the focus button should return to focus mode")
        XCTAssertTrue(position.waitUntil(NSPredicate(format: "label BEGINSWITH 'Drill 2 of '")), position.label)
    }

    /// Leaving a drill while its inline timer runs asks about the run; it is not thrown away.
    func testLeavingARunningTimerInFocusModeAsksAndLogsIt() {
        app.launchArguments += ["-uiTestRoutineFocus"]
        app.launchOnTestStore()
        openWorkoutTracker()
        openFirstRoutineDetail()
        let exit = app.buttons["focus.exit"]
        XCTAssertTrue(app.tap(app.buttons["Start Workout"], until: exit, timeout: 10),
                      "a routine should open in focus mode")
        let stop = app.buttons["holdTimer.stop"]
        XCTAssertTrue(app.tap(app.buttons["holdTimer.start"], until: stop, timeout: 8), "Start should begin the run")
        XCTAssertTrue(app.staticTexts["holdTimer.time"].waitUntil(NSPredicate(format: "label != '1:00'")))

        let log = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Log ' AND label ENDSWITH 'and go on'")).firstMatch
        XCTAssertTrue(app.tap(exit, until: log, timeout: 8), "leaving a running timer should ask first")
        snap("01-leave-running-timer")
        log.tap()
        XCTAssertTrue(app.buttons["freeform.addExercise"].waitForExistence(timeout: 8), "then go to the normal view")
        let row = app.descendants(matching: .any).matching(identifier: "freeform.setRow").firstMatch
        app.scrollIntoView(row)
        XCTAssertTrue(row.exists, "the run should be logged as a set")
    }

    /// Prompt 348: a set can be filmed without leaving focus mode, but not over a run on the inline timer.
    func testFocusModeOffersRecordAndHoldsItWhileTheTimerRuns() {
        app.launchArguments += ["-uiTestRoutineFocus"]
        app.launchOnTestStore()
        openWorkoutTracker()
        openFirstRoutineDetail()
        let exit = app.buttons["focus.exit"]
        XCTAssertTrue(app.tap(app.buttons["Start Workout"], until: exit, timeout: 10),
                      "a routine should open in focus mode")
        let record = app.buttons["focus.record"]
        app.scrollIntoView(record)
        XCTAssertTrue(record.exists, "focus mode should offer Record under the drill")

        let stop = app.buttons["holdTimer.stop"]
        XCTAssertTrue(app.tap(app.buttons["holdTimer.start"], until: stop, timeout: 8), "Start should begin the run")
        app.scrollIntoView(record)
        let notice = app.staticTexts["focus.recordNotice"]
        XCTAssertTrue(app.tap(record, until: notice, timeout: 8), "Record should say why it waits")
        XCTAssertTrue(notice.label.hasPrefix("The timer is running."), notice.label)
        XCTAssertTrue(exit.exists, "the camera did not open over the running timer")
        snap("01-record-waits-for-timer")
    }

    // MARK: - Record while timing (prompt 350)

    /// A count-up drill: Record a set shows the set's timer on the camera, and Stop & log logs one set.
    func testRecordingACountUpDrillTimesItOnTheCameraAndLogsOneSet() {
        app.launchArguments += ["-uiTestFakeCamera"]
        app.launchOnTestStore()
        openWorkoutTracker()
        XCTAssertTrue(app.startQuickSession(), "the Quick Session should open")
        app.tapWhenReady(app.buttons["freeform.addExercise"])
        app.tapWhenReady(app.buttons["Timed exercise"])
        app.tapWhenReady(app.buttons["timed.suggested.seed.freehold"])

        let record = app.buttons["freeform.page.record"]
        XCTAssertTrue(record.waitForExistence(timeout: 10), "the page should offer Record")
        app.scrollIntoView(record)
        let shutter = app.buttons["camera.shutter"]
        XCTAssertTrue(app.tap(record, until: shutter, timeout: 10), "Record should open the camera")
        let digits = app.staticTexts["camera.setTimer"]
        let caption = app.staticTexts["camera.setTimer.caption"]
        XCTAssertTrue(digits.waitForExistence(timeout: 5), "a timed drill shows its timer on the camera")
        XCTAssertEqual(digits.label, "0:00")
        XCTAssertEqual(caption.label, "Counts up when you record")
        snap("01-camera-count-up-ready")

        shutter.tap()
        XCTAssertTrue(digits.waitUntil(NSPredicate(format: "label != '0:00'"), timeout: 8), "the timer runs with the recording")
        XCTAssertEqual(caption.label, "Stop to log the set")
        app.buttons["camera.stopAndLog"].tap()

        XCTAssertTrue(record.waitForExistence(timeout: 10), "Stop & log should close the camera")
        // The chip's text: one per logged set (its tick icon carries the same identifier).
        let rows = app.staticTexts.matching(identifier: "freeform.setRow")
        app.scrollIntoView(rows.firstMatch)
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 8), "the set should be logged")
        XCTAssertEqual(rows.count, 1, "one effort is one set")
    }

    /// A count-down drill in focus mode: the recording ends by itself at zero and the set is logged.
    func testRecordingACountDownDrillStopsAtZeroAndLogsIt() {
        app.launchArguments += ["-uiTestRoutineFocus", "-uiTestFakeCamera"]
        app.launchOnTestStore()
        openWorkoutTracker()
        openFirstRoutineDetail()
        let exit = app.buttons["focus.exit"]
        XCTAssertTrue(app.tap(app.buttons["Start Workout"], until: exit, timeout: 10),
                      "a routine should open in focus mode")
        let record = app.buttons["focus.record"]
        app.scrollIntoView(record)
        let shutter = app.buttons["camera.shutter"]
        XCTAssertTrue(app.tap(record, until: shutter, timeout: 10), "Record should open the camera")
        let digits = app.staticTexts["camera.setTimer"]
        XCTAssertTrue(digits.waitForExistence(timeout: 5), "a timed drill shows its count-down on the camera")
        XCTAssertEqual(digits.label, "1:00")
        XCTAssertEqual(app.staticTexts["camera.setTimer.caption"].label, "Starts when you record")

        shutter.tap()
        XCTAssertTrue(digits.waitUntil(NSPredicate(format: "label != '1:00'"), timeout: 8), "the count-down runs")
        snap("01-camera-count-down-running")
        // Nothing is tapped: at zero the recording stops and the camera closes.
        // (focus.exit also exists under the camera's cover, so the shutter going is the sign.)
        XCTAssertTrue(shutter.waitUntil(NSPredicate(format: "exists == false"), timeout: 80),
                      "the camera should close by itself at zero")
        XCTAssertTrue(exit.waitForExistence(timeout: 8))
        // The set met the drill's plan, so focus may have moved on (after any rest): step back to the drill
        // that was filmed before looking for its set.
        let position = app.staticTexts["focus.position"]
        if position.waitUntil(NSPredicate(format: "label BEGINSWITH 'Drill 2 of '"), timeout: 6) {
            app.buttons["focus.prev"].tap()
            XCTAssertTrue(position.waitUntil(NSPredicate(format: "label BEGINSWITH 'Drill 1 of '")), position.label)
        }

        exit.tap()
        XCTAssertTrue(app.buttons["freeform.addExercise"].waitForExistence(timeout: 8), "Normal view")
        let rows = app.staticTexts.matching(identifier: "freeform.setRow")
        app.scrollIntoView(rows.firstMatch)
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 8), "the set should be logged at zero")
        XCTAssertEqual(rows.count, 1, "one effort is one set")
        XCTAssertEqual(rows.firstMatch.label, "1:00", "a count-down that ran out logs its target")
    }

    /// Filming an extra set on a drill whose plan is met: focus mode must stay on the drill until the camera
    /// has closed and the set is logged. Moving on would take the camera away with the drill.
    func testRecordingOnAFinishedDrillKeepsTheCameraOpenAndLogsTheSet() {
        app.launchArguments += ["-uiTestRoutineFocus", "-uiTestFakeCamera"]
        app.launchOnTestStore()
        openWorkoutTracker()
        openFirstRoutineDetail()
        let exit = app.buttons["focus.exit"]
        XCTAssertTrue(app.tap(app.buttons["Start Workout"], until: exit, timeout: 10),
                      "a routine should open in focus mode")

        // Meet the first drill's plan (one set); focus moves on, and ‹ goes back to it.
        let stop = app.buttons["holdTimer.stop"]
        XCTAssertTrue(app.tap(app.buttons["holdTimer.start"], until: stop, timeout: 8), "Start should begin the run")
        XCTAssertTrue(app.staticTexts["holdTimer.time"].waitUntil(NSPredicate(format: "label != '1:00'")))
        stop.tap()
        let position = app.staticTexts["focus.position"]
        XCTAssertTrue(position.waitUntil(NSPredicate(format: "label BEGINSWITH 'Drill 2 of '")), position.label)
        app.buttons["focus.prev"].tap()
        XCTAssertTrue(position.waitUntil(NSPredicate(format: "label BEGINSWITH 'Drill 1 of '")), position.label)

        let record = app.buttons["focus.record"]
        app.scrollIntoView(record)
        let shutter = app.buttons["camera.shutter"]
        XCTAssertTrue(app.tap(record, until: shutter, timeout: 10), "Record should open the camera")
        XCTAssertFalse(shutter.waitUntil(NSPredicate(format: "exists == false"), timeout: 4),
                       "the camera stays open on a finished drill")
        snap("01-camera-on-a-finished-drill")

        shutter.tap()
        let digits = app.staticTexts["camera.setTimer"]
        XCTAssertTrue(digits.waitUntil(NSPredicate(format: "label != '1:00'"), timeout: 8), "the count-down runs")
        app.buttons["camera.stopAndLog"].tap()
        XCTAssertTrue(shutter.waitUntil(NSPredicate(format: "exists == false"), timeout: 10),
                      "Stop & log should close the camera")

        // Focus moves on once the set is logged; both sets are on the first drill.
        XCTAssertTrue(position.waitUntil(NSPredicate(format: "label BEGINSWITH 'Drill 2 of '")), position.label)
        app.buttons["focus.prev"].tap()
        XCTAssertTrue(position.waitUntil(NSPredicate(format: "label BEGINSWITH 'Drill 1 of '")), position.label)
        exit.tap()
        XCTAssertTrue(app.buttons["freeform.addExercise"].waitForExistence(timeout: 8), "Normal view")
        let rows = app.staticTexts.matching(identifier: "freeform.setRow")
        app.scrollIntoView(rows.firstMatch)
        XCTAssertTrue(rows.element(boundBy: 1).waitForExistence(timeout: 8), "the filmed set should be logged")
        XCTAssertEqual(rows.count, 2, "one timed set and one filmed set")
    }

    func testATestLaunchWithoutTheFocusArgumentOpensARoutineOnThePager() {
        app.launchOnTestStore()
        openWorkoutTracker()
        openFirstRoutineDetail()
        XCTAssertTrue(app.tap(app.buttons["Start Workout"], until: app.buttons["freeform.addExercise"], timeout: 10),
                      "without -uiTestRoutineFocus a routine opens on the pager")
        XCTAssertFalse(app.buttons["focus.exit"].exists)
        XCTAssertTrue(app.buttons["freeform.focus"].exists, "the pager offers focus mode")
    }

    // MARK: - Order & sets (prompt 343)

    func testOrderAndSetsMovesABlockAndKeepsItMoved() {
        app.launchOnTestStore()
        openWorkoutTracker()
        openFirstRoutineDetail()

        let save = app.buttons["quickEdit.save"]
        XCTAssertTrue(app.tap(app.buttons["routine.quickEdit"], until: save, timeout: 8),
                      "Order & sets should open from the routine's detail")
        let names = app.staticTexts.matching(identifier: "quickEdit.name")
        XCTAssertTrue(names.element(boundBy: 1).waitForExistence(timeout: 8), "the routine should list its blocks")
        let first = names.element(boundBy: 0).label
        let second = names.element(boundBy: 1).label
        snap("01-order-and-sets")

        // Move the first block down: the second is now first.
        app.buttons.matching(identifier: "quickEdit.down").element(boundBy: 0).tap()
        XCTAssertTrue(names.element(boundBy: 0).waitUntilLabel(second), "the second block should move up")
        XCTAssertEqual(names.element(boundBy: 1).label, first)

        // One more set on what is now the first block.
        let count = app.staticTexts.matching(identifier: "quickEdit.count").element(boundBy: 0)
        let before = count.label
        app.buttons.matching(identifier: "quickEdit.plus").element(boundBy: 0).tap()
        XCTAssertTrue(count.waitUntil(NSPredicate(format: "label != %@", before)), "＋ should change the set count")
        let after = count.label

        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 8), "Save should close the sheet")

        // Open it again: the order and the count were saved.
        XCTAssertTrue(app.tap(app.buttons["routine.quickEdit"], until: save, timeout: 8))
        XCTAssertTrue(names.element(boundBy: 0).waitUntilLabel(second), "the saved routine keeps the new order")
        XCTAssertEqual(app.staticTexts.matching(identifier: "quickEdit.count").element(boundBy: 0).label, after)
        snap("02-saved")
    }
}
