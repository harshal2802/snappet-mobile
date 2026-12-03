import XCTest
import AVFoundation
@testable import Snappet

/// How long a Studio export with a heart-rate tile takes (prompt 311): 20 s at 1080×1920 (four
/// 5 s clips of `StudioGoldenSource.large`), each clip with a hero tile whose number changes 60
/// times, a zone pill and the chart. Measured the old way (the compositor draws the video, the Core
/// Animation tool the tile, as before prompt 311) and the new way (the compositor draws both).
///
/// Like `StudioOverlayExportTimingTests`, the full measurement runs only while the marker file
/// `SnappetTests/GoldenFrames/.timing` exists; the suite runs the same code on a small scene.
final class StudioHRTileExportTimingTests: XCTestCase {

    /// A hero tile with a live number that steps through `steps` readings, and a zone pill.
    static func tile(steps: Int = 60) -> ResolvedHRTile {
        let series = StudioGoldenScene.heartRate
        let bpm = (0 ..< steps).map { series[$0 * series.count / steps].bpm }
        func segments(_ reading: (Double) -> HROverlayValues.Reading) -> [HROverlayValues.Segment] {
            var out: [HROverlayValues.Segment] = []
            for (i, b) in bpm.enumerated() {
                let r = reading(b)
                if out.last?.reading == r { out[out.count - 1].end = Double(i + 1) / Double(steps); continue }
                out.append(.init(reading: r, start: Double(i) / Double(steps), end: Double(i + 1) / Double(steps)))
            }
            return out
        }
        let number = segments { b in
            let zone = HeartRateZone.forBpm(b, maxHR: 190)
            return HROverlayValues.Reading(text: "\(Int(b))", hex: zone.colorHex, value: "\(Int(b))", unit: "BPM")
        }
        let zone = segments { b in
            let z = HeartRateZone.forBpm(b, maxHR: 190)
            return HROverlayValues.Reading(text: z.pillLabel, hex: z.colorHex, value: z.pillLabel)
        }
        return ResolvedHRTile(
            templateRaw: HRTileTemplate.hero.rawValue, centerX: 0.5, centerY: 0.78, width: 0.8, height: 0.2,
            showChart: true, zoneColored: true, maxHR: 190, opacity: 1, window: nil,
            metrics: [ResolvedTileMetric(metricRaw: HROverlayMetric.bpm.rawValue, segments: number),
                      ResolvedTileMetric(metricRaw: HROverlayMetric.zone.rawValue, segments: zone)])
    }

    static func scene(source: StudioGoldenSource) -> StudioGoldenScene {
        StudioGoldenScene(id: "timed-hr", title: "Heart-rate tile",
                          clips: (0 ..< 4).map { StudioGoldenScene.clip(source, $0) }, heartRateTile: tile())
    }

    /// The export time of `scene`, the new way (`coreAnimation: false`) or the old way: the same
    /// composition with no tile in the compositor and the Core Animation tool drawing it.
    private func export(_ source: StudioGoldenSource, coreAnimation: Bool) async throws -> Double {
        let directory = StudioGoldenRenderer.newFixtureDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try StudioGoldenRenderer.makeFixture([source], in: directory)
        let scene = Self.scene(source: source)
        let composer = StudioComposer()
        var drawn = scene
        if coreAnimation { drawn.heartRateTile = nil }
        let (composition, built, mix) = try await StudioGoldenRenderer.assemble(drawn, fixture: fixture,
                                                                                composer: composer, forPlayback: false)
        var videoComposition = built
        if coreAnimation, let mutable = built?.mutableCopy() as? AVMutableVideoComposition {
            let placed = scene.clips.enumerated().map { i, _ in
                PlacedClipHR(startSec: source.seconds * Double(i), durationSec: source.seconds,
                             samples: StudioGoldenScene.heartRate, tile: scene.heartRateTile)
            }
            // The instructions must post-process for the tool, as before prompt 311.
            mutable.instructions = mutable.instructions.map {
                ($0 as? StudioCompositionInstruction)?.copied(postProcessing: true) ?? $0
            }
            mutable.animationTool = StudioOverlays.makeAnimationTool(
                overlays: [], canvas: mutable.renderSize, totalDuration: composition.duration.seconds, clipHR: placed)
            videoComposition = mutable
        }
        let clock = ContinuousClock()
        let started = clock.now
        let url = try await composer.export(composition: composition, videoComposition: videoComposition, audioMix: mix)
        let elapsed = clock.now - started
        try? FileManager.default.removeItem(at: url)
        return Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
    }

    /// The 20 s, 1080×1920 export, both ways. Prints the times.
    func testExportTimeWithATile() async throws {
        try XCTSkipUnless(FileManager.default.fileExists(atPath: StudioOverlayExportTimingTests.markerURL.path),
                          "touch SnappetTests/GoldenFrames/.timing to measure")
        let compositor = try await export(.large, coreAnimation: false)
        let tool = try await export(.large, coreAnimation: true)
        print(String(format: "StudioHRTileExportTimingTests: 20 s at 1080x1920 with a heart-rate tile per clip: "
                     + "compositor %.2f s (%.2fx real time), Core Animation tool %.2f s (%.2fx real time)",
                     compositor, 20 / max(0.001, compositor), tool, 20 / max(0.001, tool)))
    }

    /// The same code on 4 s at 180×320, in every run of the suite.
    func testTheTimedTileExportRuns() async throws {
        let compositor = try await export(.portraitA, coreAnimation: false)
        let tool = try await export(.portraitA, coreAnimation: true)
        XCTAssertGreaterThan(compositor, 0)
        XCTAssertGreaterThan(tool, 0)
    }
}
