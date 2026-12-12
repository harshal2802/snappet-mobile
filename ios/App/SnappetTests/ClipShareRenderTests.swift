import XCTest
import AVFoundation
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
