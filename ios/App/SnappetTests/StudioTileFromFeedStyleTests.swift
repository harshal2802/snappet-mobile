import XCTest
import SwiftData
import HighlightEngine
@testable import Snappet

/// Prompt 331 — switching the Studio's heart-rate tile on starts it from the user's Clips feed default
/// (the ✎ sheet's `ClipOverlayDefaults` row, read through the editor's own model context), placed where
/// a post draws it; with no row, the feed's own fallback (the built-in Broadcast scorebug). A project
/// that already has a tile keeps it.
@MainActor
final class StudioTileFromFeedStyleTests: XCTestCase {

    private var container: ModelContainer!

    override func setUpWithError() throws {
        container = try ModelContainer(
            for: Schema(SnappetSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    }

    override func tearDownWithError() throws { container = nil }

    private var context: ModelContext { container.mainContext }

    private func saveDefault(_ style: ClipOverlayStyle) throws {
        context.insert(ClipOverlayDefaults(styleData: try JSONEncoder().encode(style)))
        try context.save()
    }

    private func editor(_ project: StudioProject? = nil) -> StudioEditorViewModel {
        let project = project ?? StudioProject(sessionID: UUID(), title: "Session")
        context.insert(project)
        return StudioEditorViewModel(project: project, context: context)
    }

    private func assertFrame(_ tile: HRTile, _ template: HRTileTemplate, _ edge: ClipOverlayStyle.Edge,
                             aspect: CGFloat, file: StaticString = #filePath, line: UInt = #line) {
        let floor = tile.showChart ? template.minHeightWithChart : HRTile.minHeight
        let f = ClipOverlayStyle.studioFrame(template, edge: edge, canvasAspect: aspect, minHeight: floor)
        XCTAssertEqual(tile.centerX, f.center.x, accuracy: 1e-9, file: file, line: line)
        XCTAssertEqual(tile.centerY, f.center.y, accuracy: 1e-9, file: file, line: line)
        XCTAssertEqual(tile.width, f.size.width, accuracy: 1e-9, file: file, line: line)
        XCTAssertEqual(tile.height, f.size.height, accuracy: 1e-9, file: file, line: line)
    }

    /// No saved default: the tile is what the feed shows with no row, the built-in Broadcast band at
    /// the bottom (not the hero card the Studio started with before).
    func testWithNoFeedDefaultTheTileIsTheFeedsBuiltInBand() throws {
        let vm = editor()
        vm.toggleHROverlay()
        let tile = try XCTUnwrap(vm.hrTile)
        let builtIn = ClipOverlayStyle.builtIn.tile(sessionTile: nil, restHR: nil)
        XCTAssertEqual(tile.template, .scorebug)
        XCTAssertEqual(tile.entries.map { "\($0.metricRaw)=\($0.on)" }, builtIn.entries.map { "\($0.metricRaw)=\($0.on)" })
        XCTAssertEqual(tile.showChart, builtIn.showChart)
        assertFrame(tile, .scorebug, .bottom, aspect: 9.0 / 16.0)
    }

    /// A saved default: its design, stats, zone colouring and transparency, at the post's place on the
    /// project's canvas (a square project here).
    func testTheTileStartsFromTheFeedDefault() throws {
        var style = ClipOverlayStyle.builtIn.switching(to: .hudPill)
        style.hrEdge = .top
        style.hrTile.opacity = 0.6
        style.hrTile.zoneColored = false
        try saveDefault(style)
        let vm = editor()
        vm.setAspect(.square1x1)
        vm.toggleHROverlay()
        let tile = try XCTUnwrap(vm.hrTile)
        XCTAssertEqual(tile.template, .hudPill)
        XCTAssertEqual(tile.opacity, 0.6, accuracy: 1e-9)
        XCTAssertFalse(tile.zoneColored)
        XCTAssertEqual(tile.enabledMetrics, style.tile(sessionTile: nil, restHR: nil).enabledMetrics)
        assertFrame(tile, .hudPill, .top, aspect: 1)

        // Off and on again: the default again (the project has no tile in between).
        vm.toggleHROverlay()
        XCTAssertNil(vm.hrTile)
        vm.toggleHROverlay()
        XCTAssertEqual(vm.hrTile?.template, .hudPill)
    }

    /// The tile reads the resting HR the editor loaded: with one, HRR stays as the default has it.
    func testHRRFollowsTheSessionsRestingHR() throws {
        try saveDefault(ClipOverlayStyle.builtIn)                // Broadcast: HRR is one of its stats
        let vm = editor()
        vm.setOverlayContext(maxHR: 190, restHR: 55, kcal: nil, hrv: HRVMetrics.make(from: [], start: 0, end: 0))
        vm.toggleHROverlay()
        XCTAssertTrue(try XCTUnwrap(vm.hrTile).enabledMetrics.contains(.hrr))
    }

    /// A project that already has a tile keeps it: the feed default never overwrites a Studio edit,
    /// whether it is saved before the editor opens or changed afterwards.
    func testAProjectsOwnTileIsUntouched() throws {
        var own = HRTile.make(template: .ring)
        own.center = CGPoint(x: 0.7, y: 0.4)
        var cfg = HROverlayConfig.default
        cfg.tile = own
        let project = StudioProject(sessionID: UUID(), title: "Styled")
        project.hrOverlay = cfg
        try saveDefault(ClipOverlayStyle.builtIn.switching(to: .list))
        let vm = editor(project)
        XCTAssertEqual(vm.hrTile, own)
        // The default changes while the project is closed: reopening shows the project's own tile.
        try saveDefault(ClipOverlayStyle.builtIn.switching(to: .bento))
        let reopened = StudioEditorViewModel(project: project, context: context)
        XCTAssertEqual(reopened.hrTile, own)
        XCTAssertEqual(project.hrOverlay?.tile, own)
        // Only switching the tile off and on again takes the (newest) default.
        reopened.toggleHROverlay()
        reopened.toggleHROverlay()
        XCTAssertEqual(reopened.hrTile?.template, .bento)
    }
}
