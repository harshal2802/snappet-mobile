import XCTest

/// UI coverage for **game-by-game match recording and setup parity** (prompt 249, issue #438): the Match board's
/// form (header, format chips, Set up camera / Play without video, What works), Camera check → Warmup → the game screen
/// (Dim · Camera · Stats, tracking row off) → Next game → Score (SaveGame) → Break (GameBreak) → Countdown → Game 2 →
/// Stop → Save, match over → Your videos; scoring without video (ScoreOnly) with Later; padel's deuce step; and the
/// hub's Your videos. `-uiTestFakeCamera` runs the recorder as a stand-in. Set `RACKET_SHOTS=<dir>` to write screenshots.
final class RacketMatchUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += ["-uiTestFreshStore", "-uiTestFakeCamera", "-uiTestWatchReady"]
        app.launchEnvironment["SNAPPET_FAKE_CAMERA"] = "1"
        app.launchOnTestStore()
    }

    private func shot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["RACKET_SHOTS"] else { return }
        let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
    }

    private func any(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func tapWhenHittable(_ el: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        app.tapWhenReady(el, file: file, line: line)
    }

    private func openMatchForm(_ sport: String = "tableTennis") {
        XCTAssertTrue(app.tabBars.buttons["Apps"].waitForExistence(timeout: UITestWait.ceiling))
        app.tabBars.buttons["Apps"].tap()
        let card = app.buttons["moduleCard.workout-log"]
        XCTAssertTrue(card.waitForExistence(timeout: UITestWait.ceiling))
        card.tap()
        let quick = app.buttons["workout.quickStart"]
        XCTAssertTrue(quick.waitForExistence(timeout: UITestWait.ceiling))
        quick.tap()
        tapWhenHittable(app.buttons["freeform.cardRacket"])
        let s = app.buttons["racket.sport.\(sport)"]
        XCTAssertTrue(s.waitForExistence(timeout: UITestWait.ceiling))
        s.tap()
        app.segmentedControls["racket.mode"].buttons["Match"].tap()
        app.buttons["racket.next"].tap()
    }

    func testGameByGameRecordsAGameThenBreakCountdownAndMatchOver() {
        openMatchForm()
        // Match board: the live header, format chips, players, film, Watch ready, two starts, What works.
        XCTAssertTrue(any("racket.match.header").waitForExistence(timeout: UITestWait.ceiling))
        XCTAssertTrue(any("racket.match.format").label.contains("Best of 5"), any("racket.match.format").label)
        XCTAssertTrue(any("racket.match.format").label.contains("Games to 11"))
        XCTAssertTrue(app.buttons["racket.format.bestOf3"].exists)
        app.buttons["racket.format.bestOf3"].tap()
        XCTAssertTrue(any("racket.match.format").label.contains("Best of 3"), "the header follows the chips")
        let opponent = app.textFields["racket.opponent"]
        opponent.tap()
        opponent.typeText("Alex\n")
        XCTAssertTrue(any("racket.match.watchReady").exists, "Apple Watch ready · Score from your wrist")
        XCTAssertTrue(app.buttons["racket.match.playWithoutVideo"].exists)
        XCTAssertTrue(any("racket.match.whatWorks").exists, "What works for table tennis")
        shot("match-form")
        tapWhenHittable(app.buttons["racket.match.setUpCamera"])

        // The pro camera (prompt 255) in place of the camera check and Warmup: Warmup's choices are on the mode strip
        // and in Options.
        let shutter = app.buttons["racket.camera.shutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: UITestWait.ceiling))
        XCTAssertTrue(app.buttons["racket.camera.mode.byUnit"].isSelected, "Game by game by default")
        shot("camera")
        app.buttons["racket.camera.options"].tap()
        XCTAssertTrue(any("racket.camera.options.tracking").waitForExistence(timeout: UITestWait.ceiling))
        XCTAssertFalse(any("racket.camera.options.tracking").isEnabled, "live tracking isn't built: off, disabled")
        XCTAssertTrue(app.buttons["racket.camera.serve.them"].label == "Alex")
        app.buttons["racket.camera.serve.us"].tap()
        // Device feedback round 2: play opens on the camera (as record everything does), not the board's Dim.
        XCTAssertTrue(app.buttons["racket.camera.show.camera"].isSelected, "While playing, show: Camera")
        shot("camera-options")
        app.buttons["racket.camera.optionsDone"].tap()
        XCTAssertTrue(shutter.waitForExistence(timeout: UITestWait.ceiling))
        sleep(1)
        shutter.tap()

        // The camera while recording (prompt 256: ProCameraRecording), then Dim (ProCameraDim).
        let status = any("racket.game.status")
        XCTAssertTrue(status.waitForExistence(timeout: UITestWait.ceiling))
        XCTAssertTrue(any("racket.camera.preview").exists, "the game opens on the camera")
        app.buttons["racket.rec.show.dim"].tap()
        XCTAssertTrue(status.label.hasPrefix("Recording"), status.label)
        XCTAssertEqual(any("racket.camera.recTitle").label, "Game 1 · 0 – 0")
        XCTAssertEqual(any("racket.game.score").label, "0 – 0")
        XCTAssertTrue(app.buttons["racket.game.mark"].exists)
        shot("dim-off")
        app.buttons["racket.game.mark"].tap()
        // LiveTag (prompt 251): tag the last rally by hand, then back to the game screen.
        app.buttons["racket.game.tagLast"].tap()
        XCTAssertTrue(any("racket.liveTag.title").waitForExistence(timeout: UITestWait.ceiling))
        XCTAssertTrue(any("racket.liveTag.preview").exists, "the camera stays on top")
        XCTAssertTrue(any("racket.liveTag.line").label.hasPrefix("Shot count not available yet"))
        shot("live-tag")
        app.buttons["racket.liveTag.winner.us"].tap()
        app.buttons["racket.liveTag.done"].tap()
        XCTAssertTrue(app.buttons["racket.game.tagLast"].waitForExistence(timeout: UITestWait.ceiling))
        // CameraViewOff, StatsOff.
        app.buttons["racket.rec.show.camera"].tap()
        XCTAssertTrue(any("racket.camera.preview").waitForExistence(timeout: UITestWait.ceiling))
        XCTAssertEqual(any("racket.camera.recTitle").label, "Game 1 · 0 – 0")
        shot("camera-view-off")
        app.buttons["racket.rec.show.stats"].tap()
        XCTAssertTrue(any("racket.rec.stats.gameTime").waitForExistence(timeout: UITestWait.ceiling))
        XCTAssertTrue(any("racket.rec.stats.hr").exists, "StatsOff: Heart rate")
        XCTAssertTrue(any("racket.rec.stats.points").label.contains("Points played"))
        XCTAssertEqual(any("racket.rec.stats.after").label, "Rally stats appear after the game. Shot stats: not available yet.")
        shot("stats-off")
        app.buttons["racket.rec.show.dim"].tap()

        // Stop (one tap, prompt 256) → SaveGame.
        app.buttons["racket.game.stop"].tap()
        let subtitle = any("racket.save.subtitle")
        XCTAssertTrue(subtitle.waitForExistence(timeout: UITestWait.ceiling), "the score sheet opens")
        XCTAssertEqual(subtitle.label, "Fix it now or later.")
        XCTAssertTrue(app.buttons["racket.save.later"].exists)
        XCTAssertTrue(app.buttons["racket.save.break.30"].exists, "table tennis offers a 0:30 break")
        XCTAssertTrue(app.buttons["racket.save.break.60"].isSelected, "1:00 by default")
        XCTAssertTrue(app.switches["racket.save.pauseRecording"].exists)
        XCTAssertEqual(any("racket.save.untouched").label, "No points were tapped. Set the score, or it saves as unconfirmed.")
        for _ in 0..<7 { app.buttons["racket.save.theirs.plus"].tap() }
        XCTAssertFalse(any("racket.save.untouched").exists, "touched: it saves what's shown")
        XCTAssertFalse(any("racket.save.warning").exists, "11–7 is a finished game")
        shot("save-game")
        app.buttons["racket.save.startBreak"].tap()

        // The break on the camera (ProCameraBreak) → countdown → game 2.
        let breakLine = any("racket.break.line")
        XCTAssertTrue(breakLine.waitForExistence(timeout: UITestWait.ceiling))
        XCTAssertTrue(breakLine.label.hasPrefix("Game 2 in "), breakLine.label)
        XCTAssertEqual(any("racket.camera.recTitle").label, "Game 1 saved · 11–7")
        XCTAssertEqual(any("racket.camera.notice").label, "Not recording. Lens and quality are unlocked.")
        shot("game-break")
        app.buttons["racket.camera.options"].tap()
        XCTAssertTrue(app.buttons["racket.break.pause"].waitForExistence(timeout: UITestWait.ceiling))
        app.buttons["racket.break.pause"].tap()
        XCTAssertTrue(app.buttons["racket.break.resume"].waitForExistence(timeout: UITestWait.ceiling))
        app.buttons["racket.camera.optionsDone"].tap()
        XCTAssertTrue(breakLine.waitForExistence(timeout: UITestWait.ceiling))
        XCTAssertTrue(breakLine.label.hasPrefix("Game 2 · paused"), breakLine.label)
        app.buttons["racket.camera.options"].tap()
        XCTAssertTrue(app.buttons["racket.break.resume"].waitForExistence(timeout: UITestWait.ceiling))
        app.buttons["racket.break.resume"].tap()
        app.buttons["racket.camera.optionsDone"].tap()
        XCTAssertTrue(app.buttons["racket.break.skip"].waitForExistence(timeout: UITestWait.ceiling))
        sleep(1)
        app.buttons["racket.break.skip"].tap()
        XCTAssertTrue(any("racket.countdown.number").waitForExistence(timeout: UITestWait.ceiling))
        XCTAssertEqual(any("racket.game.status").label, "Starting soon")
        shot("game-countdown")
        app.buttons["racket.countdown.wait"].tap()
        XCTAssertTrue(breakLine.waitForExistence(timeout: UITestWait.ceiling))
        XCTAssertTrue(breakLine.label.hasPrefix("Game 2 · paused"), "Wait returns to a paused break timer: \(breakLine.label)")
        app.buttons["racket.break.skip"].tap()
        var waited = 0
        // The countdown header already reads "Game 2"; the game itself starts recording at zero.
        while !any("racket.game.status").label.hasPrefix("Recording") && waited < 20 { Thread.sleep(forTimeInterval: 0.5); waited += 1 }
        XCTAssertEqual(any("racket.camera.recTitle").label, "Game 2 · 0 – 0", "the countdown starts game 2")
        XCTAssertTrue(any("racket.game.status").label.hasPrefix("Recording"), "recording starts at zero")

        // Stop → SaveGame → Save, match over → Your videos (Score → Analyzing).
        app.buttons["racket.game.stop"].tap()
        XCTAssertTrue(app.buttons["racket.save.matchOver"].waitForExistence(timeout: UITestWait.ceiling))
        app.buttons["racket.save.matchOver"].tap()
        let close = app.buttons["racket.videos.close"]
        XCTAssertTrue(close.waitForExistence(timeout: UITestWait.ceiling), "match over with video opens Your videos")
        shot("videos-after-match")
        close.tap()

        // The page: game 1 saved 11–7 (a stepper was touched); game 2 nobody scored and nobody edited, so it's
        // "Score unconfirmed", not the 11–0 prefill (device walk follow-up, prompt 252). What works shows in every mode.
        XCTAssertTrue(any("racket.whatWorks").waitForExistence(timeout: UITestWait.ceiling))
        let chips = app.buttons.matching(identifier: "racket.unitChip")
        XCTAssertEqual(chips.count, 3, "two games logged, plus game 3's chip: an unconfirmed game decides nothing")
        XCTAssertTrue(chips.element(boundBy: 0).label.contains("11–7"), chips.element(boundBy: 0).label)
        XCTAssertTrue(chips.element(boundBy: 1).label.contains("Score unconfirmed"), chips.element(boundBy: 1).label)
        XCTAssertTrue(app.buttons["racket.yourVideos"].exists, "the filmed games are in Your videos")
    }

    func testPlayWithoutVideoScoresPointByPointAndLaterLogsUnconfirmed() {
        openMatchForm()
        tapWhenHittable(app.buttons["racket.match.playWithoutVideo"])
        let line = any("racket.scoreOnly.line")
        XCTAssertTrue(line.waitForExistence(timeout: UITestWait.ceiling))
        XCTAssertEqual(line.label, "Tap who won each point. A Watch works too.")
        XCTAssertEqual(any("racket.game.status").label, "Not recording")
        XCTAssertEqual(any("racket.game.unit").label, "Game 1")
        app.buttons["racket.scoreOnly.us"].tap()
        app.buttons["racket.scoreOnly.us"].tap()
        app.buttons["racket.scoreOnly.them"].tap()
        XCTAssertEqual(any("racket.game.score").label, "2 – 1")
        app.buttons["racket.scoreOnly.undo"].tap()
        XCTAssertEqual(any("racket.game.score").label, "2 – 0")
        XCTAssertTrue(app.buttons["racket.scoreOnly.record"].exists, "Start recording instead")
        shot("score-only")
        app.buttons["racket.scoreOnly.end"].tap()
        XCTAssertTrue(any("racket.save.mine").waitForExistence(timeout: UITestWait.ceiling))
        XCTAssertEqual(any("racket.save.mine").label, "2", "filled in from the tally")
        XCTAssertFalse(app.switches["racket.save.pauseRecording"].exists, "nothing to pause without video")
        app.buttons["racket.save.later"].tap()
        XCTAssertTrue(any("racket.break.line").waitForExistence(timeout: UITestWait.ceiling))
        XCTAssertEqual(any("racket.game.status").label, "Not recording")
        app.buttons["racket.break.endMatch"].tap()
        // Back on the page: the game reads "Score unconfirmed".
        let chip = app.buttons.matching(identifier: "racket.unitChip").firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: UITestWait.ceiling))
        XCTAssertTrue(chip.label.contains("Score unconfirmed"), chip.label)
        XCTAssertTrue(app.buttons["racket.page.scoreOnly"].exists, "Score without video again from the page")
        // The hub (pager overview): Your videos and the footnote.
        app.buttons.matching(identifier: "freeform.rail.0").firstMatch.tap()
        tapWhenHittable(app.buttons["racket.hub.videos"])
        XCTAssertTrue(app.buttons["racket.videos.close"].waitForExistence(timeout: UITestWait.ceiling), "Your videos from the session")
        app.buttons["racket.videos.close"].tap()
    }

    func testScoreOnlyStartRecordingInsteadKeepsTheTally() {
        openMatchForm()
        tapWhenHittable(app.buttons["racket.match.playWithoutVideo"])
        XCTAssertTrue(app.buttons["racket.scoreOnly.us"].waitForExistence(timeout: UITestWait.ceiling))
        app.buttons["racket.scoreOnly.us"].tap()
        app.buttons["racket.scoreOnly.record"].tap()
        XCTAssertTrue(app.buttons["racket.camera.shutter"].waitForExistence(timeout: UITestWait.ceiling), "ScoreOnly → Camera")
        app.buttons["racket.camera.shutter"].tap()
        // Play opens on the camera (device feedback round 2); Dim shows the big score.
        XCTAssertTrue(app.buttons["racket.rec.show.dim"].waitForExistence(timeout: UITestWait.ceiling))
        app.buttons["racket.rec.show.dim"].tap()
        XCTAssertTrue(any("racket.game.score").waitForExistence(timeout: UITestWait.ceiling))
        XCTAssertEqual(any("racket.game.score").label, "1 – 0", "the game in progress keeps its points")
        XCTAssertTrue(any("racket.game.status").label.hasPrefix("Recording"))
    }

    func testPadelSetsItsDeuceRuleBeforeTheMatchForm() {
        openMatchForm("padel")
        let golden = app.buttons["racket.deuce.golden"]
        XCTAssertTrue(golden.waitForExistence(timeout: UITestWait.ceiling), "PdDeuce: At 40–40 first")
        XCTAssertTrue(app.buttons["racket.deuce.advantage"].isSelected)
        golden.tap()
        XCTAssertTrue(golden.isSelected)
        app.buttons["racket.deuce.superTiebreak"].tap()
        XCTAssertTrue(app.buttons["racket.doubles.doubles"].isSelected, "padel defaults to doubles")
        // Device feedback round 2: partner, then the other team's name (auto from its two players) and both players.
        let p1 = app.textFields["racket.opponentPlayer1"]
        tapWhenHittable(p1)
        p1.typeText("Jordan\n")
        let p2 = app.textFields["racket.opponentPlayer2"]
        tapWhenHittable(p2)
        p2.typeText("Lee\n")
        // The team name is derived as each letter lands; on a busy Mac the field shows the last letters a moment later.
        let team = app.textFields["racket.opponentTeam"]
        XCTAssertTrue(team.waitUntilValue("Jordan & Lee"), "the team name follows the players (reads \(team.value as? String ?? "nil"))")
        XCTAssertTrue(app.textFields["racket.partner"].exists)
        shot("padel-deuce")
        tapWhenHittable(app.buttons["racket.deuce.continue"])
        XCTAssertTrue(any("racket.match.header").waitForExistence(timeout: UITestWait.ceiling))
        XCTAssertFalse(any("racket.format").exists, "PdMatch has no format box (it's on Match setup)")
        XCTAssertTrue(any("racket.match.format").label.contains("Sets to 6"))
        shot("padel-match")
    }

    func testBadmintonFormHasGamesToFifteenAndOneGame() {
        openMatchForm("badminton")
        XCTAssertTrue(app.buttons["racket.format.bestOf1"].waitForExistence(timeout: UITestWait.ceiling))
        XCTAssertEqual(app.buttons["racket.format.bestOf1"].label, "One game")
        app.buttons["racket.format.pointsTo15"].tap()
        XCTAssertTrue(any("racket.match.format").label.contains("Games to 15"))
        shot("badminton-match")
    }

    // MARK: Per sport

    /// Walk one sport's boards: form → the pro camera → DimOff / CameraViewOff / StatsOff → SaveGame → the break on the
    /// camera → GameCountdown, checking the sport's copy. (`line`, the old Dim line, isn't on the ProCameraDim board.)
    private func walk(_ sport: String, unit: String, line: String, subtitle: String) {
        openMatchForm(sport)
        if sport == "padel" { tapWhenHittable(app.buttons["racket.deuce.continue"]) }
        if sport == "pickleball" { tapWhenHittable(app.buttons["racket.pbScoring.continue"]) }
        XCTAssertTrue(any("racket.match.header").waitForExistence(timeout: UITestWait.ceiling))
        shot("\(sport)-01-match")
        tapWhenHittable(app.buttons["racket.match.setUpCamera"])
        XCTAssertTrue(app.buttons["racket.camera.shutter"].waitForExistence(timeout: UITestWait.ceiling))
        shot("\(sport)-02-camera")
        app.buttons["racket.camera.options"].tap()
        XCTAssertTrue(app.buttons["racket.camera.serve.us"].waitForExistence(timeout: UITestWait.ceiling))
        app.buttons["racket.camera.serve.us"].tap()
        shot("\(sport)-03-options")
        app.buttons["racket.camera.optionsDone"].tap()
        sleep(1)
        app.buttons["racket.camera.shutter"].tap()
        XCTAssertTrue(any("racket.camera.recTitle").waitForExistence(timeout: UITestWait.ceiling))
        XCTAssertTrue(any("racket.camera.recTitle").label.hasPrefix("\(unit) 1 · "), any("racket.camera.recTitle").label)
        app.buttons["racket.rec.show.dim"].tap()
        XCTAssertTrue(any("racket.game.score").waitForExistence(timeout: 3) || any("racket.game.tiebreak").exists)
        shot("\(sport)-04-dim")
        app.buttons["racket.rec.show.camera"].tap()
        XCTAssertTrue(any("racket.camera.preview").waitForExistence(timeout: UITestWait.ceiling))
        shot("\(sport)-05-camera-view")
        app.buttons["racket.rec.show.stats"].tap()
        XCTAssertTrue(any("racket.rec.stats.hr").waitForExistence(timeout: UITestWait.ceiling))
        shot("\(sport)-06-stats")
        app.buttons["racket.rec.show.dim"].tap()
        app.buttons["racket.game.stop"].tap()
        XCTAssertTrue(any("racket.save.subtitle").waitForExistence(timeout: UITestWait.ceiling))
        XCTAssertEqual(any("racket.save.subtitle").label, subtitle)
        shot("\(sport)-07-score")
        app.buttons["racket.save.startBreak"].tap()
        XCTAssertTrue(any("racket.break.line").waitForExistence(timeout: UITestWait.ceiling))
        XCTAssertTrue(any("racket.break.line").label.hasPrefix("\(unit) 2 in "), any("racket.break.line").label)
        shot("\(sport)-08-break")
        sleep(1)
        app.buttons["racket.break.skip"].tap()
        XCTAssertTrue(any("racket.countdown.number").waitForExistence(timeout: UITestWait.ceiling))
        shot("\(sport)-09-countdown")
    }

    func testBadmintonWalk() {
        walk("badminton", unit: "Game", line: "Recording. Rallies will be found after the match.", subtitle: "Win by 2, capped at 30.")
    }

    func testTennisWalk() {
        walk("tennis", unit: "Set", line: "Recording. Rallies will be found after the match.", subtitle: "Games in this set.")
    }

    func testPickleballWalk() {
        walk("pickleball", unit: "Game", line: "Recording. Rallies will be found after the match.", subtitle: "Win by 2.")
    }

    func testPadelWalk() {
        walk("padel", unit: "Set", line: "Recording. Rallies will be found after the match.", subtitle: "Games in this set.")
    }

    func testSquashWalk() {
        walk("squash", unit: "Game", line: "Recording. Rallies will be found after the match.", subtitle: "Win by 2.")
    }

    func testTableTennisWalk() {
        walk("tableTennis", unit: "Game", line: "Recording. Rallies will be found after the game.", subtitle: "Fix it now or later.")
    }

    /// BdInterval: the leading score reaching 11 starts the interval (scored on the phone here; the Watch does the same).
    func testBadmintonIntervalAtEleven() {
        openMatchForm("badminton")
        tapWhenHittable(app.buttons["racket.match.playWithoutVideo"])
        let us = app.buttons["racket.scoreOnly.us"]
        XCTAssertTrue(us.waitForExistence(timeout: UITestWait.ceiling))
        for _ in 0..<11 { us.tap() }
        let line = any("racket.interval.line")
        XCTAssertTrue(line.waitForExistence(timeout: UITestWait.ceiling), "the interval at 11")
        XCTAssertEqual(line.label, "Interval. Someone reached 11 first.")
        XCTAssertEqual(any("racket.rec.phase").label, "Interval")
        XCTAssertTrue(app.switches["racket.interval.pauseRecording"].exists)
        shot("badminton-interval")
        app.buttons["racket.interval.pause"].tap()
        XCTAssertEqual(any("racket.rec.phase").label, "Interval, paused")
        app.buttons["racket.interval.resume"].tap()
        app.buttons["racket.interval.skip"].tap()
        XCTAssertTrue(us.waitForExistence(timeout: UITestWait.ceiling), "the game continues")
        XCTAssertEqual(any("racket.game.score").label, "11 – 0")
    }

    /// TnTiebreak: 6–6 switches to plain points with the banner.
    func testTennisTiebreakBanner() {
        openMatchForm("tennis")
        tapWhenHittable(app.buttons["racket.match.playWithoutVideo"])
        let us = app.buttons["racket.scoreOnly.us"], them = app.buttons["racket.scoreOnly.them"]
        XCTAssertTrue(us.waitForExistence(timeout: UITestWait.ceiling))
        for g in 0..<12 { for _ in 0..<4 { (g % 2 == 0 ? us : them).tap() } }
        XCTAssertTrue(any("racket.game.tiebreak").waitForExistence(timeout: UITestWait.ceiling), "6–6 → the tiebreak")
        XCTAssertEqual(any("racket.game.tiebreakLine").label, "Set 1 · games 6–6 · first to 7, win by 2")
        for _ in 0..<5 { us.tap() }
        for _ in 0..<4 { them.tap() }
        XCTAssertEqual(any("racket.game.score").label, "5 – 4")
        shot("tennis-tiebreak")
    }

    /// Device walk follow-up (prompt 252): a game nobody scored, saved without touching the steppers, is "Score
    /// unconfirmed" (not the 11–0 prefill); touching a stepper into an unfinished score warns but still saves it.
    func testUnscoredGameSavesUnconfirmedAndATouchedOneWarnsButSaves() {
        openMatchForm()
        tapWhenHittable(app.buttons["racket.match.setUpCamera"])
        XCTAssertTrue(app.buttons["racket.camera.shutter"].waitForExistence(timeout: UITestWait.ceiling))
        app.buttons["racket.camera.shutter"].tap()
        XCTAssertTrue(app.buttons["racket.game.stop"].waitForExistence(timeout: UITestWait.ceiling))
        app.buttons["racket.game.stop"].tap()
        XCTAssertTrue(any("racket.save.untouched").waitForExistence(timeout: UITestWait.ceiling))
        XCTAssertEqual(any("racket.save.mine").label, "11", "the prefill stays")
        shot("save-untouched")
        app.buttons["racket.save.startBreak"].tap()
        XCTAssertTrue(any("racket.break.line").waitForExistence(timeout: UITestWait.ceiling), "still starts the break")
        sleep(1)
        app.buttons["racket.break.skip"].tap()
        var waited = 0
        while !any("racket.game.status").label.hasPrefix("Recording") && waited < 20 { Thread.sleep(forTimeInterval: 0.5); waited += 1 }
        app.buttons["racket.game.stop"].tap()
        XCTAssertTrue(app.buttons["racket.save.matchOver"].waitForExistence(timeout: UITestWait.ceiling))
        app.buttons["racket.save.theirs.plus"].tap()                 // 11–1: touched, a finished game
        XCTAssertFalse(any("racket.save.warning").exists)
        for _ in 0..<9 { app.buttons["racket.save.theirs.plus"].tap() }  // 11–10: not finished
        XCTAssertEqual(any("racket.save.warning").label, "This isn’t a finished game score. You can still save it.")
        shot("save-warning")
        app.buttons["racket.save.matchOver"].tap()
        let close = app.buttons["racket.videos.close"]
        XCTAssertTrue(close.waitForExistence(timeout: UITestWait.ceiling))
        close.tap()
        let chips = app.buttons.matching(identifier: "racket.unitChip")
        XCTAssertTrue(chips.firstMatch.waitForExistence(timeout: UITestWait.ceiling))
        XCTAssertEqual(chips.count, 3, "two games + the next one's chip (the match isn't decided)")
        XCTAssertTrue(chips.element(boundBy: 0).label.contains("Score unconfirmed"), chips.element(boundBy: 0).label)
        XCTAssertTrue(chips.element(boundBy: 1).label.contains("11–10"), "saving is never blocked: \(chips.element(boundBy: 1).label)")
    }
}
