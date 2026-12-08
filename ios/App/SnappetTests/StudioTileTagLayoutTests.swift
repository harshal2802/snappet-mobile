import XCTest
import SwiftData
@testable import Snappet

/// Prompt 331 review — the heart-rate tile (now starting where the feed draws it: the Broadcast band
/// against the bottom edge with no feed default) and a climb tag keep clear of each other: the one being
/// added moves, on every aspect, in both orders.
@MainActor
final class StudioTileTagLayoutTests: XCTestCase {

    private typealias Layout = StudioTileTagLayout
    private let aspects: [ClipEditGeometry.OutputAspect] = [.portrait9x16, .square1x1, .landscape16x9]

    // MARK: Pure

    func testATagClearOfTheTileStaysWhereItWasAsked() {
        let tile = Layout.Span(top: 0.02, bottom: 0.30)
        XCTAssertEqual(Layout.tagCenterY(preferredY: 0.85, tagHeight: 0.07, tile: tile), 0.85)
        XCTAssertEqual(Layout.tagCenterY(preferredY: 0.85, tagHeight: 0.07, tile: nil), 0.85)
        XCTAssertEqual(Layout.tileCenterY(preferredY: 0.16, height: 0.28, tags: [Layout.Span(center: 0.85, height: 0.07)]), 0.16)
    }

    func testATagGoesAboveABottomTileAndBelowATopTile() {
        let bottom = Layout.Span(top: 0.79, bottom: 0.98)
        let y = Layout.tagCenterY(preferredY: 0.85, tagHeight: 0.07, tile: bottom)
        XCTAssertEqual(y + 0.035, 0.79 - Layout.gap, accuracy: 1e-9)
        // A tall tile from the top whose centre is in the upper half: the tag goes below it.
        let top = Layout.Span(top: 0.02, bottom: 0.84)
        XCTAssertEqual(Layout.tagCenterY(preferredY: 0.85, tagHeight: 0.07, tile: top), 0.84 + Layout.gap + 0.035,
                       accuracy: 1e-9)
        // No room below a tile that reaches further: held inside the canvas.
        let deep = Layout.Span(top: 0.02, bottom: 0.96)
        XCTAssertEqual(Layout.tagCenterY(preferredY: 0.85, tagHeight: 0.07, tile: deep), 1 - 0.035, accuracy: 1e-9)
    }

    func testATileGoesAboveEveryTagItWouldCover() {
        let tags = [Layout.Span(center: 0.85, height: 0.07), Layout.Span(center: 0.78, height: 0.12)]
        let y = Layout.tileCenterY(preferredY: 0.9, height: 0.2, tags: tags)
        XCTAssertEqual(y + 0.1, 0.72 - Layout.gap, accuracy: 1e-9)
    }

    func testTheTagsHeightCountsTheAttemptLineItCanShowLater() {
        var tag = OverlayItem(kind: .climbName, content: "Black v6", attemptNumber: 3)
        XCTAssertEqual(Layout.tagLines(tag), 2, "the attempt line, switched off, is kept free")
        tag.showsAttemptRaw = true
        XCTAssertEqual(Layout.tagLines(tag), 2)
        XCTAssertEqual(Layout.tagHeight(lines: 2, scale: 1), 2 * 0.04 * 1.25 + 0.012, accuracy: 1e-9)
    }

    // MARK: The editor, both orders, 9:16 · 1:1 · 16:9

    private func editor() throws -> (StudioEditorViewModel, ModelContainer) {
        let container = try ModelContainer(
            for: Schema(SnappetSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let project = StudioProject(sessionID: UUID(), title: "Session")
        container.mainContext.insert(project)
        let vm = StudioEditorViewModel(project: project, context: container.mainContext,
                                       suggestedClimbCaption: "Black v6 · 6c/V5")
        return (vm, container)
    }

    private func spans(_ vm: StudioEditorViewModel) throws -> (tile: Layout.Span, tag: Layout.Span) {
        let tile = try XCTUnwrap(vm.hrTile)
        let tag = try XCTUnwrap(vm.overlays.first { $0.kind == .climbName })
        return (Layout.Span(center: tile.centerY, height: tile.height),
                Layout.Span(center: tag.position.y,
                            height: Layout.tagHeight(lines: Layout.tagLines(tag), scale: tag.scale)))
    }

    func testATagAddedAfterTheTileSitsAboveTheBand() throws {
        for aspect in aspects {
            let (vm, container) = try editor()
            _ = container
            vm.setAspect(aspect)
            vm.toggleHROverlay()                 // no feed default: Broadcast against the bottom
            let before = try XCTUnwrap(vm.hrTile)
            vm.addClimbNameOverlay()
            let (tile, tag) = try spans(vm)
            XCTAssertFalse(tag.overlaps(tile), "\(aspect): tag \(tag) clear of tile \(tile)")
            XCTAssertLessThanOrEqual(tag.bottom, tile.top, "\(aspect): above the band")
            XCTAssertGreaterThanOrEqual(tag.top, 0, "\(aspect)")
            XCTAssertEqual(vm.hrTile, before, "\(aspect): the tile is not moved")
        }
    }

    func testATileAddedAfterTheTagSitsAboveIt() throws {
        for aspect in aspects {
            let (vm, container) = try editor()
            _ = container
            vm.setAspect(aspect)
            vm.addClimbNameOverlay()
            let tagBefore = try XCTUnwrap(vm.overlays.first { $0.kind == .climbName }).position
            XCTAssertEqual(tagBefore.y, 0.85, accuracy: 1e-9, "\(aspect): no tile, the tag's usual place")
            vm.toggleHROverlay()
            let (tile, tag) = try spans(vm)
            XCTAssertFalse(tile.overlaps(tag), "\(aspect): tile \(tile) clear of tag \(tag)")
            XCTAssertLessThanOrEqual(tile.bottom, tag.top, "\(aspect): above the tag")
            XCTAssertGreaterThanOrEqual(tile.top, 0, "\(aspect)")
            XCTAssertEqual(vm.overlays.first { $0.kind == .climbName }?.position, tagBefore, "\(aspect): the tag is not moved")
        }
    }
}
