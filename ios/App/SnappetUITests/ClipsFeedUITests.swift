import XCTest

/// Prompt 82 smoke: the **Clips** tab is wired in as the 4th bottom tab (Home · Clips · Recap · Apps),
/// selects via the `clips` launch arg, and its feed root renders — the empty state on a fresh store.
///
/// The carousel pages, the live HR scorebug, the climb/exercise-name overlay, and the ⋯ actions
/// (Edit this clip / Edit all / Go to session) all need real Photos assets + a captured HR series, so
/// they only fully render on a physical device — they're out of scope for the simulator. This verifies
/// the tab wiring + the view + its empty state are reachable, the way `FeedViewUITests` does for Recap.
@MainActor final class ClipsFeedUITests: XCTestCase {

    override func setUp() { continueAfterFailure = false }

    func testClipsTabSitsBetweenHomeAndRecapAndRendersEmptyState() {
        let app = XCUIApplication()
        app.launchArguments += ["clips", "-uiTestFreshStore"]
        app.launchOnTestStore()

        // The four tabs all exist: Home · Clips · Recap · Apps.
        let home = app.tabBars.buttons["Home"]
        let clips = app.tabBars.buttons["Clips"]
        let recap = app.tabBars.buttons["Recap"]
        XCTAssertTrue(clips.waitForExistence(timeout: 15), "Clips tab should exist")
        XCTAssertTrue(home.exists, "Home tab should exist")
        XCTAssertTrue(recap.exists, "Recap tab should still exist")

        // Order: Clips sits BETWEEN Home and Recap (the acceptance criterion).
        XCTAssertTrue(home.frame.minX < clips.frame.minX && clips.frame.minX < recap.frame.minX,
                      "Clips should sit between Home and Recap")

        // `clips` launch arg selects the tab; tap to be explicit, then assert the empty state renders
        // (fresh store → no media → the "No clips yet" state, not a crash).
        clips.tap()
        let empty = app.descendants(matching: .any)["clips.empty"]
        XCTAssertTrue(empty.waitForExistence(timeout: 8),
                      "Clips should render its empty state on a fresh store")
    }

    /// Highlights P5: the contextual "Connect Apple Health" offer shows on a fresh store (no
    /// watch-imported sessions; the flag is cleared by the fresh-store launch path, so this is
    /// deterministic) and ✕ dismisses it. Connect is deliberately NOT tapped — it pops the real
    /// Health system sheet; the request firing only from that tap is the whole design.
    func testHealthOfferShowsOnFreshStoreAndDismisses() {
        let app = XCUIApplication()
        app.launchArguments += ["clips", "-uiTestFreshStore"]
        app.launchOnTestStore()

        let card = app.descendants(matching: .any)["clips.healthOffer"]
        XCTAssertTrue(card.waitForExistence(timeout: 15),
                      "fresh store → no watch imports + flag cleared → the offer card shows")
        app.descendants(matching: .any)["clips.healthOffer.dismiss"].firstMatch.tap()

        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: card)
        wait(for: [gone], timeout: 5)

        // Dismissing the card must not have taken the empty state with it.
        XCTAssertTrue(app.descendants(matching: .any)["clips.empty"].waitForExistence(timeout: 5),
                      "the feed's empty state stays after dismissing the offer")
    }

    /// Scroll the feed until `element` exists — posts below the fold aren't created by the lazy stack yet
    /// (the session headers of prompt 167 pushed the seeded festival post below it).
    private func reveal(_ element: XCUIElement, in app: XCUIApplication, timeout: TimeInterval = 15) -> Bool {
        if element.waitForExistence(timeout: timeout) { return true }
        for _ in 0..<5 {
            app.scrollViews["clips.feed"].swipeUp()
            if element.waitForExistence(timeout: 2) { return true }
        }
        return false
    }

    /// Prompt 265: "Not on this phone" is a claim about the user's library, so it may only be made when
    /// the app can SEE the whole library. A seeded clip's identifier resolves to nothing here, but with
    /// no Photos access that proves nothing — the surface must keep the generic "Couldn’t load this
    /// clip". (The `.missing` copy itself needs full access + a really-deleted asset: device-owed.)
    func testUnresolvableClipWithoutPhotosAccessIsNotCalledMissing() throws {
        // Needs Snappet WITHOUT Photos access, which only the simulator can set up: on a phone the
        // person's own grant stands (prompt 320 never resets it), so the premise does not hold.
        if TestStoreGuard.isRealDevice {
            throw XCTSkip("needs Snappet without Photos access; on a phone the person's own grant stands (prompt 319)")
        }
        let app = XCUIApplication()
        // Never on a phone (prompt 320): it would reset the person's own Photos permission for Snappet.
        if !TestStoreGuard.isRealDevice { app.resetAuthorizationStatus(for: .photos) }
        app.launchArguments += ["clips", "-uiTestSeedFestivalNight"]
        app.launchOnTestStore()   // the guarded launch (prompt 320)
        app.tabBars.buttons["Clips"].tap()

        // The feed shows a still poster until a clip is played; tapping it mounts the media surface,
        // whose load then fails to resolve the seeded identifier.
        let page = app.descendants(matching: .any)["clips.post.page"].firstMatch
        XCTAssertTrue(reveal(page, in: app), "the seeded night posts a clip")
        page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()

        let generic = app.staticTexts["Couldn’t load this clip"]
        XCTAssertTrue(generic.waitForExistence(timeout: 10),
                      "an unresolvable clip shows the generic load failure")
        XCTAssertFalse(app.staticTexts["Not on this phone"].exists,
                       "without full Photos access an unresolvable id must not be reported as missing")
    }

    /// Prompt 266: clips whose footage is gone surface as ONE quiet row; Review opens the sheet that
    /// lists them by session with the pick-from-this-iPhone action; ✕ dismisses the row. (The pick +
    /// verify round trip needs a real library — device-owed; the planner is unit-tested.)
    func testMissingClipsNoticeOpensTheRelinkSheetAndDismisses() {
        let app = XCUIApplication()
        app.launchArguments += ["clips", "-uiTestSeedFestivalNight", "-uiTestAssumeMissingClips"]
        app.launchOnTestStore()   // the guarded launch (prompt 320)
        app.tabBars.buttons["Clips"].tap()

        let notice = app.descendants(matching: .any)["clips.missing"]
        XCTAssertTrue(notice.waitForExistence(timeout: 15), "missing clips → the notice row")
        XCTAssertTrue(app.staticTexts["3 clips aren’t on this phone"].exists)

        app.buttons["clips.missing.review"].tap()
        XCTAssertTrue(app.navigationBars["Find 3 missing clips"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["clips.missing.pick"].exists, "the one way back: pick from this iPhone")
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "clips.missing.row").count, 3)
        app.buttons["clips.missing.done"].tap()

        XCTAssertTrue(notice.waitForExistence(timeout: 6))
        app.buttons["clips.missing.dismiss"].tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: notice)
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 5), .completed, "✕ puts the notice away")
    }

    /// Prompt 278: after ✕ on the notice the list is still reachable — "Find missing clips" in
    /// Cloud & Backup opens the same sheet.
    func testADismissedMissingClipsNoticeIsStillReachableFromBackup() {
        let app = XCUIApplication()
        app.launchArguments += ["clips", "-uiTestSeedFestivalNight", "-uiTestAssumeMissingClips"]
        app.launchOnTestStore()   // the guarded launch (prompt 320)
        app.tabBars.buttons["Clips"].tap()
        let notice = app.descendants(matching: .any)["clips.missing"]
        XCTAssertTrue(notice.waitForExistence(timeout: 15))
        app.buttons["clips.missing.dismiss"].tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: notice)
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 5), .completed)

        app.tabBars.buttons["Apps"].tap()
        let open = app.buttons["suite.backup.open"]
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        open.tap()
        let row = app.buttons["backup.findMissingClips"]
        var swipes = 0
        while !(row.exists && row.isHittable) && swipes < 6 { app.swipeUp(); swipes += 1 }
        XCTAssertTrue(row.exists, "the standing way back to the list")
        row.tap()
        XCTAssertTrue(app.navigationBars["Find 3 missing clips"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["clips.missing.pick"].waitForExistence(timeout: 6))
        let rows = app.descendants(matching: .any).matching(identifier: "clips.missing.row")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 6), "the sheet lists the clips — \(app.debugDescription.suffix(1500))")
        XCTAssertEqual(rows.count, 3)
        app.buttons["clips.missing.done"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 6), "back on Cloud & Backup")
    }

    /// Festival prompt 03: the seeded night's auto-tagged clip surfaces in Clips as an
    /// artist·stage post behind the ONE new 🎪 Festival chip. (Poster pixels need real Photos
    /// assets — device-owed; the post card + chip behavior are what the simulator can prove.)
    func testFestivalPostAndChipFromASeededNight() {
        let app = XCUIApplication()
        app.launchArguments += ["clips", "-uiTestSeedFestivalNight"]
        app.launchOnTestStore()
        app.tabBars.buttons["Clips"].tap()

        // The tagged clip composes into an artist · stage post (search would match "Neon" free).
        let title = app.staticTexts["Neon Harbor · Pyramid Stage"]
        XCTAssertTrue(reveal(title, in: app), "the tagged clip posts as artist · stage")
        let feed = app.scrollViews["clips.feed"]
        feed.swipeDown(); feed.swipeDown()                        // back to the chips

        // Activity chips (prompt 170): the night is a FESTIVAL session ("I'm here" attendance), so its
        // untagged clips are festival too — the strip offers Festival and no Climbing/Strength chips (there
        // are no such posts), and the Festival chip keeps BOTH of the night's posts.
        let chip = app.buttons["clips.filter.festival"]
        XCTAssertTrue(chip.waitForExistence(timeout: 6), "the Festival activity chip exists")
        XCTAssertFalse(app.buttons["clips.filter.climbing"].exists, "no climbing posts → no Climbing chip")
        XCTAssertFalse(app.buttons["clips.filter.strength"].exists, "no strength posts → no Strength chip")
        let strip = app.scrollViews["clips.filter.chips"]
        // (Frame check, not `isHittable` — that throws for an element outside the screen.)
        let screen = app.windows.firstMatch.frame
        for _ in 0..<3 where !screen.contains(chip.frame) { strip.swipeLeft() }
        chip.tap()
        let results = app.descendants(matching: .any)["clips.filter.results"]
        XCTAssertTrue(results.waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["2 of 2 posts"].waitForExistence(timeout: 4),
                      "both of the festival night's posts are Festival")
        XCTAssertTrue(reveal(title, in: app, timeout: 2), "…including the artist · stage post")

        // Tapping the active chip clears it.
        feed.swipeDown(); feed.swipeDown()
        chip.tap()
        let cleared = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: results)
        XCTAssertEqual(XCTWaiter().wait(for: [cleared], timeout: 6), .completed, "the filter is off again")
    }

    /// Prompt 163: the ✎ Overlay style sheet opens from the toolbar, a change saves on Done, and it's
    /// still there when the sheet reopens (persisted, not view state).
    func testOverlayStyleSheetSavesTheDefault() {
        let app = XCUIApplication()
        app.launchArguments += ["clips", "-uiTestSeedFestivalNight"]
        app.launchOnTestStore()
        app.tabBars.buttons["Clips"].tap()

        let button = app.buttons["clips.style.button"]
        XCTAssertTrue(button.waitForExistence(timeout: 15), "the ✎ Overlay style button is in the toolbar")
        button.tap()
        XCTAssertTrue(app.descendants(matching: .any)["clips.style.preview"].waitForExistence(timeout: 6))

        app.segmentedControls["clips.style.tabs"].buttons["Title"].tap()
        let show = app.switches["clips.style.showTitle"]
        XCTAssertTrue(show.waitForExistence(timeout: 4))
        XCTAssertEqual(show.value as? String, "1")
        show.switches.firstMatch.tap()
        XCTAssertEqual(show.value as? String, "0")
        app.buttons["clips.style.done"].tap()

        XCTAssertTrue(button.waitForExistence(timeout: 6))
        button.tap()
        app.segmentedControls["clips.style.tabs"].buttons["Title"].tap()
        XCTAssertTrue(show.waitForExistence(timeout: 4))
        XCTAssertEqual(show.value as? String, "0", "the saved default survives reopening the sheet")
    }

    /// Prompt 164: hide a clip from the ⋯ menu → it leaves the feed with an Undo toast → the Hidden chip
    /// finds it → Unhide brings it back.
    func testHideFromClipsAndUnhide() {
        let app = XCUIApplication()
        app.launchArguments += ["clips", "-uiTestSeedFestivalNight"]
        app.launchOnTestStore()
        app.tabBars.buttons["Clips"].tap()

        let post = app.staticTexts["Neon Harbor · Pyramid Stage"]
        XCTAssertTrue(reveal(post, in: app))
        app.scrollViews["clips.feed"].swipeDown(); app.scrollViews["clips.feed"].swipeDown()   // back to the top
        // The artist·stage post is the festival-tagged one; open ITS ⋯ menu (the first card's).
        let menus = app.buttons.matching(identifier: "clips.post.menu")
        XCTAssertTrue(menus.firstMatch.waitForExistence(timeout: 6))
        menus.firstMatch.tap()
        let hide = app.buttons["clips.post.hide"]
        XCTAssertTrue(hide.waitForExistence(timeout: 4))
        hide.tap()

        XCTAssertTrue(app.descendants(matching: .any)["clips.hide.toast"].waitForExistence(timeout: 4),
                      "hiding shows the Undo toast")
        let chip = app.buttons["clips.filter.hidden"]
        XCTAssertTrue(chip.waitForExistence(timeout: 6), "the Hidden chip appears once something is hidden")

        let strip = app.scrollViews["clips.filter.chips"]
        let screen = app.windows.firstMatch.frame
        for _ in 0..<4 where !screen.contains(chip.frame) { strip.swipeLeft() }
        chip.tap()
        XCTAssertTrue(menus.firstMatch.waitForExistence(timeout: 6), "the hidden clip shows behind the chip")
        menus.firstMatch.tap()
        let unhide = app.buttons["clips.post.unhide"]
        XCTAssertTrue(unhide.waitForExistence(timeout: 4))
        unhide.tap()
        // Nothing hidden any more → the chip goes away once the filter is off.
        chip.tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: chip)
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 6), .completed)
    }

    /// Prompt 166: the autoplay control is labelled and confirms what it did.
    func testAutoplayControlIsLabelledAndConfirms() {
        let app = XCUIApplication()
        app.launchArguments += ["clips", "-uiTestSeedFestivalNight"]
        app.launchOnTestStore()
        app.tabBars.buttons["Clips"].tap()
        let toggle = app.buttons["clips.autoplay.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 15))
        XCTAssertEqual(toggle.value as? String, "Off")
        toggle.tap()
        XCTAssertEqual(toggle.value as? String, "On")
        XCTAssertTrue(app.descendants(matching: .any)["clips.toast"].waitForExistence(timeout: 3),
                      "the toggle confirms what changed")
        toggle.tap()   // leave it off for the other tests' shared defaults
    }

    /// Prompt 167: posts sit under a session header, and the grid groups covers by month.
    func testSessionHeadersAndGridMonths() {
        let app = XCUIApplication()
        app.launchArguments += ["clips", "-uiTestSeedFestivalNight"]
        app.launchOnTestStore()
        app.tabBars.buttons["Clips"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["clips.session.header"].firstMatch.waitForExistence(timeout: 15),
                      "the seeded session's posts sit under a session header")
        app.buttons["clips.grid.button"].tap()
        XCTAssertTrue(app.staticTexts["clips.grid.month"].firstMatch.waitForExistence(timeout: 6),
                      "the grid groups covers under a month header")
    }

    /// Prompt 172: "Tag artist" opens the Festival review ON the clip you tapped — pinned in a highlighted
    /// "From Clips" card at the top, not lost in the day's list.
    func testTagArtistOpensReviewOnTheTappedClip() {
        let app = XCUIApplication()
        app.launchArguments += ["clips", "-uiTestSeedFestivalNight"]
        app.launchOnTestStore()
        app.tabBars.buttons["Clips"].tap()
        let tag = app.buttons["clips.post.tagArtistButton"].firstMatch
        XCTAssertTrue(reveal(tag, in: app), "the festival night's unmatched post offers Tag artist")
        // It sits at the bottom of the post — scroll until it's actually on screen before tapping.
        let screen = app.windows.firstMatch.frame.insetBy(dx: 0, dy: 100)
        for _ in 0..<4 where !screen.contains(tag.frame) { app.scrollViews["clips.feed"].swipeUp(velocity: .slow) }
        tag.tap()
        XCTAssertTrue(app.descendants(matching: .any)["festival.review.focus"].waitForExistence(timeout: 15),
                      "the review pins the tapped clip in the From Clips card")
        XCTAssertTrue(app.buttons["festival.review.focus.change"].firstMatch.exists)
    }

    /// Prompt 173: the grid's month header summarises the month, shows the day strip, and offers a month reel.
    func testGridMonthHeaderSummaryDayStripAndReel() {
        let app = XCUIApplication()
        app.launchArguments += ["clips", "-uiTestSeedFestivalNight"]
        app.launchOnTestStore()
        app.tabBars.buttons["Clips"].tap()
        let grid = app.buttons["clips.grid.button"]
        XCTAssertTrue(grid.waitForExistence(timeout: 15))
        grid.tap()
        XCTAssertTrue(app.staticTexts["clips.grid.month"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertTrue(app.descendants(matching: .any)["clips.grid.dayStrip"].firstMatch.exists)
        let reel = app.buttons["clips.grid.monthReel"].firstMatch
        XCTAssertTrue(reel.exists, "the month offers ✦ Make reel")
        reel.tap()
        XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 10), "the reel builder opens")
    }

    /// Prompt 174: long-pressing a grid cover offers the post's actions; Favorite toggles and sticks.
    func testGridLongPressActions() {
        let app = XCUIApplication()
        app.launchArguments += ["clips", "-uiTestSeedFestivalNight"]
        app.launchOnTestStore()
        app.tabBars.buttons["Clips"].tap()
        let grid = app.buttons["clips.grid.button"]
        XCTAssertTrue(grid.waitForExistence(timeout: 15))
        grid.tap()
        let cover = app.descendants(matching: .any).matching(identifier: "clips.grid.cell").firstMatch
        XCTAssertTrue(cover.waitForExistence(timeout: 6))
        cover.press(forDuration: 1.2)
        for item in ["open", "favorite", "session", "hide"] {
            XCTAssertTrue(app.buttons["clips.grid.menu.\(item)"].waitForExistence(timeout: 4), "long-press offers \(item)")
        }
        app.buttons["clips.grid.menu.favorite"].tap()
        cover.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["clips.grid.menu.unfavorite"].waitForExistence(timeout: 4), "the favourite stuck")
    }

    /// Prompt 175: select covers, then act on them together.
    func testGridSelectModeBulkHide() {
        let app = XCUIApplication()
        app.launchArguments += ["clips", "-uiTestSeedFestivalNight"]
        app.launchOnTestStore()
        app.tabBars.buttons["Clips"].tap()
        let grid = app.buttons["clips.grid.button"]
        XCTAssertTrue(grid.waitForExistence(timeout: 15))
        grid.tap()
        let select = app.buttons["clips.grid.select"]
        XCTAssertTrue(select.waitForExistence(timeout: 6))
        select.tap()
        let cover = app.descendants(matching: .any).matching(identifier: "clips.grid.cell").firstMatch
        cover.tap()
        XCTAssertTrue(app.navigationBars["1 selected"].waitForExistence(timeout: 4))
        app.buttons["clips.grid.selectAll"].tap()
        XCTAssertTrue(app.navigationBars["2 selected"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["clips.grid.bulk.reel"].exists, "✦ Make reel from the picks")
        app.buttons["clips.grid.bulk.hide"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["clips.grid.empty"].waitForExistence(timeout: 6),
                      "both picked posts hidden")
    }

    /// 2026-10-10: the Year · Months · All control zooms the grid (pinch does the same on device; XCUITest's synthetic
    /// pinch isn't a real two-finger zoom, so the control is what's tested). Months packs more per row; Year is the
    /// mosaic under a year title; All is back to big covers.
    func testGridZoomLevels() {
        let app = XCUIApplication()
        app.launchArguments += ["clips", "-uiTestSeedFestivalNight"]
        app.launchOnTestStore()
        app.tabBars.buttons["Clips"].tap()
        let gridButton = app.buttons["clips.grid.button"]
        XCTAssertTrue(gridButton.waitForExistence(timeout: 15))
        gridButton.tap()
        let levels = app.segmentedControls["clips.grid.level"]
        XCTAssertTrue(levels.waitForExistence(timeout: 6))
        // The 2nd cover's name starts further left when the grid has more (narrower) columns.
        let second = app.staticTexts.matching(identifier: "clips.grid.cell.title").element(boundBy: 1)
        XCTAssertTrue(second.waitForExistence(timeout: 6))
        let x3 = second.frame.minX
        levels.buttons["Months"].tap()
        let five = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in second.exists && second.frame.minX < x3 * 0.8 },
                                             object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [five], timeout: 4), .completed, "→ 5 across")
        levels.buttons["Year"].tap()
        XCTAssertTrue(app.staticTexts["clips.grid.year"].firstMatch.waitForExistence(timeout: 4), "→ the year mosaic")
        levels.buttons["All"].tap()
        let three = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in second.exists && abs(second.frame.minX - x3) < 4 },
                                              object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [three], timeout: 4), .completed, "→ back to 3 across")
        XCTAssertFalse(app.staticTexts["clips.grid.year"].exists, "the year title is gone again")
    }
}
