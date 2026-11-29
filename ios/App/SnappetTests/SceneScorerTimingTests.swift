import XCTest
import AVFoundation
import CoreGraphics
import HighlightEngine
@testable import Snappet

/// Prompt 323: how long the reel maker takes to pick its clips when the person has highlight feedback.
///
/// The measuring runs are opt-in (`SNAPPET_MEASURE_SCENE=1`, passed as `TEST_RUNNER_SNAPPET_MEASURE_SCENE`):
/// they write a 5-minute video and print `MEASURE` lines. A local run may also point
/// `SNAPPET_REAL_FEEDBACK_LOG` at a copy of a real `highlight-feedback.jsonl`; nothing of it is printed
/// except its line count and the weights it tunes to. The always-on test checks the budget on five
/// short clips.
final class SceneScorerTimingTests: XCTestCase {

    private static var measuring: Bool { ProcessInfo.processInfo.environment["SNAPPET_MEASURE_SCENE"] == "1" }

    // MARK: - Always on

    /// Five 40 s clips (the phone pass of prompt 319 had three to five) with the synthetic 298-line log:
    /// the clips are scored in a few seconds, not minutes, and a second reel of them reads no frame again.
    func testFiveShortClipsWithFeedbackScoreInAFewSeconds() async throws {
        let clips = try await Self.clips(count: 5, seconds: 40)
        let run = try await Self.pipeline(clips: clips, events: FeedbackLogFixture.synthetic())
        XCTAssertNotNil(run.tuning, "the synthetic log must tune in a scene weight, or scoring never runs")
        XCTAssertFalse(run.highlights.isEmpty)
        XCTAssertEqual(run.stats.framesPlanned, 30, "6 frames per 40 s clip")
        XCTAssertLessThan(run.sceneSeconds, SceneSampling.Budget.standard.seconds + 1.5,
                          "scene scoring of five 40 s clips took \(run.sceneSeconds) s")

        let again = try await Self.pipeline(clips: clips, events: FeedbackLogFixture.synthetic(), scorer: run.scorer)
        XCTAssertEqual(again.stats.framesDecoded, 0, "the second reel of the same clips reads from the cache")
        XCTAssertEqual(again.highlights, run.highlights)
    }

    /// The tuning's effect survives the sampling: on the fixture clips the reel features the same clips
    /// as one frame a second (the old scorer) did, in full-length (session) and trimmed (week) reels.
    func testSampledScoresPickTheSameClipsAsEverySecond() async throws {
        let clips = try await Self.clips(count: 5, seconds: 40)
        let events = FeedbackLogFixture.synthetic()
        for trimmed in [false, true] {
            let dense = try await Self.pipeline(clips: clips, events: events, trimmed: trimmed,
                                                scorer: Self.scorer(clips, budget: .everySecond))
            let sampled = try await Self.pipeline(clips: clips, events: events, trimmed: trimmed)
            print("PICKS trimmed=\(trimmed) everySecond=\(Self.describe(dense.highlights)) "
                  + "sampled=\(Self.describe(sampled.highlights))")
            XCTAssertEqual(Set(sampled.highlights.map(\.mediaItemId)), Set(dense.highlights.map(\.mediaItemId)),
                           "trimmed \(trimmed): \(Self.describe(sampled.highlights)) vs \(Self.describe(dense.highlights))")
        }
        // The scene term still moves the pick: with the tuning the session reel differs from without.
        let tuned = try await Self.pipeline(clips: clips, events: events)
        let untuned = try await Self.pipeline(clips: clips, events: [])
        XCTAssertNotEqual(Self.describe(tuned.highlights), Self.describe(untuned.highlights))
    }

    /// A clip whose video never arrives (an asset that never resolves, a frame that never decodes) cannot
    /// hold the reel: the scorer returns at its time limit with what it has.
    func testAStuckClipReturnsAtTheTimeLimit() async throws {
        let clip = MediaItem(id: "stuck", kind: .video, startOffset: 0, duration: 40)
        let scorer = SceneScorer(assetSource: { _ in
            try? await Task.sleep(for: .seconds(60))
            return nil
        }, budget: .init(perClip: 6, total: 36, minSpacing: 1, seconds: 0.5))
        let clock = ContinuousClock()
        let start = clock.now
        let score = await scorer.visualScore(for: [clip])
        XCTAssertNil(score)
        XCTAssertLessThan(clock.now - start, .seconds(3))
        XCTAssertTrue(scorer.lastStats.hitTimeLimit)
    }

    // MARK: - Measuring (opt-in)

    func testMeasureReelPickTimes() async throws {
        try XCTSkipUnless(Self.measuring, "set SNAPPET_MEASURE_SCENE=1 to measure")
        let short = try await Self.clips(count: 5, seconds: 40)
        let long = try await Self.clips(count: 1, seconds: 300, offset: 10_000)
        var logs: [(String, [HighlightFeedbackEvent])] = [("empty", []), ("synthetic", FeedbackLogFixture.synthetic())]
        if let path = ProcessInfo.processInfo.environment["SNAPPET_REAL_FEEDBACK_LOG"] {
            logs.append(("real", FeedbackStore(filename: URL(fileURLWithPath: path).lastPathComponent,
                                               directory: URL(fileURLWithPath: path).deletingLastPathComponent())
                .exportAll()))
        }
        for (name, events) in logs {
            for (shape, clips) in [("5x40s", short), ("1x300s", long)] {
                for (budgetName, budget) in [("everySecond", SceneSampling.Budget.everySecond), ("standard", .standard)] {
                    let first = try await Self.pipeline(clips: clips, events: events,
                                                        scorer: Self.scorer(clips, budget: budget))
                    let second = try await Self.pipeline(clips: clips, events: events, scorer: first.scorer)
                    print("MEASURE budget=\(budgetName) log=\(name) lines=\(events.count) clips=\(shape) "
                          + "tuning=\(first.tuning.map { "hr\($0.hrWeight)/scene\($0.sceneWeight)" } ?? "none") "
                          + "replay=\(Self.ms(first.replaySeconds))ms scene=\(Self.ms(first.sceneSeconds))ms "
                          + "frames=\(first.frames) decode=\(Self.ms(first.stats.decodeSeconds))ms "
                          + "vision=\(Self.ms(first.stats.visionSeconds))ms limit=\(first.stats.hitTimeLimit) "
                          + "engine=\(Self.ms(first.engineSeconds))ms again.scene=\(Self.ms(second.sceneSeconds))ms "
                          + "picks=\(Self.describe(first.highlights))")
                }
            }
        }
    }

    // MARK: - The reel maker's pick, as `ReelViewModel.generate` runs it

    struct Run {
        let tuning: FeedbackReplay.TunedWeighting?
        let highlights: [Highlight]
        let replaySeconds: Double
        let sceneSeconds: Double
        let engineSeconds: Double
        let frames: Int
        let stats: SceneScorer.Stats
        let scorer: SceneScorer
    }

    static func scorer(_ clips: [Clip], budget: SceneSampling.Budget = .standard) -> SceneScorer {
        let urls = Dictionary(uniqueKeysWithValues: clips.map { ($0.media.id, $0.url) })
        return SceneScorer(assetSource: { id in
            urls[id].map { SceneScorer.Source(asset: AVURLAsset(url: $0), version: nil) }
        }, budget: budget)
    }

    static func describe(_ highlights: [Highlight]) -> String {
        highlights.map { "\($0.mediaItemId)@\(Int($0.atOffset))" }.joined(separator: ",")
    }

    /// Replay the log → tuning; with tuning, score the clips' scenes; then the engine's pick.
    static func pipeline(clips: [Clip], events: [HighlightFeedbackEvent],
                         trimmed: Bool = false, scorer: SceneScorer? = nil) async throws -> Run {
        let scorer = scorer ?? Self.scorer(clips)
        let clock = ContinuousClock()

        var t = clock.now
        let tuning = FeedbackReplay.tunedWeighting(from: FeedbackReplay.replay(events))
        let replay = seconds(clock.now - t)

        let media = clips.map(\.media)
        let end = media.map(\.endOffset).max() ?? 0
        let workout = Workout(activity: .other, duration: end + 30,
                              hr: stride(from: 0.0, through: end + 30, by: 5).map { HRSample(t: $0, bpm: 60 + $0 / 2) },
                              restBpm: 60, maxBpm: 190, media: media)

        t = clock.now
        var scene = SceneHighlightSelector()
        var frames = 0
        var stats = SceneScorer.Stats()
        if tuning != nil {
            // As `AppModel.sceneSelector(for:)` does.
            if let score = await scorer.visualScore(for: media) { scene = SceneHighlightSelector(visualScore: score) }
            stats = scorer.lastStats
            frames = stats.framesDecoded + stats.framesFromCache
        }
        let sceneTime = seconds(clock.now - t)

        t = clock.now
        var parts: [(any HighlightSelector, Double)] = [(HRHighlightSelector(), tuning?.hrWeight ?? 0.6),
                                                        (EffortAlignedSelector(windows: []), 0.4)]
        if let tuning { parts.append((scene, tuning.sceneWeight)) }
        let base = HighlightConfig.preset(for: .other)
        let result = HighlightEngine(selector: FusionSelector(parts), planner: ReelPlanner(targetDuration: nil),
                                     feedback: NullFeedbackSink())
            .generate(for: workout, config: trimmed ? base : base.fullLength())
        let engine = seconds(clock.now - t)
        return Run(tuning: tuning, highlights: result.highlights, replaySeconds: replay, sceneSeconds: sceneTime,
                   engineSeconds: engine, frames: frames, stats: stats, scorer: scorer)
    }

    // MARK: - Generated clips

    struct Clip { let media: MediaItem; let url: URL }

    /// `count` generated videos of `seconds` each, 1080×1920 H.264 at 15 fps with a key frame every 2 s
    /// (about what a phone records), placed 60 s apart from `offset`. Each second shows a pattern whose
    /// detail differs by clip and by second, with some seconds blurred flat, so scene scores vary.
    static func clips(count: Int, seconds: Int, offset: Double = 0) async throws -> [Clip] {
        var out: [Clip] = []
        var start = offset
        for index in 0 ..< count {
            let url = try await video(seconds: seconds, seed: index + Int(offset))
            out.append(Clip(media: MediaItem(id: "clip-\(Int(offset))-\(index)", kind: .video,
                                             startOffset: start, duration: Double(seconds)), url: url))
            start += Double(seconds) + 60
        }
        return out
    }

    private static let cacheDir: URL = {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("scene-timing", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static func video(seconds: Int, seed: Int) async throws -> URL {
        let url = cacheDir.appendingPathComponent("v-\(seconds)-\(seed).mov")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        let tmp = cacheDir.appendingPathComponent("tmp-\(UUID().uuidString).mov")
        let width = 1080, height = 1920, fps: Int32 = 15
        let writer = try AVAssetWriter(outputURL: tmp, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoMaxKeyFrameIntervalKey: Int(fps) * 2,
                                              AVVideoAverageBitRateKey: 6_000_000]
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        var frame: Int64 = 0
        for second in 0 ..< seconds {
            let buffer = try pixelBuffer(width: width, height: height, second: second, seed: seed)
            for _ in 0 ..< fps {
                while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
                adaptor.append(buffer, withPresentationTime: CMTime(value: frame, timescale: fps))
                frame += 1
            }
        }
        input.markAsFinished()
        await writer.finishWriting()
        if let error = writer.error { throw error }
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: tmp, to: url)
        return url
    }

    private static func pixelBuffer(width: Int, height: Int, second: Int, seed: Int) throws -> CVPixelBuffer {
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferCGImageCompatibilityKey: true] as CFDictionary, &pb)
        guard let pb else { throw CocoaError(.fileWriteUnknown) }
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: width, height: height, bitsPerComponent: 8,
                            bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        // Deterministic per (seed, second): some seconds flat ("blurry/empty"), others a checkerboard whose
        // cell size and coverage vary.
        let h = (seed &* 7919 &+ second &* 104_729) % 97
        let gray = CGFloat(h % 10) / 10
        ctx.setFillColor(gray: gray, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if h % 3 != 0 {
            let cell = 8 + (h % 6) * 8
            let rows = height * (1 + h % 4) / 4
            ctx.setFillColor(gray: 1 - gray, alpha: 1)
            for y in stride(from: 0, to: rows, by: cell) {
                for x in stride(from: 0, to: width, by: cell) where ((x / cell) + (y / cell)) % 2 == 0 {
                    ctx.fill(CGRect(x: x, y: y, width: cell, height: cell))
                }
            }
        }
        return pb
    }

    private static func seconds(_ d: Duration) -> Double {
        Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18
    }
    private static func ms(_ s: Double) -> Int { Int((s * 1000).rounded()) }
}

/// A made-up feedback log with the shape and size of a real one (298 lines: 279 shown, 6 kept, 6 exported,
/// 5 regenerated, 2 reordered, over three configs), so the reel maker tunes in a scene weight exactly as a
/// person's log does. No real data: invented workout ids, offsets and times.
enum FeedbackLogFixture {
    static func synthetic() -> [HighlightFeedbackEvent] {
        // (config, shown, kept, exported (all "high"), regenerated, reordered)
        let configs: [(String, Int, Int, Int, Int, Int)] = [
            ("sm9_lag6_l60_s40_g20", 195, 1, 1, 2, 2),
            ("sm9_lag6_l65_s35_g18", 57, 5, 5, 2, 0),
            ("sm5_lag6_l45_s55_g15", 27, 0, 0, 1, 0),
        ]
        var events: [HighlightFeedbackEvent] = []
        var clock = 1_700_000_000.0
        for (c, (config, shown, kept, exported, regenerated, reordered)) in configs.enumerated() {
            func event(_ action: HighlightFeedbackEvent.Action, _ n: Int, offset: Bool = true) {
                for i in 0 ..< n {
                    clock += 7
                    let workout = String(format: "00000000-0000-4000-8000-%012d", c * 1000 + i % 20)
                    events.append(HighlightFeedbackEvent(
                        workoutId: workout, activity: .other, action: action,
                        atOffset: offset ? Double(30 + (i * 37) % 900) : nil, score: offset ? 0.3 : nil,
                        highlightKind: offset ? .high : nil, selectorName: "FusionSelector",
                        configFingerprint: config, timestamp: clock))
                }
            }
            event(.shown, shown)
            event(.kept, kept)
            event(.exported, exported)
            event(.regenerated, regenerated, offset: false)
            event(.reordered, reordered, offset: false)
        }
        return events
    }
}
