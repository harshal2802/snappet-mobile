import XCTest

/// UI coverage for **racket recording** (prompt 244, issue #438 step 1): the recording mode chosen in setup, the
/// storage check, and record everything for a drill (camera → countdown → block → rest → review) and for a match
/// (RecordAll → Stop and split → the saved placeholder). The simulator has no camera: `-uiTestFakeCamera` runs the
/// recorder as a stand-in, so the screens and the state machine run end to end without a device.
final class RacketRecordingUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += ["-uiTestFreshStore", "-uiTestFakeCamera"]
        app.launchEnvironment["SNAPPET_FAKE_CAMERA"] = "1"
        app.launchOnTestStore()
    }

    /// Values that settle after the step that set them (a busy Mac shows the old one for a moment; prompt 328).
    private static var selected: NSPredicate { NSPredicate(format: "exists == true AND isSelected == true") }
    private static var recording: NSPredicate { NSPredicate(format: "exists == true AND label BEGINSWITH 'Recording'") }

    private func any(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    /// Forms are lazy: a row below the fold isn't in the hierarchy until it's scrolled to.
    private func tapWhenHittable(_ el: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        app.tapWhenReady(el, file: file, line: line)
    }

    private func openRacketSetup() {
        XCTAssertTrue(app.tabBars.buttons["Apps"].waitForExistence(timeout: UITestWait.ceiling))
        app.tabBars.buttons["Apps"].tap()
        let card = app.buttons["moduleCard.workout-log"]
        XCTAssertTrue(card.waitForExistence(timeout: UITestWait.ceiling))
        card.tap()
        let quick = app.buttons["workout.quickStart"]
        XCTAssertTrue(quick.waitForExistence(timeout: UITestWait.ceiling))
        quick.tap()
        tapWhenHittable(app.buttons["freeform.cardRacket"])
        let tt = app.buttons["racket.sport.tableTennis"]
        XCTAssertTrue(tt.waitForExistence(timeout: UITestWait.ceiling), "the sport picker should open")
        tt.tap()
    }

    private func confirmStop() {
        let confirm = app.buttons.matching(identifier: "racket.rec.confirmStop").firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: UITestWait.ceiling), "stopping is confirmed first")
        confirm.tap()
    }

    func testDrillRecordsEverythingWithBlocksAndRestsMarked() {
        openRacketSetup()
        app.segmentedControls["racket.mode"].buttons["Drill"].tap()
        app.buttons["racket.next"].tap()
        let drill = app.buttons["racket.drill"].firstMatch
        XCTAssertTrue(drill.waitForExistence(timeout: UITestWait.ceiling))
        drill.tap()

        // Plan + recording (M1: no "split later" for a drill). First time: choose practising and focus.
        let everything = app.buttons["racket.recording.everything"]
        XCTAssertTrue(everything.waitForExistence(timeout: UITestWait.ceiling), "the drill plan step should show")
        XCTAssertEqual(everything.label, "Everything, rests included")
        everything.tap()
        tapWhenHittable(app.buttons["racket.plan.row.focus"])
        tapWhenHittable(app.buttons["racket.custom.practising.Robot"])
        tapWhenHittable(app.buttons["racket.custom.stroke.Topspin"])
        app.buttons["racket.custom.save"].tap()
        tapWhenHittable(app.buttons["racket.plan.start"])

        // Setup → Storage → Camera (the boards' flow).
        let room = any("racket.storage.room")
        XCTAssertTrue(room.waitForExistence(timeout: UITestWait.ceiling), "the storage check should open")
        XCTAssertTrue(room.label.hasPrefix("Room for about"), room.label)
        app.buttons["racket.storage.continue"].tap()

        // The pro camera (prompt 256), then block 1 (M3: Wait before block 1 goes back here, never to a rest timer).
        let toCountdown = app.buttons["racket.camera.shutter"]
        XCTAssertTrue(toCountdown.waitForExistence(timeout: UITestWait.ceiling), "the drill opens on the camera")
        toCountdown.tap()
        XCTAssertTrue(any("racket.rec.countdown").waitForExistence(timeout: UITestWait.ceiling), "a countdown to block 1")
        app.buttons["racket.rec.wait"].tap()
        XCTAssertTrue(toCountdown.waitForExistence(timeout: UITestWait.ceiling), "Wait goes back to the camera")
        toCountdown.tap()

        // BlockAll: records; Pause stops it (Paused); Resume; End block → RestEverything (recording continues).
        let endBlock = app.buttons["racket.rec.endBlock"]
        XCTAssertTrue(endBlock.waitForExistence(timeout: UITestWait.ceiling), "block 1 should start after the countdown")
        XCTAssertEqual(any("racket.rec.status").label, "● Recording everything")
        app.buttons["racket.rec.pause"].tap()
        XCTAssertTrue(app.buttons["racket.paused.resume"].waitForExistence(timeout: UITestWait.ceiling))
        XCTAssertEqual(any("racket.rec.status").label, "Ⅱ Recording paused")
        app.buttons["racket.paused.resume"].tap()
        XCTAssertTrue(endBlock.waitForExistence(timeout: UITestWait.ceiling))
        endBlock.tap()
        XCTAssertTrue(app.buttons["racket.rec.pauseRest"].waitForExistence(timeout: UITestWait.ceiling), "the rest timer should run")
        XCTAssertEqual(any("racket.rec.phase").label, "Rest")
        XCTAssertEqual(any("racket.rec.status").label, "● Recording everything")
        XCTAssertTrue(app.buttons["racket.rest.more"].exists, "RestEverything: More options")

        // Finish drill → review.
        app.buttons["racket.rec.stop"].tap()
        confirmStop()
        let blocksLine = any("racket.review.blocksLine")
        XCTAssertTrue(blocksLine.waitForExistence(timeout: UITestWait.ceiling), "the drill review should show")
        XCTAssertTrue(app.buttons["racket.review.videos"].exists, "Drill videos")
        app.buttons["racket.review.back"].tap()

        // Back on the drill page: the block is logged and the recording line describes it.
        XCTAssertTrue(any("racket.recording.line").waitForExistence(timeout: UITestWait.ceiling))
        XCTAssertEqual(any("racket.recording.line").label, "1 recording · 1 block part")
    }

    func testMatchRecordsEverythingThenStopsToTheSplitPrompt() {
        openRacketSetup()
        app.segmentedControls["racket.mode"].buttons["Match"].tap()
        app.buttons["racket.next"].tap()
        let opponent = app.textFields["racket.opponent"]
        XCTAssertTrue(opponent.waitForExistence(timeout: UITestWait.ceiling))
        opponent.tap()
        opponent.typeText("Alex\n")
        tapWhenHittable(app.buttons["racket.recording.everything"])
        XCTAssertEqual(app.buttons["racket.recording.everything"].label, "Everything, split later")
        // Match → the pro camera → Storage (prompt 255; the boards' "Set up camera" path).
        tapWhenHittable(app.buttons["racket.match.setUpCamera"])
        let shutter = app.buttons["racket.camera.shutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: UITestWait.ceiling), "Set up camera opens the camera")
        XCTAssertTrue(app.buttons["racket.camera.mode.everything"].waitUntil(Self.selected), "the camera keeps the match's choice")
        shutter.tap()
        XCTAssertTrue(app.buttons["racket.storage.continue"].waitForExistence(timeout: UITestWait.ceiling))
        XCTAssertEqual(app.buttons["racket.storage.cancel"].label, "Back", "TtStorage: Back after setup")
        app.buttons["racket.storage.continue"].tap()

        // RecordAll: recording starts at once; marks count.
        let mark = app.buttons["racket.rec.mark"]
        XCTAssertTrue(mark.waitForExistence(timeout: UITestWait.ceiling), "the match should start recording now")
        XCTAssertTrue(any("racket.rec.status").waitUntil(Self.recording), any("racket.rec.status").label)
        // Device feedback round 1: it opens on the camera (a stand-in here); Dim · Camera · Stats switch it.
        XCTAssertTrue(any("racket.camera.preview").waitForExistence(timeout: UITestWait.ceiling), "the camera view shows while recording")
        XCTAssertTrue(app.buttons["racket.rec.show.camera"].waitUntil(Self.selected), "Camera is the view it opens on")
        app.buttons["racket.rec.show.dim"].tap()
        XCTAssertEqual(any("racket.rec.scoreCaption").label, "Games", "no Watch points yet: the match so far")
        app.buttons["racket.rec.show.stats"].tap()
        XCTAssertFalse(any("racket.camera.preview").exists, "Stats has no camera")
        XCTAssertTrue(any("racket.rec.stats.sessionTime").waitForExistence(timeout: UITestWait.ceiling), "LiveStatsOff: session time")
        XCTAssertEqual(any("racket.rec.stats.source").label, "From your tags, 0 of 0")
        app.buttons["racket.rec.show.dim"].tap()
        XCTAssertFalse(any("racket.camera.preview").exists, "Dim is the score on black, still recording")
        XCTAssertTrue(app.buttons["racket.rec.mark"].exists, "Dim keeps Mark this moment")
        XCTAssertTrue(any("racket.rec.status").waitUntil(Self.recording), any("racket.rec.status").label)
        app.buttons["racket.rec.show.camera"].tap()
        XCTAssertTrue(any("racket.camera.preview").waitForExistence(timeout: UITestWait.ceiling))
        mark.tap()
        app.buttons["racket.rec.newGame"].tap()
        // LiveTag (prompt 251): the last rally, tagged by hand; it counts in Stats' "From your tags".
        app.buttons["racket.rec.tagLast"].tap()
        XCTAssertTrue(any("racket.liveTag.title").waitForExistence(timeout: UITestWait.ceiling))
        app.buttons["racket.liveTag.winner.them"].tap()
        app.buttons["racket.liveTag.end.net"].tap()
        app.buttons["racket.liveTag.done"].tap()
        app.buttons["racket.rec.show.stats"].tap()
        XCTAssertTrue(any("racket.rec.stats.source").waitForExistence(timeout: UITestWait.ceiling))
        XCTAssertEqual(any("racket.rec.stats.source").label, "From your tags, 1 of 1")
        app.buttons["racket.rec.show.camera"].tap()

        // Stop and split → the split prompt straight away (V2.6: no extra confirm, as on the board).
        app.buttons["racket.rec.stop"].tap()
        XCTAssertTrue(any("racket.split.recorded").waitForExistence(timeout: UITestWait.ceiling), "the split prompt should show")
        // One "New game starts" ⇒ two games proposed.
        XCTAssertTrue(any("racket.split.line").waitUntil(NSPredicate(format: "exists == true AND label BEGINSWITH 'Looks like 2 games'")),
                      any("racket.split.line").label)

        // Later: both games are logged "Score unconfirmed" (step 1's one state), and Your videos opens.
        app.buttons["racket.split.later"].tap()
        let whole = any("racket.videos.line.0")
        XCTAssertTrue(whole.waitForExistence(timeout: UITestWait.ceiling), "Your videos should open")
        XCTAssertTrue(whole.waitUntil(NSPredicate(format: "exists == true AND label ENDSWITH 'not split yet'")), whole.label)
        app.buttons["racket.videos.close"].tap()

        // Back on the match page: both games read "Score unconfirmed" and can be confirmed from their chips.
        let line = any("racket.recording.line")
        XCTAssertTrue(line.waitForExistence(timeout: UITestWait.ceiling))
        XCTAssertTrue(line.waitUntil(NSPredicate(format: "exists == true AND label ENDSWITH '2 marks'")), line.label)
        let pending = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Score unconfirmed'"))
        XCTAssertEqual(pending.count, 2, "two unconfirmed game chips")
        pending.firstMatch.tap()
        XCTAssertTrue(app.buttons["racket.score.save"].waitForExistence(timeout: UITestWait.ceiling), "an unconfirmed game opens its score sheet")
        app.buttons["racket.score.save"].tap()
        XCTAssertTrue(app.buttons["racket.score.save"].waitForNonExistence(timeout: UITestWait.ceiling))
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Score unconfirmed'")).count, 1,
                       "confirming one leaves the other")
    }
}
