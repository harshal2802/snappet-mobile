import XCTest
import AVFoundation
import SwiftData
@testable import Snappet

/// The heart-rate tile drawn by the Studio compositor (prompt 311): the same base picture with and
/// without a tile (the Core Animation tool's export was 4–11 levels darker), the pictures drawn once
/// per reading and kept under the 80 MB budget, the tile drawn on the simulator with its glyphs, and
/// the editor's hand-over of a dragged tile.
final class StudioHRTileCompositorTests: StudioFixtureTestCase {

    override class var sources: [StudioGoldenSource] { [.overlayBase, .portraitA, .portraitB] }

    private func scene(ref id: String) throws -> StudioGoldenScene {
        try XCTUnwrap(StudioOverlayReference.scenes.first { $0.id == id })
    }

    /// Pixels further than `margin` from the tile's box (and its shadow) in `a` and `b`: the
    /// largest and the mean difference of any channel, and the mean of each image's channels.
    private func baseDifference(_ a: StudioGoldenImage, _ b: StudioGoldenImage, outside box: CGRect)
        -> (max: Int, mean: Double, p99: Int, brightA: Double, brightB: Double, count: Int) {
        var histogram = [Int](repeating: 0, count: 256)
        var sum = 0.0, sa = 0.0, sb = 0.0, n = 0
        for y in 0 ..< a.height {
            for x in 0 ..< a.width where !box.contains(CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)) {
                let i = (y * a.width + x) * 4
                for c in 0 ..< 3 {
                    let d = abs(Int(a.rgba[i + c]) - Int(b.rgba[i + c]))
                    histogram[d] += 1
                    sum += Double(d)
                    sa += Double(a.rgba[i + c]); sb += Double(b.rgba[i + c])
                }
                n += 1
            }
        }
        let total = n * 3
        var seen = 0, p99 = 0
        for (d, k) in histogram.enumerated() {
            seen += k
            if Double(seen) >= 0.99 * Double(total) { p99 = d; break }
        }
        let maxD = histogram.lastIndex { $0 > 0 } ?? 0
        return (maxD, sum / Double(max(1, total)), p99, sa / Double(max(1, total)), sb / Double(max(1, total)), n)
    }

    /// The tile's box on the reference canvas, grown by the card's shadow and a margin.
    private func tileBox(_ tile: ResolvedHRTile, canvas: CGSize) -> CGRect {
        let w = canvas.width * tile.width, h = canvas.height * tile.height
        let rect = CGRect(x: tile.centerX * canvas.width - w / 2, y: tile.centerY * canvas.height - h / 2,
                          width: w, height: h)
        let look = StudioRenderPlan.HRTileLook(templateRaw: tile.templateRaw, width: Double(w), height: Double(h),
                                               showChart: tile.showChart, zoneColored: tile.zoneColored,
                                               maxHR: tile.maxHR, window: nil, samples: [], values: [])
        return rect.insetBy(dx: -StudioHRTileRaster.margin(look) - 16, dy: -StudioHRTileRaster.margin(look) - 16)
    }

    // MARK: Acceptance 3: the same base brightness with and without a tile

    /// An export with a heart-rate tile has the same video under it as one without: away from the
    /// tile the pixels are the same. (The Core Animation tool's export drew the base 4–11 levels
    /// darker on the phone, prompt 319's fourth pass.) On the preview path (no encoder) they are
    /// equal; through the export's encoder they may differ by a level where a block is coded
    /// differently, never by a shift of the whole picture.
    /// The 99th percentile of the base's difference through the export's encoder. The phone's encoder codes the
    /// blocks next to the tile a little differently: 3 at frame 3 on an iPhone 13 Pro Max (prompt 319's fifth pass;
    /// mean 0.064, brightness 119.55 / 119.54, preview identical), 2 on the simulator.
    static var exportP99Limit: Int {
        #if targetEnvironment(simulator)
        2
        #else
        3
        #endif
    }

    func testTheBaseIsTheSameWithAndWithoutTheTile() async throws {
        let fixture = try fixture()
        let with = try scene(ref: "ref-hr-tile")
        var without = with
        without.heartRateTile = nil
        let box = tileBox(StudioOverlayReference.tile, canvas: CGSize(width: 540, height: 960))
        for path in StudioSelfCheck.RenderPath.allCases {
            let a = try await StudioGoldenRenderer.frames(of: with, fixture: fixture, path: path)
            let b = try await StudioGoldenRenderer.frames(of: without, fixture: fixture, path: path)
            for (frame, (x, y)) in zip(with.frames, zip(a, b)) {
                let d = baseDifference(x, y, outside: box)
                print(String(format: "StudioHRTileCompositorTests: base %@ f%d: max %d, p99 %d, mean %.3f, "
                             + "brightness with %.2f / without %.2f over %d pixels",
                             path.rawValue, frame, d.max, d.p99, d.mean, d.brightA, d.brightB, d.count))
                XCTAssertGreaterThan(d.count, 300_000, "most of the frame is compared")
                XCTAssertEqual(d.brightA, d.brightB, accuracy: 0.5, "\(path.rawValue) f\(frame): the base is not darker or lighter")
                XCTAssertLessThan(d.mean, 0.5, "\(path.rawValue) f\(frame)")
                XCTAssertLessThanOrEqual(d.p99, Self.exportP99Limit, "\(path.rawValue) f\(frame)")
                if path == .preview { XCTAssertEqual(d.max, 0, "preview f\(frame): not one pixel of the base changes") }
            }
        }
    }

    /// The Studio export of a project with a tile has no Core Animation tool any more, and no
    /// post-processing (acceptance 4).
    func testTheStudioExportHasNoCoreAnimationTool() async throws {
        let fixture = try fixture()
        let scene = try scene(ref: "ref-hr-tile-transition")
        for forPlayback in [false, true] {
            let (_, vc, _) = try await StudioGoldenRenderer.assemble(scene, fixture: fixture, composer: StudioComposer(),
                                                                    forPlayback: forPlayback)
            XCTAssertNil(vc?.animationTool)
            let instructions = try XCTUnwrap(vc?.instructions as? [StudioCompositionInstruction])
            XCTAssertTrue(instructions.allSatisfy { !$0.enablePostProcessing })
            XCTAssertEqual(StudioComposer.overlayFeed(of: vc)?.hrLayers.count, 2, "one tile per clip")
        }
    }

    // MARK: The tile on the simulator

    /// The compositor draws the tile with its glyphs (the simulator's Core Animation tool drew no
    /// letters): near-white pixels of "152" in the hero's slot, the zone-coloured curve, the glass
    /// darkening the picture under the card.
    func testTheCompositorDrawsTheTileWithItsNumber() async throws {
        let fixture = try fixture()
        let scene = try scene(ref: "ref-hr-tile")
        let frames = try await StudioGoldenRenderer.frames(of: scene, fixture: fixture, path: .export)
        let image = try XCTUnwrap(frames.first)
        let tile = StudioOverlayReference.tile
        let rect = CGRect(x: 540 * (tile.centerX - tile.width / 2), y: 960 * (tile.centerY - tile.height / 2),
                          width: 540 * tile.width, height: 960 * tile.height)
        var white = 0, saturated = 0
        for y in Int(rect.minY) ..< Int(rect.maxY) {
            for x in Int(rect.minX) ..< Int(rect.maxX) {
                let i = (y * image.width + x) * 4
                let r = Int(image.rgba[i]), g = Int(image.rgba[i + 1]), b = Int(image.rgba[i + 2])
                if min(r, g, b) > 200 { white += 1 }
                if max(r, g, b) - min(r, g, b) > 130 { saturated += 1 }
            }
        }
        print("StudioHRTileCompositorTests: tile white \(white), saturated \(saturated)")
        XCTAssertGreaterThan(white, 1500, "the number's glyphs")
        XCTAssertGreaterThan(saturated, 150, "the zone-coloured curve")
        // The quarter under the card's left top is darker than the same quarter outside it.
        let inside = (Int(rect.minY) + 6) * image.width + Int(rect.minX) + 30
        let outside = (Int(rect.minY) - 60) * image.width + Int(rect.minX) + 30
        XCTAssertLessThan(Int(image.rgba[inside * 4]) + 40, Int(image.rgba[outside * 4]), "the glass")
    }

    // MARK: Acceptance 6: drawn once per reading, under the budget

    /// Thirty frames of a clip whose number changes once draw two faces and the dot's few colours,
    /// not thirty pictures: a moving dot does not draw the tile again.
    func testTheTileIsDrawnOncePerReading() throws {
        let a = UUID()
        let slots = [StudioRenderPlan.HRSlot(clipID: a, startSec: 0, durationSec: 1, ownedStartSec: 0, ownedEndSec: 1)]
        let feed = StudioOverlayFeed(overlays: [], canvas: CGSize(width: 1080, height: 1920), totalDuration: 1,
                                     isLive: false, hrSlots: slots,
                                     heartRate: .init(clipHRByID: [a: StudioClipHRContent(
                                        samples: StudioGoldenScene.heartRate, tile: StudioGoldenScene.goldenTile)]))
        StudioOverlayRaster.removeAll()
        let before = StudioOverlayRaster.drawCount
        var looks = Set<StudioRenderPlan.OverlayLook>()
        for frame in 0 ..< 30 {
            for (layer, _) in feed.visible(at: Double(frame) / 30) {
                XCTAssertNotNil(StudioOverlayRaster.picture(for: layer.look))
                looks.insert(layer.look)
            }
        }
        let faces = looks.filter { if case .hrTile = $0 { return true } else { return false } }
        XCTAssertEqual(faces.count, 2, "118, then 131")
        XCTAssertEqual(StudioOverlayRaster.drawCount - before, looks.count, "each picture drawn once")
        XCTAssertLessThan(looks.count, 10, "two faces and a few dot colours for thirty frames")
    }

    /// A long clip whose number changes every step makes many faces: the least recently used go,
    /// and the pictures kept stay under the 80 MB budget (the tile's are never pinned): forty faces
    /// of a big 1080×1920 tile are about twice the budget.
    func testTheTilesPicturesStayUnderTheBudget() throws {
        let a = UUID()
        let values = (0 ..< 40).map { "\(80 + $0)" }
        let segments = values.enumerated().map { i, v in
            HROverlayValues.Segment(reading: HROverlayValues.Reading(text: v, hex: "#FF9500", value: v, unit: "BPM"),
                                    start: Double(i) / 40, end: Double(i + 1) / 40)
        }
        var tile = StudioGoldenScene.goldenTile
        tile.width = 0.9; tile.height = 0.4
        tile.metrics = [ResolvedTileMetric(metricRaw: HROverlayMetric.bpm.rawValue, segments: segments)]
        let slots = [StudioRenderPlan.HRSlot(clipID: a, startSec: 0, durationSec: 40, ownedStartSec: 0, ownedEndSec: 40)]
        let feed = StudioOverlayFeed(overlays: [], canvas: CGSize(width: 1080, height: 1920), totalDuration: 40,
                                     isLive: true, hrSlots: slots,
                                     heartRate: .init(clipHRByID: [a: StudioClipHRContent(
                                        samples: StudioGoldenScene.heartRate, tile: tile)]))
        StudioOverlayRaster.removeAll()
        var biggest = 0
        for second in 0 ..< 40 {
            for (layer, _) in feed.visible(at: Double(second) + 0.5) {
                let picture = try XCTUnwrap(StudioOverlayRaster.picture(for: layer.look))
                biggest = max(biggest, StudioOverlayRaster.bytes(of: picture))
            }
            XCTAssertLessThanOrEqual(StudioOverlayRaster.keptBytes, StudioOverlayRaster.byteBudget, "second \(second)")
        }
        XCTAssertGreaterThan(biggest * 40, StudioOverlayRaster.byteBudget, "the faces together are over the budget")
        StudioOverlayRaster.removeAll()
    }

    // MARK: The tile's opacity

    /// The tile fades as one group (face and dot together), as the Core Animation tool faded the
    /// tile's layer tree: below full opacity the curve under the dot does not show through it.
    /// Drawn by `StudioCompositor.compose` over black, read in the blend's encoded values: at the
    /// dot's centre a tile at 50 % is half the tile at 100 % (faded apart, the face under the dot
    /// would add a quarter of itself).
    func testTheTileFadesAsOneGroup() throws {
        let canvas = CGSize(width: 540, height: 960)
        let id = UUID()
        func pixel(opacity: Double) throws -> (rgb: [Double], center: CGPoint) {
            var tile = StudioOverlayReference.tile
            tile.opacity = opacity
            let feed = StudioOverlayFeed(
                overlays: [], canvas: canvas, totalDuration: 1, isLive: false,
                hrSlots: [StudioRenderPlan.HRSlot(clipID: id, startSec: 0, durationSec: 1, ownedStartSec: 0, ownedEndSec: 1)],
                heartRate: .init(clipHRByID: [id: StudioClipHRContent(samples: StudioGoldenScene.heartRate, tile: tile)]))
            let instruction = StudioCompositionInstruction(
                timeRange: CMTimeRange(start: .zero, duration: CMTime(value: 1, timescale: 1)), canvas: canvas,
                background: .black, main: [], pips: [], overlays: feed)
            let t = 0.5
            let layer = try XCTUnwrap(feed.hrLayers.first)
            let dot = try XCTUnwrap(StudioRenderPlan.hrDot(layer, at: t))
            let size = StudioHRTileRaster.dotSize(dot.look)
            // The dot's picture lands on whole pixels; its centre pixel is inside its core disc.
            let x = (dot.center.x - size.width / 2).rounded() + floor(size.width / 2)
            let y = (dot.center.y - size.height / 2).rounded() + floor(size.height / 2)
            let image = StudioCompositor.compose(instruction, at: t) { _ in nil }
                .transformed(by: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: canvas.height))
            var rgba = [UInt8](repeating: 0, count: 4)
            StudioCompositor.context.render(image, toBitmap: &rgba, rowBytes: 4,
                                            bounds: CGRect(x: x, y: canvas.height - y - 1, width: 1, height: 1),
                                            format: .RGBA8, colorSpace: StudioCompositor.videoColorSpace)
            return (rgba.prefix(3).map(Double.init), CGPoint(x: x, y: y))
        }
        let full = try pixel(opacity: 1), half = try pixel(opacity: 0.5)
        print("StudioHRTileCompositorTests: dot centre \(full.center): 100 % \(full.rgb), 50 % \(half.rgb)")
        XCTAssertGreaterThan(full.rgb.max() ?? 0, 100, "the dot is there")
        for c in 0 ..< 3 {
            XCTAssertEqual(half.rgb[c], full.rgb[c] / 2, accuracy: 3, "channel \(c): one fade for face and dot")
        }
    }

    // MARK: The editor

    private final class Available: StudioMediaAvailabilityChecking, @unchecked Sendable {
        func statuses(for localIdentifiers: [String]) async -> [String: StudioAssetStatus] {
            Dictionary(uniqueKeysWithValues: localIdentifiers.map { ($0, StudioAssetStatus.available) })
        }
        func download(localIdentifier: String,
                      progress: @escaping @MainActor @Sendable (Double) -> Void) async throws {}
    }

    /// A Studio over one 3 s clip filmed 100 s into a session whose heart rate rises from 100 to
    /// 160 bpm (max HR 150 on the session), opened with the view's order: `onAppear` (the first
    /// preview build), then the heart-rate tile on, the overlay context NOT loaded yet. The
    /// preview's feed has the clip's slot, as the composer gives it.
    @MainActor
    private func studioWithHeartRate() async throws
        -> (vm: StudioEditorViewModel, feed: StudioOverlayFeed, container: ModelContainer) {
        let container = try ModelContainer(
            for: Schema(SnappetSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let series = stride(from: 0.0, through: 600, by: 1).map { HRPoint(t: $0, bpm: 100 + $0 / 10) }
        let session = WorkoutSession(routineName: "HR", startedAt: start, completedAt: start.addingTimeInterval(600),
                                     hrSeries: series, maxHR: 150, restHR: 60)
        let media = SessionMedia(sessionID: session.id, localIdentifier: "CLIP-311", kind: .video,
                                 offsetSec: 100, durationSec: 3)
        let project = StudioProject(sessionID: session.id, title: "Tile")
        let clip = TimelineClip(sessionMediaID: media.id, localIdentifier: media.localIdentifier,
                                isPhoto: false, order: 0, trimStart: 0, trimEnd: 3)
        project.clips = [clip]
        container.mainContext.insert(session)
        container.mainContext.insert(media)
        container.mainContext.insert(project)
        try container.mainContext.save()
        let vm = StudioEditorViewModel(project: project, context: container.mainContext,
                                       visibleClipMediaIDs: nil, availability: Available())
        vm.bakedAssetProbe = { _ in BakedAssetProbe(hasEditedRendition: nil, currentDuration: nil) }
        vm.sourceDurationLoader = { _ in 3 }
        await vm.onAppear()
        await vm.previewBuildsFinished()
        let feed = StudioOverlayFeed(
            overlays: [], canvas: CGSize(width: 1080, height: 1920), totalDuration: 3, isLive: true,
            hrSlots: [StudioRenderPlan.HRSlot(clipID: clip.id, startSec: 0, durationSec: 3, ownedStartSec: 0, ownedEndSec: 3)])
        vm.useOverlayFeedForTests(feed)
        if vm.hrTile == nil { vm.toggleHROverlay() }
        return (vm, feed, container)
    }

    /// The view loads the overlay context (the session's max HR, the profile) after the first
    /// preview build. The preview's tile then takes it at once, as the export does; before the
    /// review fix it kept the 190 fallback until the next overlay edit (preview ≠ export).
    @MainActor
    func testThePreviewsTileTakesTheContextLoadedAfterTheFirstBuild() async throws {
        let (vm, feed, container) = try await studioWithHeartRate()
        _ = container
        let before = try XCTUnwrap(feed.hrLayers.first, "the clip's tile is in the preview's feed")
        XCTAssertEqual(before.tile.maxHR, HeartRateZone.defaultMaxHR, "no context yet: the fallback")
        vm.loadOverlayContext(profile: UserHRProfile.empty)
        let after = try XCTUnwrap(feed.hrLayers.first)
        XCTAssertEqual(after.tile.maxHR, 150, "the session's max HR, without another edit")
        XCTAssertEqual(after.tile, try XCTUnwrap(vm.clipHRContent().values.first?.tile), "the export's tile")
    }

    /// The per-clip heart rate is resolved again only when something it reads changes, not on
    /// every overlay edit (a text drag, a slider tick).
    @MainActor
    func testTheClipsHeartRateIsNotResolvedAgainForATextEdit() async throws {
        let (vm, _, container) = try await studioWithHeartRate()
        _ = container
        vm.loadOverlayContext(profile: UserHRProfile.empty)
        _ = vm.clipHRContent()
        let resolved = vm.clipHRResolveCount
        vm.addText("Hello")
        let id = try XCTUnwrap(vm.overlays.first?.id)
        for i in 0 ..< 10 { vm.setOverlayPosition(id, normalized: CGPoint(x: 0.1 + Double(i) / 20, y: 0.5)) }
        XCTAssertEqual(vm.clipHRResolveCount, resolved, "text edits read the cache")
        vm.setTileOpacity(0.6)
        XCTAssertEqual(vm.clipHRResolveCount, resolved + 1, "a tile edit resolves once")
        vm.setOverlayContext(maxHR: 170, restHR: 60, kcal: nil, hrv: .empty)
        XCTAssertEqual(vm.clipHRResolveCount, resolved + 2, "a new context resolves once")
        XCTAssertEqual(vm.clipHRContent().values.first?.tile?.maxHR, 170)
    }

    /// A drag of the tile hides it from the preview's compositor (the canvas draws it meanwhile)
    /// and shows it again after; a tile edit changes the feed in place, without a rebuild.
    @MainActor
    func testTheEditorHandsTheTileOverAndUpdatesTheFeed() async throws {
        let (vm, feed, container) = try await studioWithHeartRate()
        _ = container
        vm.loadOverlayContext(profile: UserHRProfile.empty)
        XCTAssertTrue(vm.compositorDrawsHRTile)
        XCTAssertNotNil(vm.hrTile)
        XCTAssertEqual(feed.hrLayers.count, 1, "the clip's tile is in the preview's feed")
        let builds = vm.previewBuildCount

        vm.hrTileGestureChanged(true)
        XCTAssertEqual(feed.hidden, [StudioRenderPlan.hrTileOverlayID], "the compositor leaves the tile out")
        XCTAssertEqual(vm.liveOverlayID, StudioRenderPlan.hrTileOverlayID)
        vm.hrTileGestureChanged(true)   // a second report changes nothing
        XCTAssertEqual(feed.hidden, [StudioRenderPlan.hrTileOverlayID])
        feed.markRendered(feed.generation)
        for _ in 0 ..< 100 where !vm.canvasDrawsHRTile { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(vm.canvasDrawsHRTile, "from the first frame without it, the canvas draws the tile")

        let before = feed.hrLayers
        vm.setTileFrame(center: CGPoint(x: 0.3, y: 0.3), size: CGSize(width: 0.5, height: 0.2))
        vm.hrTileGestureChanged(false)
        XCTAssertNil(vm.liveOverlayID)
        XCTAssertEqual(feed.hidden, [])
        let moved = try XCTUnwrap(feed.hrLayers.first)
        XCTAssertNotEqual(feed.hrLayers, before)
        XCTAssertEqual(moved.rect.midX, 1080 * 0.3, accuracy: 1e-6, "the feed has the dropped frame")
        XCTAssertEqual(moved.rect.width, 1080 * 0.5, accuracy: 1e-6)
        feed.markRendered(feed.generation)
        for _ in 0 ..< 100 where vm.canvasDrawsHRTile { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(vm.canvasDrawsHRTile, "the compositor has it back")
        XCTAssertEqual(vm.previewBuildCount, builds, "a tile edit does not rebuild the preview")
    }
}
