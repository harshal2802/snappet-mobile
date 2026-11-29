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
        try await Self.guarded(seconds: 900) {
            let clips = try await Self.clips(count: 5, seconds: 40)
            let run = try await Self.pipeline(clips: clips, events: FeedbackLogFixture.synthetic())
            XCTAssertNotNil(run.tuning, "the synthetic log must tune in a scene weight, or scoring never runs")
            XCTAssertFalse(run.highlights.isEmpty)
            XCTAssertEqual(run.stats.framesPlanned, 30, "6 frames per 40 s clip")
            XCTAssertLessThan(run.sceneSeconds, SceneSampling.Budget.standard.seconds + 1.5,
                              "scene scoring of five 40 s clips took \(run.sceneSeconds) s")

            // The cache, without time limits: a loaded machine must not turn a partial first read into a
            // "second reel decoded frames" failure.
            let scorer = Self.scorer(clips, budget: .generous)
            let first = try await Self.pipeline(clips: clips, events: FeedbackLogFixture.synthetic(), scorer: scorer)
            let again = try await Self.pipeline(clips: clips, events: FeedbackLogFixture.synthetic(), scorer: scorer)
            XCTAssertEqual(first.stats.framesDecoded, 30)
            XCTAssertEqual(again.stats.framesDecoded, 0, "the second reel of the same clips reads from the cache")
            XCTAssertEqual(again.stats.framesFromCache, 30)
            XCTAssertEqual(again.highlights, first.highlights)
        }
    }

    /// The tuning's effect survives the sampling: on the fixture clips the reel features the same clips
    /// as one frame a second (the old scorer) did, in full-length (session) and trimmed (week) reels.
    /// No time limits here, so a busy machine cannot change the frames read.
    func testSampledScoresPickTheSameClipsAsEverySecond() async throws {
        try await Self.guarded(seconds: 900) {
            let clips = try await Self.clips(count: 5, seconds: 40)
            let events = FeedbackLogFixture.synthetic()
            let sampledScorer = Self.scorer(clips, budget: .generous)
            for trimmed in [false, true] {
                let dense = try await Self.pipeline(clips: clips, events: events, trimmed: trimmed,
                                                    scorer: Self.scorer(clips, budget: .everySecond))
                let sampled = try await Self.pipeline(clips: clips, events: events, trimmed: trimmed, scorer: sampledScorer)
                print("PICKS trimmed=\(trimmed) everySecond=\(Self.describe(dense.highlights)) "
                      + "sampled=\(Self.describe(sampled.highlights))")
                XCTAssertEqual(Set(sampled.highlights.map(\.mediaItemId)), Set(dense.highlights.map(\.mediaItemId)),
                               "trimmed \(trimmed): \(Self.describe(sampled.highlights)) vs \(Self.describe(dense.highlights))")
            }
            // The scene term still moves the pick: with the tuning the session reel differs from without.
            let tuned = try await Self.pipeline(clips: clips, events: events, scorer: sampledScorer)
            let untuned = try await Self.pipeline(clips: clips, events: [], scorer: sampledScorer)
            XCTAssertNotEqual(Self.describe(tuned.highlights), Self.describe(untuned.highlights))
        }
    }

    /// One clip whose video never arrives (Photos never answers) neither holds the reel nor starves the
    /// other clips: they are scored, the stuck clip is unavailable, and the next reel does not ask again.
    func testOneStuckClipDoesNotStarveTheOthers() async throws {
        try await Self.guarded(seconds: 900) {
            let real = try await Self.clips(count: 3, seconds: 40, offset: 100)
            let stuck = MediaItem(id: "stuck", kind: .video, startOffset: 0, duration: 40)
            let calls = Counter()
            let urls = Dictionary(uniqueKeysWithValues: real.map { ($0.media.id, $0.url) })
            let scorer = SceneScorer(assetSource: { ids in
                var out: [String: SceneScorer.Source] = [:]
                for id in ids {
                    if id == "stuck" {
                        out[id] = .init(version: nil, load: {
                            calls.add()
                            await withCheckedContinuation { (_: CheckedContinuation<Void, Never>) in }   // never answers
                            return nil
                        })
                    } else if let url = urls[id] {
                        out[id] = .init(version: nil, load: { AVURLAsset(url: url) })
                    }
                }
                return out
            // Only the stuck clip's load is short; real decodes get a generous limit (a loaded machine).
            }, budget: .init(perClip: 6, total: 36, minSpacing: 1, seconds: 120, loadSeconds: 1, frameSeconds: 10))
            let media = [stuck] + real.map(\.media)
            let clock = ContinuousClock()

            let first = await scorer.scene(for: media)
            XCTAssertNotNil(first.visualScore)
            XCTAssertFalse(first.stats.hitTimeLimit, "the stuck clip's own limit ended it, not the reel's")
            XCTAssertEqual(first.stats.framesRead, 18, "the three other clips: 6 frames each")
            XCTAssertEqual(first.stats.requestsTimedOut, 1)
            XCTAssertEqual(first.stats.clipsUnavailable, 0, "one strike: another chance next reel")

            // Second strike: asked once more, then given up.
            let second = await scorer.scene(for: media)
            XCTAssertEqual(second.stats.framesDecoded, 0)
            XCTAssertEqual(second.stats.framesRead, 18)
            XCTAssertEqual(second.stats.requestsTimedOut, 1)
            XCTAssertEqual(calls.value, 2)

            let start = clock.now
            let third = await scorer.scene(for: media)
            XCTAssertLessThan(clock.now - start, .seconds(5), "the third reel waits on nothing")
            XCTAssertEqual(third.stats.framesRead, 18)
            XCTAssertEqual(third.stats.requestsTimedOut, 0)
            XCTAssertGreaterThanOrEqual(third.stats.clipsUnavailable, 1)
            XCTAssertEqual(calls.value, 2, "the given-up clip is not asked for again")
        }
    }

    /// A clip whose video is only in iCloud takes the mean this reel and is looked at again next reel
    /// (the person may have downloaded it); it is never given up.
    func testANotLocalClipIsAskedAgainNextReel() async throws {
        try await Self.guarded(seconds: 60) {
            let calls = Counter()
            let clip = MediaItem(id: "cloud", kind: .video, startOffset: 0, duration: 40)
            let scorer = SceneScorer(assetSource: { ids in
                Dictionary(uniqueKeysWithValues: ids.map { ($0, SceneScorer.Source(version: nil, load: {
                    calls.add()
                    return nil
                })) })
            }, budget: .generous)
            for _ in 0 ..< 3 {
                let scene = await scorer.scene(for: [clip])
                XCTAssertNil(scene.visualScore)
                XCTAssertGreaterThanOrEqual(scene.stats.clipsNotLocal, 1)
                XCTAssertEqual(scene.stats.clipsUnavailable, 0)
            }
            XCTAssertGreaterThanOrEqual(calls.value, 3, "asked again on every reel")
        }
    }

    /// The whole read stops at the reel's limit even when every request ignores it.
    func testAStuckReelReturnsAtTheTimeLimit() async throws {
        try await Self.guarded(seconds: 60) {
            let clip = MediaItem(id: "stuck", kind: .video, startOffset: 0, duration: 40)
            let scorer = SceneScorer(assetSource: { ids in
                Dictionary(uniqueKeysWithValues: ids.map { ($0, SceneScorer.Source(version: nil, load: {
                    await withCheckedContinuation { (_: CheckedContinuation<Void, Never>) in }
                    return nil
                })) })
            }, budget: .init(perClip: 6, total: 36, minSpacing: 1, seconds: 0.5, loadSeconds: 30, frameSeconds: 30))
            let clock = ContinuousClock()
            let start = clock.now
            let scene = await scorer.scene(for: [clip])
            XCTAssertNil(scene.visualScore)
            XCTAssertLessThan(clock.now - start, .seconds(3))
            XCTAssertTrue(scene.stats.hitTimeLimit)
            // Cut off by the REEL's limit: no strike, not given up.
            XCTAssertEqual(scene.stats.requestsTimedOut, 0)
            XCTAssertEqual(scene.stats.clipsUnavailable, 0)
            try await Task.sleep(for: .milliseconds(200))   // let the cancelled reader finish
            let again = await scorer.scene(for: [clip])
            XCTAssertEqual(again.stats.clipsUnavailable, 0, "tried again on the next reel")
            XCTAssertEqual(again.stats.requestsTimedOut, 0)
        }
    }

    /// A frame that fails to decode is tried once more on a later reel, then left alone.
    func testAFailedFrameIsRetriedOnce() async throws {
        try await Self.guarded(seconds: 60) {
            let bad = try Self.notAVideo("scene-not-a-video-1.mov")
            let clip = MediaItem(id: "bad", kind: .video, startOffset: 0, duration: 4)
            let scorer = SceneScorer(assetSource: { ids in
                Dictionary(uniqueKeysWithValues: ids.map { ($0, SceneScorer.Source(version: nil, load: { AVURLAsset(url: bad) })) })
            }, budget: .generous)
            let first = await scorer.scene(for: [clip])
            let second = await scorer.scene(for: [clip])
            let third = await scorer.scene(for: [clip])
            XCTAssertEqual(first.stats.framesFailed, 5, "a 4 s clip: 5 frames, none decodes")
            XCTAssertEqual(second.stats.framesFailed, 5, "tried once more")
            XCTAssertEqual(third.stats.framesFailed, 0, "then left alone")
            XCTAssertNil(third.visualScore)
        }
    }

    /// Over the cache's limit, the least recently used clip OUTSIDE the current reel goes; the current
    /// reel's clips stay even when the reel alone is over the limit.
    func testTheCacheEvictsOutsideTheCurrentReel() async throws {
        try await Self.guarded(seconds: 60) {
            let bad = try Self.notAVideo("scene-not-a-video-2.mov")
            let scorer = SceneScorer(assetSource: { ids in
                Dictionary(uniqueKeysWithValues: ids.map { ($0, SceneScorer.Source(version: nil, load: { AVURLAsset(url: bad) })) })
            }, budget: .generous, maxCachedClips: 2)
            func clips(_ ids: [String]) -> [MediaItem] {
                ids.enumerated().map { MediaItem(id: $1, kind: .video, startOffset: Double($0) * 10, duration: 2) }
            }
            _ = await scorer.scene(for: clips(["a", "b", "c"]))
            XCTAssertEqual(scorer.cachedClipCount, 3, "nothing of the current reel is evicted mid-reel")

            // Least recently used goes: x, then y, then x again; z must evict y.
            let lru = SceneScorer(assetSource: { ids in
                Dictionary(uniqueKeysWithValues: ids.map { ($0, SceneScorer.Source(version: nil, load: { AVURLAsset(url: bad) })) })
            }, budget: .generous, maxCachedClips: 2)
            _ = await lru.scene(for: clips(["x"]))
            _ = await lru.scene(for: clips(["y"]))
            _ = await lru.scene(for: clips(["x"]))
            _ = await lru.scene(for: clips(["z"]))
            XCTAssertTrue(lru.isCached(id: "x", modified: nil))
            XCTAssertFalse(lru.isCached(id: "y", modified: nil), "y was the least recently used")
            XCTAssertTrue(lru.isCached(id: "z", modified: nil))
        }
    }

    func testSleepMillisecondsIsClamped() {
        XCTAssertEqual(SceneSampling.sleepMilliseconds(1.5), 1500)
        XCTAssertEqual(SceneSampling.sleepMilliseconds(-1), 0)
        XCTAssertEqual(SceneSampling.sleepMilliseconds(1e300), 86_400_000)
        XCTAssertEqual(SceneSampling.sleepMilliseconds(.infinity), 86_400_000)
    }

    private static func notAVideo(_ name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try Data("not a video".utf8).write(to: url)
        return url
    }

    final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        func add() { lock.withLock { n += 1 } }
        var value: Int { lock.withLock { n } }
    }

    // MARK: - Measuring (opt-in)

    func testMeasureReelPickTimes() async throws {
        try await Self.guarded(seconds: 3600) {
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
    }

    /// A hard cap on a test (prompt 323: CI hung 70 min). The body runs in its own task; past `seconds`
    /// the test FAILS instead of hanging (the timer is a dispatch timer, so a full thread pool cannot
    /// stop it).
    static func guarded(seconds: Double, file: StaticString = #filePath, line: UInt = #line,
                        _ body: @escaping @Sendable () async throws -> Void) async throws {
        let outcome: Result<Void, any Error>? = await SceneScorer.race(seconds: seconds) {
            do { try await body(); return .success(()) } catch { return .failure(error) }
        }
        guard let outcome else {
            XCTFail("timed out after \(Int(seconds)) s", file: file, line: line)
            return
        }
        try outcome.get()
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
        return SceneScorer(assetSource: { ids in
            var out: [String: SceneScorer.Source] = [:]
            for id in ids { if let url = urls[id] { out[id] = .init(version: nil, load: { AVURLAsset(url: url) }) } }
            return out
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
            let result = await scorer.scene(for: media)
            if let score = result.visualScore { scene = SceneHighlightSelector(visualScore: score) }
            stats = result.stats
            frames = stats.framesRead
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

    /// Prompt 323, CI 2026-11-29: the CI simulator's encoder reported `-12900` (a compression property not
    /// supported) and the old writer loop then waited forever for a failed writer. Now a failed writer is
    /// an error; the keyframe/bitrate settings are tried first, then the encoder's defaults; if neither
    /// works the test is SKIPPED with the reason (this machine cannot make the test video), never hung.
    static func video(seconds: Int, seed: Int) async throws -> URL {
        let url = cacheDir.appendingPathComponent("v-\(seconds)-\(seed).mov")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        do {
            try await write(seconds: seconds, seed: seed, to: url, phoneLikeSettings: true)
        } catch {
            do {
                try await write(seconds: seconds, seed: seed, to: url, phoneLikeSettings: false)
            } catch {
                throw XCTSkip("this machine cannot write the H.264 test video: \(error)")
            }
        }
        return url
    }

    private struct WriterBox: @unchecked Sendable { let writer: AVAssetWriter }

    private static func write(seconds: Int, seed: Int, to url: URL, phoneLikeSettings: Bool) async throws {
        let tmp = cacheDir.appendingPathComponent("tmp-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let width = 1080, height = 1920, fps: Int32 = 15
        let writer = try AVAssetWriter(outputURL: tmp, fileType: .mov)
        var settings: [String: Any] = [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width,
                                       AVVideoHeightKey: height]
        if phoneLikeSettings {
            settings[AVVideoCompressionPropertiesKey] = [AVVideoMaxKeyFrameIntervalKey: Int(fps) * 2,
                                                         AVVideoAverageBitRateKey: 6_000_000]
        }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        var frame: Int64 = 0
        let deadline = ContinuousClock.now + .seconds(240)
        for second in 0 ..< seconds {
            let buffer = try pixelBuffer(width: width, height: height, second: second, seed: seed)
            for _ in 0 ..< fps {
                // A writer that failed never becomes ready again: stop, don't spin (prompt 323, CI).
                while !input.isReadyForMoreMediaData {
                    if writer.status == .failed { throw writer.error ?? CocoaError(.fileWriteUnknown) }
                    if ContinuousClock.now > deadline { throw CocoaError(.fileWriteUnknown) }
                    try await Task.sleep(for: .milliseconds(2))
                }
                guard adaptor.append(buffer, withPresentationTime: CMTime(value: frame, timescale: fps)) else {
                    throw writer.error ?? CocoaError(.fileWriteUnknown)
                }
                frame += 1
            }
        }
        input.markAsFinished()
        let box = WriterBox(writer: writer)
        guard await SceneScorer.race(seconds: 120, { await box.writer.finishWriting() }) != nil else {
            writer.cancelWriting()
            throw CocoaError(.fileWriteUnknown)
        }
        if writer.status != .completed { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: tmp, to: url)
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
