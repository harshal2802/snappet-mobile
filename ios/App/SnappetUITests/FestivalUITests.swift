import XCTest

/// Festival mini-app walkthrough (festival prompt 02): the catalog empty state + browse sheet on a
/// fresh store, then — via the now-anchored `-uiTestSeedFestivalLineup` lineup — the day schedule
/// (NOW pill, ★ stars, clash marks) and the "I'm here" live sheet on the dance-session spine.
/// Identifiers come from `festival.*`; interactive children (stars, GET, switch) carry their OWN
/// ids — a container identifier flattens child buttons out of the XCUITest tree (highlights-P5).
@MainActor final class FestivalUITests: XCTestCase {

    private func launch(_ arguments: [String]) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += arguments
        app.launchOnTestStore()
        return app
    }

    private func snap(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name; a.lifetime = .keepAlways; add(a)
    }

    /// Opens the Festival mini-app from the App Library (Lifestyle section).
    private func openFestival(_ app: XCUIApplication) {
        app.tabBars.buttons["Apps"].tap()
        let card = app.buttons["moduleCard.festival"]
        var tries = 0
        while !card.exists && tries < 10 { app.swipeUp(); tries += 1 }
        XCTAssertTrue(card.waitForExistence(timeout: UITestWait.ceiling), "App Library should have a Festival card")
        tries = 0
        while !card.isHittable && tries < 10 { app.swipeUp(); tries += 1 }
        card.tap()
    }

    // MARK: - Flow A · catalog (frames 1–3)

    func testEmptyStateLeadsWithDownloadAndOpensTheBrowseSheet() {
        let app = launch(["-uiTestFreshStore"])
        openFestival(app)

        // 1 — the opt-in empty state: download leads, import beneath, data-posture card.
        let browse = app.buttons["festival.catalog.browse"]
        XCTAssertTrue(browse.waitForExistence(timeout: UITestWait.ceiling), "fresh store should show the empty state")
        XCTAssertTrue(app.buttons["festival.catalog.import"].exists,
                      "the power-user file import should sit beneath the download CTA")
        snap("festival-empty")

        // 2 — the hosted-catalog browse sheet opens with its own stack. Its list content depends
        // on the network, so assert only the sheet chrome (deterministic offline AND online).
        browse.tap()
        XCTAssertTrue(app.navigationBars["Snappet Lineups"].waitForExistence(timeout: UITestWait.ceiling),
                      "the browse sheet should present")
        snap("festival-browse")
        app.buttons["festival.browse.cancel"].tap()
        XCTAssertTrue(app.buttons["festival.catalog.browse"].waitForExistence(timeout: UITestWait.ceiling),
                      "cancel should return to the empty state")
    }

    // MARK: - Flow G · guided getting started (festival prompt 07)

    /// First open: the value tour rides once, ends into the setup checklist that replaces the empty
    /// state, and "I'll explore on my own" falls through to the plain empty state — and the tour does
    /// NOT return on a re-open (tour-once). Opt into onboarding with `-uiTestFestivalOnboarding`
    /// (the other festival tests launch past it).
    func testTourEndsIntoTheChecklistThenDismissesAndNeverReturns() {
        let app = launch(["-uiTestFreshStore", "-uiTestFestivalOnboarding"])
        openFestival(app)

        // 1 — the welcome cover is the module's first frame (assert via the headline static text —
        // the tour container carries no id so its buttons stay in the tree).
        XCTAssertTrue(app.staticTexts["Plan it. Dance it."].waitForExistence(timeout: UITestWait.ceiling),
                      "first open shows the value tour cover")
        snap("festival-gs-tour-cover")

        // 2 — take the tour: cover → three teaching cards → Get started.
        app.buttons["festival.tour.take"].tap()
        let next = app.buttons["festival.tour.next"]
        XCTAssertTrue(next.waitForExistence(timeout: UITestWait.ceiling), "the first teaching card advances with Next")
        next.tap()
        XCTAssertTrue(app.buttons["festival.tour.next"].waitForExistence(timeout: UITestWait.ceiling))
        app.buttons["festival.tour.next"].tap()
        let getStarted = app.buttons["festival.tour.getStarted"]
        XCTAssertTrue(getStarted.waitForExistence(timeout: UITestWait.ceiling), "the last card ends on Get started")
        getStarted.tap()

        // 3 — the guided checklist replaces the empty state: step 1 active, progress 0 of 3.
        XCTAssertTrue(app.staticTexts["festival.gs.checklist.title"].waitForExistence(timeout: UITestWait.ceiling),
                      "the tour hands off to the setup checklist")
        XCTAssertTrue(app.buttons["festival.gs.addLineup"].exists, "the primary CTA is still Add a lineup")
        snap("festival-gs-checklist")

        // 4 — "I'll explore on my own" dismisses to the plain empty state (download leads).
        app.buttons["festival.gs.explore"].tap()
        XCTAssertTrue(app.buttons["festival.catalog.browse"].waitForExistence(timeout: UITestWait.ceiling),
                      "dismissing lands on the plain empty state")
        XCTAssertFalse(app.buttons["festival.gs.addLineup"].exists,
                       "the checklist is gone once dismissed")

        // 5 — tour-once: pop to the App Library and re-open — no tour, no checklist, plain empty state.
        app.navigationBars.buttons.firstMatch.tap()
        openFestival(app)
        XCTAssertTrue(app.buttons["festival.catalog.browse"].waitForExistence(timeout: UITestWait.ceiling),
                      "re-opening goes straight to the empty state")
        XCTAssertFalse(app.staticTexts["Plan it. Dance it."].exists,
                       "the tour is never shown twice")
    }

    /// After the first lineup, the checklist collapses to a dismissible banner above the schedule;
    /// the ✕ retires it for good. Seeds a lineup AND opts into onboarding, so the run starts on the
    /// tour, skips it, and reaches the banner.
    func testChecklistCollapsesToADismissibleScheduleBanner() {
        let app = launch([FestivalSeed.argument, "-uiTestFestivalOnboarding"])
        openFestival(app)

        // Skip the tour from the cover.
        let skip = app.buttons["festival.tour.skipCover"]
        XCTAssertTrue(skip.waitForExistence(timeout: UITestWait.ceiling), "onboarding opens on the tour cover")
        skip.tap()

        // The seeded lineup lists (checklist already collapsed — a lineup is installed).
        let lineup = app.buttons["festival.lineup.snappet-test-festival"]
        XCTAssertTrue(lineup.waitForExistence(timeout: UITestWait.ceiling), "the seeded lineup should list")
        lineup.tap()

        // The banner rides above the day schedule, nudging the next step (star a set).
        let bannerTitle = app.staticTexts["festival.gs.banner.title"]
        XCTAssertTrue(bannerTitle.waitForExistence(timeout: UITestWait.ceiling),
                      "the checklist collapses to a nudge banner on the schedule")
        snap("festival-gs-banner")

        // The ✕ dismisses it for good.
        app.buttons["festival.gs.banner.dismiss"].tap()
        XCTAssertFalse(bannerTitle.waitForExistence(timeout: 3),
                       "tapping ✕ retires the banner")
    }

    // MARK: - Flow B · the weekend (frames 4–5)

    func testScheduleStarsClashAndTheLiveSheet() {
        let app = launch([FestivalSeed.argument])
        openFestival(app)

        // 1 — the seeded lineup lists; push its schedule.
        let lineup = app.buttons["festival.lineup.snappet-test-festival"]
        XCTAssertTrue(lineup.waitForExistence(timeout: UITestWait.ceiling), "the seeded lineup should list")
        lineup.tap()

        // 2 — day schedule: stage-grouped rows, the anchor set glowing NOW.
        let nowBadge = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH 'Now'")).firstMatch
        XCTAssertTrue(nowBadge.waitForExistence(timeout: UITestWait.ceiling), "the live set should carry a NOW pill")
        XCTAssertTrue(app.staticTexts["Fred Midnight"].exists)
        XCTAssertTrue(app.staticTexts["Pyramid Stage"].exists, "rows group by stage")
        snap("festival-schedule")

        // 3 — star the overlapping pair → both rows flag the clash; unstar clears it.
        app.buttons["festival.star.Overtone"].tap()
        app.buttons["festival.star.Electric Fern"].tap()
        XCTAssertTrue(app.staticTexts["festival.clash.Overtone"].waitForExistence(timeout: UITestWait.ceiling),
                      "starring two overlapping sets should flag a clash")
        XCTAssertTrue(app.staticTexts["festival.clash.Electric Fern"].exists)
        snap("festival-clash")
        app.buttons["festival.star.Electric Fern"].tap()
        XCTAssertFalse(app.staticTexts["festival.clash.Overtone"].waitForExistence(timeout: 2),
                       "unstarring one side should clear the clash")

        // 4 — "I'm here" starts the dance-session spine and opens the live sheet.
        let imHere = app.buttons["festival.imHere"]
        XCTAssertTrue(imHere.waitForExistence(timeout: UITestWait.ceiling), "a live set should offer I'm here")
        imHere.tap()
        XCTAssertTrue(app.staticTexts["festival.live.artist"].waitForExistence(timeout: UITestWait.ceiling),
                      "the live sheet should open on the claimed artist")
        XCTAssertTrue(app.buttons["festival.live.record"].exists, "the record-clip control rides along")
        snap("festival-live")

        // 5 — switch opens "Where are you now?" (prompt 232) with up next; picking claims it.
        app.buttons["festival.live.switch"].tap()
        let overtone = app.buttons["festival.where.set.Overtone"]
        XCTAssertTrue(overtone.waitForExistence(timeout: UITestWait.ceiling), "the picker should offer up next")
        snap("festival-where")
        overtone.tap()
        XCTAssertTrue(imHere.waitForExistence(timeout: UITestWait.ceiling))
        let onOvertone = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label CONTAINS 'Overtone'"), object: imHere)
        XCTAssertEqual(XCTWaiter().wait(for: [onOvertone], timeout: 6), .completed,
                       "switching should move the claim to Overtone")
        imHere.tap()
        XCTAssertTrue(app.staticTexts["festival.live.artist"].waitForExistence(timeout: UITestWait.ceiling))
        XCTAssertEqual(app.staticTexts["festival.live.artist"].label, "Overtone")
        snap("festival-switched")

        // 6 — End this set → "What's next?" → Taking a break: the bar follows.
        let endSet = app.buttons["festival.live.endSet"]
        if !endSet.isHittable { app.swipeUp() }
        endSet.tap()
        let rest = app.buttons["festival.where.break"]
        XCTAssertTrue(rest.waitForExistence(timeout: UITestWait.ceiling), "ending a set should ask what's next")
        // Prompt 337: the picker carries the title and the line of the action that opened it.
        XCTAssertTrue(app.navigationBars["What's next?"].exists, "End this set opens the picker as \"What's next?\"")
        XCTAssertTrue(app.staticTexts["You left Overtone"].exists, "and says which set was left")
        XCTAssertTrue(app.buttons["festival.where.walking"].exists)
        rest.tap()
        let whereNow = app.buttons["festival.whereNow"]
        XCTAssertTrue(whereNow.waitForExistence(timeout: UITestWait.ceiling), "a break shows the break bar")
        XCTAssertTrue(whereNow.label.contains("On a break"))
        snap("festival-break")

        // 7 — from the break: End the night — heading home. The CTA returns to I'm here.
        whereNow.tap()
        // The last row of a List — off-screen rows aren't in the tree until scrolled to.
        XCTAssertTrue(app.buttons["festival.where.break"].waitForExistence(timeout: UITestWait.ceiling))
        // Prompt 337: opened from the bar, not from End this set — its own title, and no "You left" line.
        XCTAssertTrue(app.navigationBars["Where are you now?"].exists, "the bar opens the picker as \"Where are you now?\"")
        XCTAssertFalse(app.staticTexts["You left Overtone"].exists, "the line of the earlier End this set is gone")
        let endNight = app.buttons["festival.where.endNight"]
        var swipes = 0
        while !(endNight.exists && endNight.isHittable) && swipes < 5 { app.swipeUp(); swipes += 1 }
        XCTAssertTrue(endNight.exists, "What's next should offer End the night — heading home")
        endNight.tap()
        XCTAssertTrue(imHere.waitForExistence(timeout: UITestWait.ceiling), "ending should surface the CTA again")
        XCTAssertTrue(imHere.label.contains("I'm here"),
                      "after ending, the claim CTA should reset from On the floor")
    }

    /// Prompt 337, a guard: End this set as the FIRST thing that opens the picker in a launch (no Switch before
    /// it) gives "What's next?" with the "You left …" line. It passed before the fix too (the title is set in an
    /// earlier update than the presentation); it keeps the picker's `.sheet(item:)` hand-off honest.
    func testEndThisSetFirstOpensThePickerAsWhatsNext() {
        let app = launch([FestivalSeed.argument])
        openFestival(app)
        let lineup = app.buttons["festival.lineup.snappet-test-festival"]
        XCTAssertTrue(lineup.waitForExistence(timeout: UITestWait.ceiling), "the seeded lineup should list")
        lineup.tap()
        let imHere = app.buttons["festival.imHere"]
        XCTAssertTrue(imHere.waitForExistence(timeout: UITestWait.ceiling), "a live set should offer I'm here")
        imHere.tap()
        let artist = app.staticTexts["festival.live.artist"]
        XCTAssertTrue(artist.waitForExistence(timeout: UITestWait.ceiling), "the live sheet opens")
        let left = artist.label
        let endSet = app.buttons["festival.live.endSet"]
        if !endSet.isHittable { app.swipeUp() }
        endSet.tap()
        XCTAssertTrue(app.buttons["festival.where.break"].waitForExistence(timeout: UITestWait.ceiling),
                      "ending a set should ask what's next")
        XCTAssertTrue(app.navigationBars["What's next?"].exists, "End this set opens the picker as \"What's next?\"")
        XCTAssertTrue(app.staticTexts["You left \(left)"].exists, "and says which set was left")
    }

    /// Prompt 337: the Festival home card's FIRST "I'm here now" of a launch opens the picker titled
    /// "What's next?" (the card sets the title in the same tap that opens the sheet).
    func testHomeCardImHereNowOpensThePickerAsWhatsNext() {
        let app = launch([FestivalSeed.argument])
        openFestival(app)
        let start = app.buttons["festival.home.startNight"]
        XCTAssertTrue(start.waitForExistence(timeout: UITestWait.ceiling), "a festival on today offers Start the night")
        start.tap()
        let pick = app.buttons["festival.home.where"]
        XCTAssertTrue(pick.waitForExistence(timeout: UITestWait.ceiling))
        pick.tap()
        XCTAssertTrue(app.buttons["festival.where.cancel"].waitForExistence(timeout: UITestWait.ceiling),
                      "the picker opens")
        XCTAssertTrue(app.navigationBars["What's next?"].exists,
                      "from \"I'm here now\" the picker is titled \"What's next?\"")
    }

    // MARK: - Flow H · edit times (prompt 232)

    func testSetPageEditTimeMovesLaterSetsAndImHereClaims() {
        let app = launch([FestivalSeed.argument])
        openFestival(app)
        let lineup = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'festival.lineup.'")).firstMatch
        XCTAssertTrue(lineup.waitForExistence(timeout: UITestWait.ceiling))
        // The Festival home's "where am I" card: the seeded festival is on today.
        let start = app.buttons["festival.home.startNight"]
        XCTAssertTrue(start.waitForExistence(timeout: UITestWait.ceiling), "a festival on today offers Start the night")
        snap("festival-home")
        start.tap()
        XCTAssertTrue(app.buttons["festival.home.where"].waitForExistence(timeout: UITestWait.ceiling),
                      "a started night offers What's next from home")
        snap("festival-home-night")
        lineup.tap()

        // A set's page: I'm here + Edit time.
        let row = app.buttons["festival.set.Overtone"]
        XCTAssertTrue(row.waitForExistence(timeout: UITestWait.ceiling))
        row.tap()
        XCTAssertTrue(app.buttons["festival.set.imHere"].waitForExistence(timeout: UITestWait.ceiling))
        app.buttons["festival.set.editTime"].tap()
        let plus15 = app.buttons["festival.editTime.plus15"]
        XCTAssertTrue(plus15.waitForExistence(timeout: UITestWait.ceiling))
        plus15.tap()
        snap("festival-edit-time")
        app.buttons["festival.editTime.save"].tap()
        XCTAssertTrue(app.staticTexts["festival.set.edited"].waitForExistence(timeout: UITestWait.ceiling),
                      "an edited set says what the lineup's time was")
        snap("festival-set-edited")

        // I'm here from the set page, whatever the clock says.
        app.buttons["festival.set.imHere"].tap()
        let here = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS \"You're here\""),
                                             object: app.buttons["festival.set.imHere"])
        XCTAssertEqual(XCTWaiter().wait(for: [here], timeout: 6), .completed)

        // Edit lineup → Delay the schedule shows a preview and applies.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["festival.share.menu"].tap()
        let edit = app.buttons["festival.editLineup"]
        XCTAssertTrue(edit.waitForExistence(timeout: UITestWait.ceiling))
        edit.tap()
        let delay = app.buttons["festival.edit.delay"]
        XCTAssertTrue(delay.waitForExistence(timeout: UITestWait.ceiling))
        snap("festival-edit-lineup")
        delay.tap()
        XCTAssertTrue(app.staticTexts["festival.delay.summary"].waitForExistence(timeout: UITestWait.ceiling))
        snap("festival-delay")
        app.buttons["festival.delay.apply"].tap()
        XCTAssertTrue(app.buttons["festival.edit.done"].waitForExistence(timeout: UITestWait.ceiling))
        app.buttons["festival.edit.done"].tap()
    }

    // MARK: - Flow C · plan & smart nudges (frames 7–8)

    func testForYouSuggestsFromHistoryAndStarringAddsToThePlan() {
        // The plan seed installs the lineup + a pre-star + a past dance session for "Overtone",
        // who plays this festival — so For-You surfaces Overtone with an HR-history reason.
        let app = launch([FestivalSeed.planArgument])

        // The For-You sheet asks for notification permission on open — dismiss the system dialog.
        addUIInterruptionMonitor(withDescription: "Notifications permission") { alert -> Bool in
            for label in ["Allow", "Don't Allow", "OK", "Continue"] {
                let button = alert.buttons[label]
                if button.exists { button.tap(); return true }
            }
            return false
        }

        openFestival(app)
        let lineup = app.buttons["festival.lineup.snappet-test-festival"]
        XCTAssertTrue(lineup.waitForExistence(timeout: UITestWait.ceiling), "the seeded lineup should list")
        lineup.tap()

        // Open For You from the schedule's ✨ toolbar button.
        let forYou = app.buttons["festival.forYou"]
        XCTAssertTrue(forYou.waitForExistence(timeout: UITestWait.ceiling), "the schedule should offer a For-You button")
        forYou.tap()
        // The sheet asks for notification permission on open; the interruption monitor above
        // dismisses the springboard dialog on the next real tap (add / done) — no stray app.tap().

        // The returning artist (Overtone) is suggested, with the HR-history reason line. The ＋★
        // button carries its own id (the container is left id-less so it isn't flattened).
        let add = app.buttons["festival.forYou.add.Overtone"]
        XCTAssertTrue(add.waitForExistence(timeout: UITestWait.ceiling),
                      "the For-You sheet should open and suggest an artist from your HR history")
        let reason = app.staticTexts["festival.forYou.reason.Overtone"]
        XCTAssertTrue(reason.waitForExistence(timeout: UITestWait.ceiling)
                      && reason.label.contains("peaked"),
                      "the reason line should cite your heart-rate history")
        snap("festival-foryou")

        // Add it — the card leaves (Overtone is now starred, so it's no longer a suggestion).
        add.tap()
        XCTAssertFalse(add.waitForExistence(timeout: 3),
                       "adding a suggestion should drop it from the list")

        // The lead-time control is present and changeable.
        let lead = app.buttons["festival.forYou.lead"]
        XCTAssertTrue(lead.waitForExistence(timeout: UITestWait.ceiling), "a lead-time control should be offered")

        app.buttons["festival.forYou.done"].tap()
    }

    // MARK: - Flow C · the morning after (frames 6 · 9 · 11 — festival prompt 03)

    /// The seeded night (`-uiTestSeedFestivalNight`): review sheet with the day timeline + the two
    /// "Needs you" reasons, keep-all + a Change › override, then set detail (HR slice, ✦ AUTO
    /// clips, reel CTA) and the recap (hero + ♥-ranked artists).
    func testTagReviewSetDetailAndRecapAfterASeededNight() {
        let app = launch([FestivalNightSeed.argument])
        openFestival(app)
        app.buttons["festival.lineup.snappet-test-festival"].tap()

        // 1 — the review sheet, from the schedule's toolbar.
        let reviewButton = app.buttons["festival.reviewTags"]
        XCTAssertTrue(reviewButton.waitForExistence(timeout: UITestWait.ceiling))
        reviewButton.tap()
        let summary = app.staticTexts["festival.review.summary"]
        XCTAssertTrue(summary.waitForExistence(timeout: UITestWait.ceiling), "the sheet should match and summarize")
        XCTAssertTrue(summary.label.contains("3 clips") && summary.label.contains("1 auto-tagged")
                      && summary.label.contains("2 need you"),
                      "seed contract: 1 auto + 2 needs-you (got '\(summary.label)')")
        XCTAssertTrue(app.otherElements["festival.review.timeline"].exists
                      || app.descendants(matching: .any)["festival.review.timeline"].exists,
                      "the day renders as a timeline bar")
        // The machine reasons ARE the captions.
        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS 'between stages'")).firstMatch.exists)
        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS 'two sets live'")).firstMatch.exists)
        snap("festival-review")

        // 2 — keep the auto block: the button resolves and disappears (tags become sticky).
        app.buttons["festival.review.keepAll"].tap()
        let keepGone = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: app.buttons["festival.review.keepAll"])
        XCTAssertEqual(XCTWaiter().wait(for: [keepGone], timeout: 6), .completed,
                       "keep-all should consume itself")

        // 3 — Change › on the two-sets-live clip (proposed Static Bloom): pick Coral Circuit.
        app.buttons["festival.review.change.Static Bloom"].tap()
        let coral = app.buttons["Coral Circuit · Arcadia"]
        XCTAssertTrue(coral.waitForExistence(timeout: UITestWait.ceiling), "the dialog offers every live candidate")
        coral.tap()
        let resolved = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label CONTAINS '1 needs you'"), object: summary)
        XCTAssertEqual(XCTWaiter().wait(for: [resolved], timeout: 8), .completed,
                       "an override resolves its row (summary: \(summary.label))")
        snap("festival-review-resolved")
        app.buttons["festival.review.done"].tap()

        // 4 — set detail from the schedule row: hero stats, the set's HR slice + peak callout,
        // the ✦ AUTO clip, and the reel CTA into the shared ReelView.
        let setLink = app.buttons["festival.set.Neon Harbor"]
        XCTAssertTrue(setLink.waitForExistence(timeout: UITestWait.ceiling))
        setLink.tap()
        XCTAssertTrue(app.staticTexts["festival.set.artist"].waitForExistence(timeout: UITestWait.ceiling))
        XCTAssertEqual(app.staticTexts["festival.set.artist"].label, "Neon Harbor")
        XCTAssertTrue(app.descendants(matching: .any)["festival.set.stats"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["festival.set.hrChart"]
            .waitForExistence(timeout: 6), "the set window slices a drawable HR curve")
        XCTAssertTrue(app.staticTexts["festival.set.peak"].exists, "the peak-at-the-drop callout")
        XCTAssertTrue(app.buttons["festival.set.reel"].exists, "the shared-reel CTA is offered")
        snap("festival-set-detail")
        app.navigationBars.buttons.firstMatch.tap()   // back to the schedule

        // 5 — recap: hero numbers + artists ranked by YOUR heart rate (Neon Harbor's 171 first).
        app.buttons["festival.recap"].tap()
        XCTAssertTrue(app.staticTexts["festival.recap.nights"].waitForExistence(timeout: UITestWait.ceiling))
        XCTAssertEqual(app.staticTexts["festival.recap.nights"].label, "1 night on the floor")
        let neonRow = app.buttons["festival.recap.artist.Neon Harbor"]
        let bloomRow = app.buttons["festival.recap.artist.Static Bloom"]
        XCTAssertTrue(neonRow.waitForExistence(timeout: UITestWait.ceiling))
        XCTAssertTrue(bloomRow.exists)
        XCTAssertLessThan(neonRow.frame.minY, bloomRow.frame.minY,
                          "♥ 171 at Neon Harbor outranks Static Bloom")
        XCTAssertTrue(app.buttons["festival.recap.reel"].exists, "the festival-reel CTA is offered")
        snap("festival-recap")
    }

    // MARK: - Flow E · share by QR (frames 12–13 — festival prompt 05)

    /// The share sheet from the schedule's ⋯ menu (the plan seed pre-stars "Jade Groove", so "Share
    /// my plan" has something to encode): "My plan" renders a scannable QR that carries the plan in
    /// the code, and the Scan tab opens the receive scanner — no camera needed to assert the chrome.
    func testShareSheetRendersAPlanCodeAndOffersScan() {
        let app = launch([FestivalSeed.planArgument])
        openFestival(app)
        let lineup = app.buttons["festival.lineup.snappet-test-festival"]
        XCTAssertTrue(lineup.waitForExistence(timeout: UITestWait.ceiling), "the seeded lineup should list")
        lineup.tap()

        // Open the ⋯ share menu → "Share my plan".
        let menu = app.buttons["festival.share.menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: UITestWait.ceiling), "the schedule should offer a share menu")
        menu.tap()
        app.buttons["Share my plan"].tap()

        // The plan encodes into a black-on-white QR (the plan seed starred Jade Groove).
        let qr = app.images["festival.share.qr"]
        XCTAssertTrue(qr.waitForExistence(timeout: UITestWait.ceiling), "a small plan renders as a scannable QR")
        XCTAssertTrue(app.staticTexts["festival.share.formNote"].exists,
                      "the sheet says whether the code is in-the-code or an install link")
        snap("festival-share-plan")

        // Switch to the whole lineup — still a code (the seed lineup is small). Segmented-picker
        // segments surface as top-level buttons by their label, not as children of the picker id.
        app.buttons["Whole lineup"].tap()
        XCTAssertTrue(qr.waitForExistence(timeout: UITestWait.ceiling), "the whole seeded lineup also fits a code")

        // The Scan tab opens the receive scanner (camera permission handled inline — no real camera).
        app.buttons["Scan"].tap()
        let scanner = app.otherElements["festival.scanner"]
        XCTAssertTrue(scanner.waitForExistence(timeout: 4)
                      || app.descendants(matching: .any)["festival.scanner"].waitForExistence(timeout: 4)
                      || app.staticTexts["Camera access"].waitForExistence(timeout: 4),
                      "the Scan tab shows the shared scanner (or its permission prompt)")
        XCTAssertTrue(app.buttons["festival.share.photos"].waitForExistence(timeout: UITestWait.ceiling),
                      "the share sheet's Scan tab offers Choose from Photos (prompt 335)")
        snap("festival-share-scan")
    }

    /// Opens the seeded lineup's ⋯ menu and taps one of its items (prompt 337).
    private func openShareMenuItem(_ label: String, in app: XCUIApplication) {
        let menu = app.buttons["festival.share.menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: UITestWait.ceiling), "the schedule should offer a share menu")
        let item = app.buttons[label]
        app.tap(menu, until: item)
        let picker = app.segmentedControls["festival.share.modePicker"]
        app.tap(item, until: picker)
    }

    private func openSeededPlanLineup() -> XCUIApplication {
        let app = launch([FestivalSeed.planArgument])
        openFestival(app)
        let lineup = app.buttons["festival.lineup.snappet-test-festival"]
        XCTAssertTrue(lineup.waitForExistence(timeout: UITestWait.ceiling), "the seeded lineup should list")
        lineup.tap()
        return app
    }

    /// Prompt 337: the FIRST ⋯ → "Scan a code" of a launch opens the share sheet on its Scan tab (it opened on
    /// My Code), and the other two items after it still open on My Code with their own subject.
    func testScanACodeOpensTheShareSheetOnItsScanTab() {
        let app = openSeededPlanLineup()

        openShareMenuItem("Scan a code", in: app)
        XCTAssertTrue(app.buttons["festival.share.photos"].waitForExistence(timeout: 5),
                      "\"Scan a code\" opens on the Scan tab: Choose from Photos is showing")
        XCTAssertTrue(app.buttons["Scan"].isSelected, "the Scan segment is the selected one")
        XCTAssertFalse(app.segmentedControls["festival.share.subjectPicker"].exists,
                       "My Code's plan / lineup picker is not showing")
        XCTAssertTrue(app.descendants(matching: .any)["festival.scanner"].exists
                      || app.staticTexts["Camera access"].exists,
                      "the scanner (or its permission view) is showing")
        snap("festival-scan-a-code")
        app.buttons["Done"].tap()

        // The same sheet, opened again in the same launch from the other two items.
        openShareMenuItem("Share this lineup", in: app)
        XCTAssertTrue(app.segmentedControls["festival.share.subjectPicker"].waitForExistence(timeout: 5),
                      "\"Share this lineup\" opens on My Code")
        XCTAssertTrue(app.buttons["My Code"].isSelected)
        XCTAssertTrue(app.buttons["Whole lineup"].isSelected, "with the whole lineup as the subject")
        XCTAssertFalse(app.buttons["festival.share.photos"].exists, "not on the Scan tab")
        app.buttons["Done"].tap()

        openShareMenuItem("Share my plan", in: app)
        XCTAssertTrue(app.segmentedControls["festival.share.subjectPicker"].waitForExistence(timeout: 5),
                      "\"Share my plan\" opens on My Code")
        XCTAssertTrue(app.buttons["My Code"].isSelected)
        XCTAssertTrue(app.buttons["My plan"].isSelected, "with the plan as the subject")
        XCTAssertTrue(app.images["festival.share.qr"].waitForExistence(timeout: UITestWait.ceiling),
                      "and the plan's code")
    }

    /// Prompt 337: the FIRST ⋯ → "Share this lineup" of a launch opens with the whole lineup as the subject
    /// (it opened on "My plan").
    func testShareThisLineupOpensOnTheWholeLineup() {
        let app = openSeededPlanLineup()

        openShareMenuItem("Share this lineup", in: app)
        XCTAssertTrue(app.segmentedControls["festival.share.subjectPicker"].waitForExistence(timeout: 5),
                      "\"Share this lineup\" opens on My Code")
        XCTAssertTrue(app.buttons["Whole lineup"].isSelected, "with the whole lineup as the subject")
        XCTAssertFalse(app.buttons["My plan"].isSelected)
        XCTAssertTrue(app.images["festival.share.qr"].waitForExistence(timeout: UITestWait.ceiling),
                      "and the lineup's code")
    }
    /// End-to-end guard that the in-app scanner routes a decoded value into the import-confirm sheet
    /// (festival prompt 05) — the only sim-drivable coverage of scan → import, via the canned-scan seam
    /// (`-uiTestFestivalScanSample`, no camera). NOTE: the underlying dismiss-then-present timing race
    /// this flow's fix addresses is a DEVICE-timing bug — it does NOT reproduce red in this simulator
    /// (this assertion passes on the buggy `present(_:)` too), so this is a presentation smoke test of
    /// the seam + `onDismiss` promotion path, not a strict red-on-bug reproduction. The race guard is the
    /// `onDismiss`-deferral pattern mirrored from the proven poster-scan fix (see decisions 2026-07-19).
    func testScanningAFriendsCodePresentsTheImportConfirm() {
        let app = launch(["-uiTestFreshStore", "-uiTestFestivalScanSample"])
        openFestival(app)

        // From the empty state, open the friend's-QR scanner.
        let scan = app.buttons["festival.scan"]
        XCTAssertTrue(scan.waitForExistence(timeout: UITestWait.ceiling), "the empty state should offer QR scan")
        scan.tap()

        // Feed a canned scanned value through the real onScan path (no camera).
        let sample = app.buttons["festival.scan.sample"]
        XCTAssertTrue(sample.waitForExistence(timeout: UITestWait.ceiling),
                      "the scanner should offer the canned-scan seam under the UI-test arg")
        sample.tap()

        // The import-confirm sheet must present once the scanner has dismissed (the sheet-timing guard).
        XCTAssertTrue(app.buttons["festival.import.confirm"].waitForExistence(timeout: UITestWait.ceiling),
                      "scanning a code should present the import-confirm sheet after the scanner dismisses")
        snap("festival-scan-import")
    }

    // MARK: - Flow F · poster scan (frame 2's "Scan a lineup poster", festival prompt 06)

    /// From the empty state: build a lineup from pasted poster text (no camera in the sim), review the
    /// draft the pure floor produced, then install it — the validate-before-install gate lands a real
    /// lineup in "Your festivals".
    func testPosterScanBuildsADraftAndInstallsIt() {
        // Force the deterministic pure floor — the on-device FM path is a real, slow device leg.
        let app = launch(["-uiTestFreshStore", "-uiTestPosterFloorOnly"])
        openFestival(app)

        let poster = app.buttons["festival.poster.scan"]
        XCTAssertTrue(poster.waitForExistence(timeout: UITestWait.ceiling),
                      "the empty state should offer poster scan")
        poster.tap()

        // The capture sheet: use the canned sample (drives the flow with no camera) then build.
        let sample = app.buttons["festival.poster.sample"]
        XCTAssertTrue(sample.waitForExistence(timeout: UITestWait.ceiling), "the capture sheet should offer a sample")
        sample.tap()
        app.buttons["festival.poster.build"].tap()
        snap("festival-poster-capture")

        // The draft-review editor, pre-filled from the parsed poster.
        let name = app.textFields["festival.poster.name"]
        XCTAssertTrue(name.waitForExistence(timeout: UITestWait.ceiling), "building lands in the draft-review editor")
        XCTAssertEqual(name.value as? String, "Sunset Sounds 2026",
                       "the festival title guess pre-fills the name field")
        snap("festival-poster-draft")

        // Install: the draft validates and becomes a lineup in "Your festivals".
        app.buttons["festival.poster.install"].tap()
        XCTAssertTrue(app.staticTexts["Sunset Sounds 2026"].waitForExistence(timeout: UITestWait.ceiling),
                      "a valid poster draft installs as a lineup")
    }

    // MARK: - Flow I · create a lineup by hand (prompt 232)

    func testCreateALineupFromScratchThenAddADay() {
        let app = launch(["-uiTestFreshStore"])
        openFestival(app)

        let create = app.buttons["festival.create"]
        XCTAssertTrue(create.waitForExistence(timeout: UITestWait.ceiling), "the empty state should offer Create a lineup")
        create.tap()

        let name = app.textFields["festival.poster.name"]
        XCTAssertTrue(name.waitForExistence(timeout: UITestWait.ceiling), "Create opens a blank lineup form")
        XCTAssertTrue(app.navigationBars["New lineup"].exists)
        name.tap(); name.typeText("Backyard Fest")
        let artist = app.textFields["festival.row.artist"].firstMatch
        artist.tap(); artist.typeText("DJ Me")
        // "Add another artist" chains the next set on (19:00–20:00) and focuses its artist field.
        app.buttons["festival.draft.addRow"].tap()
        app.typeText("Headliner")
        snap("festival-create")
        app.buttons["festival.poster.install"].tap()

        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Backyard Fest'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: UITestWait.ceiling), "a filled-in lineup installs")
        row.tap()
        XCTAssertTrue(app.buttons["festival.set.DJ Me"].waitForExistence(timeout: UITestWait.ceiling),
                      "the created set is on the schedule")
        XCTAssertTrue(app.buttons["festival.set.Headliner"].exists, "and the chained second artist")

        // Grow it: Edit lineup → Add a day.
        app.buttons["festival.share.menu"].tap()
        app.buttons["festival.editLineup"].tap()
        let menu = app.buttons["festival.edit.menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: UITestWait.ceiling))
        menu.tap()
        app.buttons["festival.edit.addDay"].tap()
        let add = app.buttons["festival.addDay.save"]
        XCTAssertTrue(add.waitForExistence(timeout: UITestWait.ceiling))
        add.tap()
        XCTAssertTrue(app.staticTexts["No sets this day yet"].waitForExistence(timeout: UITestWait.ceiling),
                      "the new day appears, ready for sets")
        snap("festival-create-add-day")

        // ⋯ → Add a stage asks for the stage first, then its first set (not the bare set form).
        menu.tap()
        app.buttons["festival.edit.addStage"].tap()
        let stageName = app.textFields["festival.stageAdd.name"]
        XCTAssertTrue(stageName.waitForExistence(timeout: UITestWait.ceiling), "Add a stage opens the stage form")
        XCTAssertTrue(app.navigationBars["Add a stage"].exists)
        stageName.tap(); stageName.typeText("The Tent")
        let first = app.textFields["festival.row.artist"].firstMatch
        first.tap(); first.typeText("Opener")
        app.buttons["festival.stageAdd.addRow"].tap()
        app.typeText("Closer")
        snap("festival-add-stage")
        let save = app.buttons["festival.stageAdd.save"]
        XCTAssertEqual(save.label, "Add 2", "the whole running order saves at once")
        save.tap()
        XCTAssertTrue(app.buttons["festival.edit.set.Opener"].waitForExistence(timeout: UITestWait.ceiling),
                      "the new stage appears with its sets")
        XCTAssertTrue(app.buttons["festival.edit.set.Closer"].exists)
        app.buttons["festival.edit.done"].tap()
    }
}

/// Mirrors of the app-side seed arguments (the UI-test target can't import the app module's enums).
private enum FestivalSeed {
    static let argument = "-uiTestSeedFestivalLineup"
    static let planArgument = "-uiTestSeedFestivalPlan"
}

private enum FestivalNightSeed {
    static let argument = "-uiTestSeedFestivalNight"
}
