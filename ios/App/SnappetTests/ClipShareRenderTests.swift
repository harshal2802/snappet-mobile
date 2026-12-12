import XCTest
import AVFoundation
import os
@testable import Snappet

/// "Share with heart rate" rendered (prompt 334): `ClipShareService.composition` and `render`, the
/// seam under `exportWithHeartRate`, driven with the golden fixture's videos in place of a Photos
/// video. The composition is the Studio compositor's; the file has the kept range, the video's own
/// upright size and its sound; and its frames are the frames a Studio export of the same clip and
/// tile gives. (What the frames look like is in the golden images `share-hr` and `share-hr-top`,
/// `StudioGoldenFrameTests`.)
final class ClipShareRenderTests: StudioFixtureTestCase {

    private func asset(_ source: StudioGoldenSource) throws -> AVURLAsset {
        AVURLAsset(url: try fixture().url(source))
    }

    private func sharePlan(_ id: String = "share-hr") throws -> ClipSharePlan.Plan {
        try XCTUnwrap(try scene(id).sharePlan)
    }

    // MARK: The composition

    /// The Studio's compositor draws it: its instructions, one overlay feed with the title as a
    /// layer and the tile as heart-rate content, and no Core Animation tool.
    func testTheCompositionIsTheStudioCompositors() async throws {
        let plan = try sharePlan()
        let built = await ClipShareService.composition(for: plan, asset: try asset(.portraitA))
        let (composition, videoComposition, audioMix) = try XCTUnwrap(built)
        let vc = try XCTUnwrap(videoComposition)
        XCTAssertTrue(vc.customVideoCompositorClass is StudioCompositor.Type)
        XCTAssertNil(vc.animationTool, "no Core Animation tool")
        XCTAssertEqual(vc.renderSize, CGSize(width: 180, height: 320), "the video's own size")
        XCTAssertEqual(vc.frameDuration, CMTime(value: 1, timescale: 30))
        XCTAssertNil(audioMix, "the clip's own sound at full volume needs no mix")
        // The kept range: 0.2 s to the end of the 1 s source.
        XCTAssertEqual(composition.duration.seconds, 0.8, accuracy: 1.0 / 60)
        let videoTracks = try await composition.loadTracks(withMediaType: .video)
        XCTAssertEqual(videoTracks.count, 1)
        let segment = try XCTUnwrap(videoTracks[0].segments.first { !$0.isEmpty })
        XCTAssertEqual(segment.timeMapping.source.start.seconds, 0.2, accuracy: 1.0 / 600)
        XCTAssertEqual(segment.timeMapping.target.start.seconds, 0, accuracy: 1.0 / 600)
        let soundTracks = try await composition.loadTracks(withMediaType: .audio)
        XCTAssertEqual(soundTracks.count, 1, "the source has sound")

        let instructions = try XCTUnwrap(vc.instructions as? [StudioCompositionInstruction])
        XCTAssertEqual(instructions.count, 1)
        XCTAssertEqual(instructions[0].canvas, CGSize(width: 180, height: 320))
        let feed = try XCTUnwrap(StudioComposer.overlayFeed(of: vc))
        XCTAssertFalse(feed.isLive)
        // The title: one layer, where the pure scene puts it for the block Core Text measures.
        let scene = try XCTUnwrap(ClipShareScene.make(plan, assetDuration: 1, orientedSize: CGSize(width: 180, height: 320)))
        let title = try XCTUnwrap(scene.title)
        let expected = try XCTUnwrap(scene.titleLayer(blockSize: StudioClipTitleRaster.blockSize(title)))
        XCTAssertEqual(feed.layers, [expected])
        XCTAssertEqual(feed.fixedLayers, [expected])
        // The tile: the scene's placement, over the whole render.
        XCTAssertEqual(feed.hrLayers.count, 1)
        XCTAssertEqual(feed.placedHR.count, 1)
        let placed = try XCTUnwrap(feed.placedHR.first)
        let wanted = try XCTUnwrap(scene.placedHR.first)
        XCTAssertEqual(placed.tile, wanted.tile)
        XCTAssertEqual(placed.samples, wanted.samples)
        XCTAssertEqual(placed.startSec, 0, accuracy: 1e-9)
        XCTAssertEqual(placed.durationSec, composition.duration.seconds, accuracy: 1.0 / 60)
        XCTAssertEqual(placed.tile, ClipOverlayStyle.placed(try XCTUnwrap(plan.hr.tile), edge: .bottom,
                                                            canvas: CGSize(width: 180, height: 320)))
    }

    /// A video filmed sideways is shared upright, at its upright size.
    func testASidewaysVideoIsSharedUpright() async throws {
        var plan = try sharePlan()
        plan.localIdentifier = StudioGoldenSource.rotated.rawValue
        let built = await ClipShareService.composition(for: plan, asset: try asset(.rotated))
        let vc = try XCTUnwrap(try XCTUnwrap(built).1)
        XCTAssertEqual(vc.renderSize, CGSize(width: 180, height: 320))
        let instruction = try XCTUnwrap((vc.instructions as? [StudioCompositionInstruction])?.first)
        XCTAssertEqual(instruction.canvas, CGSize(width: 180, height: 320))
    }

    /// A video with no sound gets no sound track: an empty one fails the re-encode on a phone
    /// (-11838 / -16976).
    func testAVideoWithNoSoundGetsNoSoundTrack() async throws {
        let source = try asset(.portraitA)
        let sourceVideo = try await source.loadTracks(withMediaType: .video)
        let video = try XCTUnwrap(sourceVideo.first)
        let silent = AVMutableComposition()
        let track = try XCTUnwrap(silent.addMutableTrack(withMediaType: .video,
                                                         preferredTrackID: kCMPersistentTrackID_Invalid))
        try track.insertTimeRange(CMTimeRange(start: .zero, duration: CMTime(value: 600, timescale: 600)),
                                  of: video, at: .zero)
        let built = await ClipShareService.composition(for: try sharePlan(), asset: silent)
        let composition = try XCTUnwrap(built).0
        let soundTracks = try await composition.loadTracks(withMediaType: .audio)
        XCTAssertTrue(soundTracks.isEmpty)
        let videoTracks = try await composition.loadTracks(withMediaType: .video)
        XCTAssertEqual(videoTracks.count, 1)
    }

    /// Nothing to render: no composition (the caller shows "couldn't prepare").
    func testNoCompositionWhenNothingIsLeftAfterTheTrimStart() async throws {
        var plan = try sharePlan()
        plan.start = 0.98
        let built = await ClipShareService.composition(for: plan, asset: try asset(.portraitA))
        XCTAssertNil(built)
    }

    // MARK: The file

    /// The shared file: a temp `.mp4` under the share's own name, as long as the kept range, the
    /// video's own size, with its sound.
    func testRenderWritesTheSharedFile() async throws {
        let rendered = await ClipShareService.render(try sharePlan(), asset: try asset(.portraitA))
        let url = try XCTUnwrap(rendered)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertTrue(url.lastPathComponent.hasPrefix("snappet-clip-"), url.lastPathComponent)
        XCTAssertEqual(url.pathExtension, "mp4")
        XCTAssertEqual(url.deletingLastPathComponent().standardizedFileURL.path,
                       FileManager.default.temporaryDirectory.standardizedFileURL.path)
        let file = AVURLAsset(url: url)
        let duration = try await file.load(.duration).seconds
        XCTAssertEqual(duration, 0.8, accuracy: 0.05)
        let videoTracks = try await file.loadTracks(withMediaType: .video)
        let size = try await XCTUnwrap(videoTracks.first).load(.naturalSize)
        XCTAssertEqual(size, CGSize(width: 180, height: 320))
        let sound = try await file.loadTracks(withMediaType: .audio)
        XCTAssertEqual(sound.count, 1)
    }

    // MARK: The pictures are not kept

    /// The tile's and the title's pictures are forgotten when the render ends: only the Studio
    /// emptied the cache before, so a share would have left them for the app's life.
    func testNoPictureIsKeptAfterAShare() async throws {
        StudioOverlayRaster.removeAll()
        let drawnBefore = StudioOverlayRaster.drawCount
        let rendered = await ClipShareService.render(try sharePlan(), asset: try asset(.portraitA))
        let url = try XCTUnwrap(rendered)
        try? FileManager.default.removeItem(at: url)
        XCTAssertGreaterThan(StudioOverlayRaster.drawCount, drawnBefore, "the share drew its pictures")
        XCTAssertEqual(StudioOverlayRaster.keptBytes, 0)
    }

    /// The same when the render gives no file.
    func testNoPictureIsKeptAfterAShareThatFailed() async throws {
        StudioOverlayRaster.removeAll()
        let text = StudioRenderPlan.OverlayLook.clipTitle(try XCTUnwrap(shareTitle()))
        XCTAssertNotNil(StudioOverlayRaster.picture(for: text))
        XCTAssertGreaterThan(StudioOverlayRaster.keptBytes, 0)
        var plan = try sharePlan()
        plan.start = 0.98
        let rendered = await ClipShareService.render(plan, asset: try asset(.portraitA))
        XCTAssertNil(rendered)
        XCTAssertEqual(StudioOverlayRaster.keptBytes, 0)
    }

    private func shareTitle() throws -> StudioRenderPlan.ClipTitleLook? {
        try XCTUnwrap(ClipShareScene.make(try sharePlan(), assetDuration: 1,
                                          orientedSize: CGSize(width: 180, height: 320))).title
    }

    // MARK: A picture that cannot be drawn

    /// The compositor leaves out a picture that fails to draw. For a share that would be a file
    /// with no heart rate and no error, so there is no composition: the caller says "couldn't
    /// prepare". The tile's face, its dot and the title are each needed.
    func testNoCompositionWhenTheTileOrTheTitleCannotBeDrawn() async throws {
        let plan = try sharePlan()
        let asked = OSAllocatedUnfairLock(initialState: [String]())
        let kind = Self.kind
        let all = await ClipShareService.composition(for: plan, asset: try asset(.portraitA)) { look in
            asked.withLock { $0.append(kind(look)) }
            return true
        }
        XCTAssertNotNil(all)
        XCTAssertEqual(asked.withLock { $0 }, ["tile", "dot", "title"], "the first frame's pictures")
        for failing in ["tile", "dot", "title"] {
            let built = await ClipShareService.composition(for: plan, asset: try asset(.portraitA)) { look in
                kind(look) != failing
            }
            XCTAssertNil(built, "no share when the \(failing) cannot be drawn")
        }
        // A plan with a tile whose layer the composition does not have is a failure too.
        XCTAssertFalse(ClipShareService.firstFrameDraws(plan, title: nil, feed: nil) { _ in true })
        var bare = plan
        bare.hr.tile = nil
        XCTAssertTrue(ClipShareService.firstFrameDraws(bare, title: nil, feed: nil) { _ in true })
    }

    private static let kind: @Sendable (StudioRenderPlan.OverlayLook) -> String = { look in
        switch look {
        case .hrTile: return "tile"
        case .hrDot: return "dot"
        case .clipTitle: return "title"
        default: return "other"
        }
    }

    // MARK: The first frames of a trimmed clip

    /// The dot and the reading of the first frames are the same in the preview's composition and
    /// the export's: both ask one rule (`StudioRenderPlan.hrDot` / `hrTileLook`) with the frame's
    /// output time, and the clip's trim start (0.2 s here) is not part of that time. At the first
    /// frame the dot is at the chart's left end, and it moves to the right from there.
    func testThePreviewAndTheFileHaveTheSameDotAndReadingOnTheFirstFrames() async throws {
        let plan = try sharePlan()
        XCTAssertEqual(plan.start, 0.2, accuracy: 1e-9, "the scene's clip is trimmed at its start")
        let preview = await ClipShareService.composition(for: plan, asset: try asset(.portraitA), forPlayback: true)
        let export = await ClipShareService.composition(for: plan, asset: try asset(.portraitA))
        let previewLayer = try XCTUnwrap(StudioComposer.overlayFeed(of: try XCTUnwrap(preview).1)?.hrLayers.first)
        let exportLayer = try XCTUnwrap(StudioComposer.overlayFeed(of: try XCTUnwrap(export).1)?.hrLayers.first)
        XCTAssertEqual(previewLayer, exportLayer)
        XCTAssertEqual(exportLayer.slotStartSec, 0, accuracy: 1e-9, "the slot starts with the kept range")
        XCTAssertEqual(exportLayer.slotDurationSec, 0.8, accuracy: 1.0 / 60)
        let chart = try XCTUnwrap(exportLayer.chartRect)
        var lastX = -CGFloat.infinity
        for frame in 0 ... 5 {
            let t = Double(frame) / 30
            let a = try XCTUnwrap(StudioRenderPlan.hrDot(previewLayer, at: t))
            let b = try XCTUnwrap(StudioRenderPlan.hrDot(exportLayer, at: t))
            XCTAssertEqual(a.center, b.center, "frame \(frame)")
            XCTAssertEqual(a.look, b.look, "frame \(frame)")
            XCTAssertEqual(StudioRenderPlan.hrTileLook(previewLayer, at: t), StudioRenderPlan.hrTileLook(exportLayer, at: t))
            XCTAssertGreaterThan(b.center.x, lastX, "frame \(frame): the dot moves right")
            lastX = b.center.x
        }
        let first = try XCTUnwrap(StudioRenderPlan.hrDot(exportLayer, at: 0))
        XCTAssertEqual(first.center.x, exportLayer.rect.minX + chart.minX, accuracy: 1e-6, "the chart's left end")
    }

    /// The same, measured in the pictures: on frames 0 to 5 the dot's white disc is at the plan's
    /// place in the preview and in the exported file, and at the same place in both (well inside
    /// the 6.6 px it moves from one frame to the next). So the two paths show the same moment of
    /// the trimmed clip's heart rate; what differs between them on these frames is the encoder's
    /// rendering of a small bright disc on a dark tile (prompt 334's results have the numbers).
    func testTheDotIsAtTheSamePlaceInThePreviewAndTheFileOnTheFirstFrames() async throws {
        if Self.isRecording { return XCTFail(Self.recordingMessage) }
        var share = try scene("share-hr")
        let early = Array(0 ... 5), reference = 18
        share.frames = early + [reference]
        let built = await ClipShareService.composition(for: try XCTUnwrap(share.sharePlan), asset: try asset(.portraitA))
        let layer = try XCTUnwrap(StudioComposer.overlayFeed(of: try XCTUnwrap(built).1)?.hrLayers.first)
        var measured: [StudioSelfCheck.RenderPath: [CGPoint]] = [:]
        for path in StudioSelfCheck.RenderPath.allCases {
            let images = try await StudioGoldenRenderer.frames(of: share, fixture: try fixture(), path: path)
            let far = try XCTUnwrap(images.last)
            for (frame, image) in zip(early, images) {
                let planned = try XCTUnwrap(StudioRenderPlan.hrDot(layer, at: Double(frame) / 30)).center
                let found = try XCTUnwrap(Self.whiteCentre(in: image, notIn: far, around: planned),
                                          "\(path.rawValue) frame \(frame): no dot near \(planned)")
                measured[path, default: []].append(found)
                print(String(format: "DOT334 %@ f%d planned %.2f,%.2f found %.2f,%.2f", path.rawValue, frame,
                             planned.x, planned.y, found.x, found.y))
                XCTAssertEqual(found.x, planned.x, accuracy: 1.5, "\(path.rawValue) frame \(frame)")
                XCTAssertEqual(found.y, planned.y, accuracy: 1.5, "\(path.rawValue) frame \(frame)")
            }
        }
        let preview = try XCTUnwrap(measured[.preview]), export = try XCTUnwrap(measured[.export])
        for (frame, (a, b)) in zip(early, zip(preview, export)) {
            XCTAssertEqual(a.x, b.x, accuracy: 0.75, "frame \(frame)")
            XCTAssertEqual(a.y, b.y, accuracy: 0.75, "frame \(frame)")
        }
    }

    /// The centre of what is white in `image` and not in `other` (a frame with the dot elsewhere),
    /// within 8 px of `point`: the dot's white disc. Weighted by how much whiter a pixel is.
    private static func whiteCentre(in image: StudioGoldenImage, notIn other: StudioGoldenImage,
                                    around point: CGPoint) -> CGPoint? {
        guard image.width == other.width, image.height == other.height else { return nil }
        func white(_ img: StudioGoldenImage, _ x: Int, _ y: Int) -> Int {
            let i = (y * img.width + x) * 4
            return Int(min(img.rgba[i], img.rgba[i + 1], img.rgba[i + 2]))
        }
        var sum = 0.0, sx = 0.0, sy = 0.0
        let reach = 8
        for y in max(0, Int(point.y) - reach) ... min(image.height - 1, Int(point.y) + reach) {
            for x in max(0, Int(point.x) - reach) ... min(image.width - 1, Int(point.x) + reach) {
                let w = Double(max(0, white(image, x, y) - white(other, x, y) - 40))
                sum += w
                sx += w * (Double(x) + 0.5)
                sy += w * (Double(y) + 0.5)
            }
        }
        return sum > 0 ? CGPoint(x: sx / sum, y: sy / sum) : nil
    }

    // MARK: The same frames as a Studio export

    /// A share with no title and a Studio export of the same clip, trimmed the same, with the same
    /// tile at the same place, give the same frames: one renderer, so the tile's look, its place,
    /// its number on each frame and its dot cannot differ between the two.
    func testAShareHasTheFramesOfAStudioExportOfTheSameClipAndTile() async throws {
        if Self.isRecording { return XCTFail(Self.recordingMessage) }
        var share = try scene("share-hr")
        share.share?.title = nil
        let plan = try XCTUnwrap(share.sharePlan)
        let canvas = CGSize(width: 180, height: 320)
        // With the first frame and frame 3: the golden images start at frame 6 (see
        // `testTheDotIsAtTheSamePlaceInThePreviewAndTheFileOnTheFirstFrames`), and here both sides
        // come down the same path, so the encoder is the same on both.
        share.frames = [0, 3] + share.frames
        var studio = StudioGoldenScene(id: "studio-twin", title: "The Studio's export of the shared clip",
                                       aspect: .original, clips: share.clips, frames: share.frames)
        studio.heartRateTile = ClipOverlayStyle.placed(try XCTUnwrap(plan.hr.tile), edge: .bottom, canvas: canvas)
        XCTAssertNil(studio.sharePlan, "built by the Studio's own assemble call")
        for path in StudioSelfCheck.RenderPath.allCases {
            let shared = try await StudioGoldenRenderer.frames(of: share, fixture: try fixture(), path: path)
            let exported = try await StudioGoldenRenderer.frames(of: studio, fixture: try fixture(), path: path)
            XCTAssertEqual(shared.count, share.frames.count)
            for (frame, (a, b)) in zip(share.frames, zip(shared, exported)) {
                let result = StudioGoldenCompare.compare(actual: a, golden: b, tolerance: production(path))
                if !result.passed {
                    attach(a, "share-f\(frame)-\(path.rawValue)")
                    attach(b, "studio-f\(frame)-\(path.rawValue)")
                }
                XCTAssertTrue(result.passed, "\(path.rawValue) frame \(frame): \(result.summary)")
            }
        }
    }
}
