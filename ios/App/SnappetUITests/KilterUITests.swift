import XCTest

extension XCUIApplication {
    /// Find an element by accessibility id, swiping up to render not-yet-instantiated lazy `List` rows
    /// (after the History redesign, ascent rows can sit below the fold). Returns the element (which may
    /// not exist if `maxSwipes` is exhausted).
    @discardableResult
    func findScrolling(_ id: String, maxSwipes: Int = 8) -> XCUIElement {
        var n = 0
        while n < maxSwipes {
            let el = descendants(matching: .any)[id].firstMatch
            if el.exists { return el }
            swipeUp()
            n += 1
        }
        return descendants(matching: .any)[id].firstMatch
    }

    /// A just-logged climb shows in History either as its session card (content-first, high up — logging
    /// auto-starts a session) or, for an ad-hoc log, as an ascent row a little further down. True if
    /// either is present (checks the on-screen session card first, so a top-of-list stats link stays
    /// reachable when no scroll was needed).
    func hasLoggedHistoryRow() -> Bool {
        if descendants(matching: .any)["kilter.sessionRow"].firstMatch.waitForExistence(timeout: 5) { return true }
        return findScrolling("kilter.historyRow").exists
    }
}

/// UI coverage for the Kilter mini-app's Phase-1 flow: open the catalog from the App Library, open a
/// climb, log a send, and confirm it lands in History. Mirrors `TipUITests`' entry pattern.
///
/// Issue #42: the app no longer ships a catalog, so the browse tests launch with
/// `-uiTestInstallKilterCatalog`, which installs the **synthetic** test fixture
/// (`KilterCatalogFixture`, zero Aurora data) onto the device before the module opens — standing in for
/// a real user import. A separate test launches *without* that arg and asserts the opt-in sync screen.
final class KilterUITests: XCTestCase {

    /// Launch into the App Library and open the Kilter mini-app. With `installCatalog` the synthetic
    /// fixture is installed first (so there are climbs to browse); without it, the module comes up in
    /// its empty / opt-in state.
    private func openKilter(installCatalog: Bool = true, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["apps", "-uiTestFreshStore"] + extra
        if installCatalog { app.launchArguments += ["-uiTestInstallKilterCatalog"] }
        app.launchOnTestStore()
        app.tabBars.buttons["Apps"].tap()

        let card = app.buttons["moduleCard.kilter"]
        var tries = 0
        while !card.exists && tries < 10 { app.swipeUp(); tries += 1 }
        XCTAssertTrue(card.waitForExistence(timeout: 6), "App Library should have a Kilter card")
        tries = 0
        while !card.isHittable && tries < 10 { app.swipeUp(); tries += 1 }
        card.tap()
        return app
    }

    /// With no catalog installed, the module shows the opt-in sync screen (not a crash, not an empty
    /// list) — the `KilterCatalog.isAvailable == false` path, offering BOTH install paths
    /// (Download leads since #75, mirroring Android #94's assertion of both buttons).
    func testEmptyStateShowsCatalogSyncScreen() {
        let app = openKilter(installCatalog: false)
        XCTAssertTrue(app.buttons["kilter.catalog.sync"].waitForExistence(timeout: 8),
                      "Without a catalog, the opt-in screen should lead with Download")
        XCTAssertTrue(app.buttons["kilter.catalog.import"].exists,
                      "…with file import as the secondary path")
        // No climbs are listed in the empty state.
        XCTAssertFalse(app.buttons["kilter.climbRow"].firstMatch.exists)
    }

    /// Browse (against the imported fixture) → open a climb → log a send → confirm it appears in History.
    func testLoggingASendAppearsInHistory() {
        let app = openKilter()

        let firstRow = app.buttons["kilter.climbRow"].firstMatch
        XCTAssertTrue(firstRow.waitForExistence(timeout: 8), "Catalog should list climbs from the fixture")
        firstRow.tap()

        let send = app.buttons["kilter.log.sent"]
        XCTAssertTrue(send.waitForExistence(timeout: 6), "Detail screen should offer a Sent log button")
        send.tap()

        // Confirmation appears inline on a successful log.
        XCTAssertTrue(app.staticTexts["kilter.logConfirmation"].waitForExistence(timeout: 4),
                      "Logging should confirm on screen")

        // History lives on the catalog toolbar, so step back out of the climb detail first.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["kilter.history"].tap()
        XCTAssertTrue(app.hasLoggedHistoryRow(),
                      "A logged climb should appear in History (as its session card or ascent row)")
    }

    /// More → Scan QR code, with the canned-scan button standing in for the camera (`-uiTestKilterScanSample`).
    private func scanTheSampleCode(_ app: XCUIApplication) {
        let more = app.buttons["kilter.more"]
        XCTAssertTrue(more.waitForExistence(timeout: 15), "Kilter shows its More menu")
        more.tap()
        let scan = app.buttons["kilter.scan"]
        XCTAssertTrue(scan.waitForExistence(timeout: 6))
        scan.tap()
        XCTAssertTrue(app.buttons["kilter.scanner.photos"].waitForExistence(timeout: 8),
                      "the climb scanner offers Choose from Photos")
        let sample = app.buttons["kilter.scan.sample"]
        XCTAssertTrue(sample.waitForExistence(timeout: 6))
        sample.tap()
    }

    /// Prompt 339: a climb code read by Kilter's scanner opens that climb once the scanner sheet has gone
    /// (the hand-off of prompt 335), at the angle the code carries.
    func testScanningAClimbCodeOpensThatClimb() {
        let app = openKilter(extra: ["-uiTestKilterScanSample"])
        XCTAssertTrue(app.buttons["kilter.climbRow"].firstMatch.waitForExistence(timeout: 8))
        scanTheSampleCode(app)
        XCTAssertTrue(app.navigationBars["Test Problem Alpha"].waitForExistence(timeout: 8),
                      "the scanned climb's own screen opens")
        XCTAssertTrue(app.buttons["kilter.log.sent"].waitForExistence(timeout: 6), "it is the climb's detail screen")
        XCTAssertFalse(app.buttons["kilter.scanner.photos"].exists, "the scanner has closed")
    }

    /// Prompt 339: the same code on a phone without that climb ends on the explanation, not on a dead screen.
    func testScanningAClimbThatIsNotInTheCatalogSaysSo() {
        let app = openKilter(installCatalog: false, extra: ["-uiTestKilterScanSample"])
        scanTheSampleCode(app)
        XCTAssertTrue(app.alerts["Climb not in your catalog"].waitForExistence(timeout: 8))
        app.alerts.buttons["OK"].tap()
        XCTAssertTrue(app.buttons["kilter.more"].waitForExistence(timeout: 6), "back on Kilter's own screen")
    }

    /// Saving a climb makes it show under the Saved filter.
    func testSavingAClimbShowsUnderSavedFilter() {
        let app = openKilter()

        let firstRow = app.buttons["kilter.climbRow"].firstMatch
        XCTAssertTrue(firstRow.waitForExistence(timeout: 8))
        firstRow.tap()

        let favorite = app.buttons["kilter.favorite"]
        XCTAssertTrue(favorite.waitForExistence(timeout: 6), "Detail screen should offer a Save toggle")
        favorite.tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()   // back to the catalog

        app.buttons["kilter.savedToggle"].tap()
        let row = app.buttons["kilter.climbRow"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 6),
                      "Saved filter should show the climb we just starred")
    }

    /// UX feedback (PR #340): with the two grade thumbs close together their labels overlapped and were
    /// unreadable. Close thumbs now show ONE merged "lo – hi" label between them.
    func testCloseGradeThumbsShowOneMergedLabel() {
        let app = openKilter()
        let chip = app.buttons["kilter.gradeRange"]
        XCTAssertTrue(chip.waitForExistence(timeout: 8))
        chip.tap()
        let lo = app.descendants(matching: .any).matching(identifier: "kilter.grade.min").firstMatch
        let hi = app.descendants(matching: .any).matching(identifier: "kilter.grade.max").firstMatch
        XCTAssertTrue(lo.waitForExistence(timeout: 4))
        let merged = app.staticTexts["kilter.grade.mergedLabel"]
        XCTAssertFalse(merged.exists, "a wide range shows a label on each thumb")

        // Drag the max thumb down to sit just right of the min thumb.
        hi.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: lo.coordinate(withNormalizedOffset: CGVector(dx: 1.6, dy: 0.5)))
        XCTAssertTrue(merged.waitForExistence(timeout: 3), "close thumbs merge their labels")
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = "grade-merged-label"; a.lifetime = .keepAlways; add(a)
        _ = lo
    }
}
