import Foundation
import AVFoundation
import Vision
import CoreImage
import Photos
import OSLog
import HighlightEngine

/// Wraps a non-Sendable value so it can cross an async continuation boundary (produced/consumed once).
private struct AssetBox: @unchecked Sendable { let value: AVAsset?; init(_ v: AVAsset?) { value = v } }

private let sceneLog = Logger(subsystem: "com.snappet.app", category: "SceneScorer")
private let scenePoints = OSSignposter(subsystem: "com.snappet.app", category: "SceneScorer")

/// Raw per-frame visual signals, each normalized to 0…1. PURE value type — testable without Vision.
struct SceneFrameSignals: Equatable, Sendable {
    var sharpness: Double   // focus energy (variance-of-Laplacian), relative within a clip
    var saliency: Double    // mean attention-based saliency (Vision)
    var presence: Double    // face/body coverage fraction (Vision)
}

/// PURE combination of the per-frame signals into one 0…1 scene score. No Vision/AVFoundation here, so
/// the scoring *decision* is unit-tested off-device (the fixture proof).
///
/// Sharpness is a **multiplicative gate**: a blurry frame can't be a highlight however salient — it kills
/// the score directly. Content (saliency + subject presence) is a `[0.5, 1.0]` multiplier, so an empty
/// frame is penalized (down to half) but a sharp, subjectless-but-fine frame isn't zeroed. Net: BOTH
/// blurry and empty frames are penalized; only sharp-AND-has-something scores high.
///
/// These are the scorer's INTERNAL weights — NOT the HR-vs-scene fusion weights, which come only from
/// replayed feedback (`FeedbackReplay.tunedWeighting`).
enum SceneScoring {
    static func score(_ s: SceneFrameSignals) -> Double {
        let content = 0.5 + 0.3 * s.saliency + 0.2 * s.presence   // [0.5, 1.0]
        return min(1, max(0, s.sharpness * content))
    }

    /// Relative-normalize sharpness + saliency across the frames read (presence is already a 0…1
    /// coverage fraction), then combine. Divide-by-max keeps it scale-free — no magic absolute thresholds.
    static func normalizedScores(_ raw: [(offset: Double, signals: SceneFrameSignals)]) -> [(offset: Double, score: Double)] {
        let maxSharp = max(raw.map { $0.signals.sharpness }.max() ?? 0, 1e-9)
        let maxSal = max(raw.map { $0.signals.saliency }.max() ?? 0, 1e-9)
        return raw.map { entry in
            let n = SceneFrameSignals(sharpness: entry.signals.sharpness / maxSharp,
                                      saliency: entry.signals.saliency / maxSal,
                                      presence: entry.signals.presence)
            return (offset: entry.offset, score: score(n))
        }
    }
}

/// The thin PLATFORM EDGE for #83 Step 1: samples frames across a workout's video media and scores each
/// with Apple's Vision + Core Image (saliency, sharpness, face/body presence). Only the resulting scalar
/// scores cross into `HighlightEngine` (via `SceneHighlightSelector.visualScore`) — the engine stays
/// platform-free. Real-footage selection quality is device-verified; the off-device proof is the
/// synthesized blurry-vs-sharp fixture test (`SceneScorerTests`).
///
/// Prompt 323 (a reel waited minutes on "Building your reel…"): it reads only the frames `SceneSampling`
/// plans — a few per clip, a cap per reel — with one image generator per clip, and stops at the budget's
/// wall-clock limit even if a frame never comes back. Each frame's raw signals stay in memory keyed by the
/// asset and its modification date, so the next reel of the same clips decodes nothing. Runs off the main
/// actor and stops when its task is cancelled.
// `@unchecked Sendable`: the `CIContext` is documented thread-safe but not marked `Sendable`; the cache
// is guarded by `lock`.
final class SceneScorer: @unchecked Sendable {
    private let context = CIContext(options: [.useSoftwareRenderer: false])

    /// A clip's asset and its version (for the cache key). The app reads Photos; tests pass files.
    struct Source: @unchecked Sendable {
        let asset: AVAsset
        let version: Date?
    }
    typealias AssetSource = @Sendable (String) async -> Source?

    /// What one call did (the measurement and tests read it; the log prints it).
    struct Stats: Sendable, Equatable {
        var clips = 0
        var framesPlanned = 0
        var framesDecoded = 0
        var framesFromCache = 0
        var decodeSeconds = 0.0
        var visionSeconds = 0.0
        var seconds = 0.0
        var hitTimeLimit = false
    }

    private let assetSource: AssetSource?
    let budget: SceneSampling.Budget

    private let lock = NSLock()
    /// Raw signals per clip version (`SceneSampling.cacheKey`) per frame time (`timeKey`); a `nil` value
    /// is a frame that could not be decoded (not tried again).
    private var cache: [String: [Int: SceneFrameSignals?]] = [:]
    private static let maxCachedClips = 400
    private var _lastStats = Stats()
    var lastStats: Stats { lock.withLock { _lastStats } }

    init(assetSource: AssetSource? = nil, budget: SceneSampling.Budget = .standard) {
        self.assetSource = assetSource
        self.budget = budget
    }

    /// The `visualScore` for `SceneHighlightSelector`, keyed by **workout-offset seconds** (the engine
    /// timeline): for media at `startOffset S`, a frame read at media-time `t` maps to `S + t`, and an
    /// offset takes the nearest frame read from the same clip (`SceneSampling.Lookup`). Signals are
    /// normalized relative to the sharpest/most salient frame read, so the score ranks moments WITHIN the
    /// reel (all the selector needs). `nil` when nothing could be read — the caller then adds no scene
    /// term (HR-only), never a crash.
    @concurrent
    func visualScore(for media: [MediaItem]) async -> (@Sendable (Double) -> Double)? {
        let result = await read(media)
        guard !result.scores.isEmpty else { return nil }
        let lookup = SceneSampling.Lookup(scores: result.scores, clips: result.clips)
        return { lookup.score(at: $0) }
    }

    // MARK: - Reading frames within the budget

    private struct ReadResult {
        var scores: [(offset: Double, score: Double)]
        var clips: [(range: ClosedRange<Double>, offsets: [Double])]
    }

    /// One call's progress, written by the reading task and read when it ends or time runs out.
    private final class Progress: @unchecked Sendable {
        let lock = NSLock()
        var keys: [Int: String] = [:]
        var stats = Stats()
    }

    private func read(_ media: [MediaItem]) async -> ReadResult {
        let videos = media.filter { $0.kind == .video && $0.duration > 0.1 }
        guard !videos.isEmpty else { return ReadResult(scores: [], clips: []) }
        let interval = scenePoints.beginInterval("sceneScores", "\(videos.count) clips")
        let clock = ContinuousClock()
        let started = clock.now

        let counts = SceneSampling.frameCounts(videos.map { .init(id: $0.id, duration: $0.duration) }, budget: budget)
        let plan = zip(videos, counts).map { SceneSampling.times(duration: $0.duration, count: $1, budget: budget) }
        let clips = zip(videos, plan).map { item, times in
            (range: item.startOffset ... item.endOffset, offsets: times.map { item.startOffset + $0 })
        }
        let progress = Progress()
        progress.stats.clips = videos.count
        progress.stats.framesPlanned = plan.reduce(0) { $0 + $1.count }

        // The reading runs in its own task; this call returns when it is done or at the time limit,
        // whichever is first — a frame that never comes back cannot hold the reel.
        let finishedInTime = await Self.race(seconds: budget.seconds) { [self] in
            await self.readFrames(videos: videos, plan: plan, progress: progress)
        }

        let (keys, stats) = progress.lock.withLock { (progress.keys, progress.stats) }
        var raw: [(offset: Double, signals: SceneFrameSignals)] = []
        lock.withLock {
            for (i, item) in videos.enumerated() {
                guard let key = keys[i], let frames = cache[key] else { continue }
                for t in plan[i] {
                    if case .some(.some(let s)) = frames[SceneSampling.timeKey(t)] {
                        raw.append((offset: item.startOffset + t, signals: s))
                    }
                }
            }
            _lastStats = stats
            _lastStats.hitTimeLimit = !finishedInTime
            _lastStats.seconds = Self.seconds(clock.now - started)
        }
        let final = lastStats
        scenePoints.endInterval("sceneScores", interval)
        sceneLog.info("""
            Scene scores: \(raw.count, privacy: .public)/\(final.framesPlanned, privacy: .public) frames of \
            \(final.clips, privacy: .public) clips, \(final.framesDecoded, privacy: .public) decoded, \
            \(final.framesFromCache, privacy: .public) cached, \(final.seconds, format: .fixed(precision: 2), privacy: .public) s\
            \(final.hitTimeLimit ? " (time limit)" : "", privacy: .public)
            """)
        guard !raw.isEmpty else { return ReadResult(scores: [], clips: clips) }
        return ReadResult(scores: SceneScoring.normalizedScores(raw), clips: clips)
    }

    /// Resolve each clip, then decode the frames the cache lacks in `SceneSampling.readingOrder` (every
    /// clip's middle frame first), one generator per clip. Each frame goes into the cache as it is read.
    private func readFrames(videos: [MediaItem], plan: [[Double]], progress: Progress) async {
        // Each clip's version first (one Photos fetch for all), so a cached clip needs no video at all.
        var sources: [Int: Source] = [:]
        var phAssets: [Int: PHAsset] = [:]
        if assetSource == nil {
            let fetched = PHAsset.fetchAssets(withLocalIdentifiers: videos.map(\.id), options: nil)
            var byID: [String: PHAsset] = [:]
            fetched.enumerateObjects { asset, _, _ in byID[asset.localIdentifier] = asset }
            for (i, item) in videos.enumerated() {
                guard let asset = byID[item.id] else { continue }
                phAssets[i] = asset
                let key = SceneSampling.cacheKey(id: item.id, modified: asset.modificationDate ?? asset.creationDate)
                progress.lock.withLock { progress.keys[i] = key }
            }
        } else if let assetSource {
            for (i, item) in videos.enumerated() {
                if Task.isCancelled { return }
                guard let source = await assetSource(item.id) else { continue }
                sources[i] = source
                let key = SceneSampling.cacheKey(id: item.id, modified: source.version)
                progress.lock.withLock { progress.keys[i] = key }
            }
        }
        let keys = progress.lock.withLock { progress.keys }
        var generators: [Int: AVAssetImageGenerator] = [:]
        var unavailable: Set<Int> = []
        let clock = ContinuousClock()
        for (clip, time) in SceneSampling.readingOrder(plan) {
            if Task.isCancelled { return }
            guard let key = keys[clip], !unavailable.contains(clip) else { continue }
            let tk = SceneSampling.timeKey(time)
            if lock.withLock({ cache[key]?[tk] != nil }) {
                progress.lock.withLock { progress.stats.framesFromCache += 1 }
                continue
            }
            if sources[clip] == nil, let phAsset = phAssets[clip] {
                sources[clip] = await Self.photosVideo(phAsset)
            }
            guard let source = sources[clip] else { unavailable.insert(clip); continue }
            let gen = generators[clip] ?? Self.generator(for: source.asset)
            generators[clip] = gen
            let t0 = clock.now
            let image = try? await gen.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
            let t1 = clock.now
            let signals = image.map(frameSignals)
            let t2 = clock.now
            if Task.isCancelled && image == nil { return }   // cancelled mid-decode: not a bad frame
            lock.withLock {
                if cache[key] == nil, cache.count >= Self.maxCachedClips { cache.removeAll() }
                cache[key, default: [:]][tk] = .some(signals)
            }
            progress.lock.withLock {
                progress.stats.framesDecoded += 1
                progress.stats.decodeSeconds += Self.seconds(t1 - t0)
                progress.stats.visionSeconds += Self.seconds(t2 - t1)
            }
        }
    }

    /// Run `work` in its own task and return when it finishes (`true`) or after `seconds` (`false`, the
    /// work is cancelled). Cancelling the caller cancels the work too.
    private static func race(seconds: Double, _ work: @escaping @Sendable () async -> Void) async -> Bool {
        let worker = Task { await work() }
        let once = Once()
        let inTime: Bool = await withTaskCancellationHandler {
            await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
                once.set(done)
                Task {
                    await worker.value
                    once.resume(true)
                }
                if seconds.isFinite {
                    Task {
                        try? await Task.sleep(for: .milliseconds(Int(max(0, seconds) * 1000)))
                        once.resume(false)
                    }
                }
            }
        } onCancel: {
            worker.cancel()
            once.resume(false)
        }
        if !inTime { worker.cancel() }
        return inTime
    }

    /// Resumes a continuation exactly once, from whichever side gets there first.
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Bool, Never>?
        private var early: Bool?
        func set(_ c: CheckedContinuation<Bool, Never>) {
            let value: Bool? = lock.withLock {
                if let early { return early }
                continuation = c
                return nil
            }
            if let value { c.resume(returning: value) }
        }
        func resume(_ value: Bool) {
            let c: CheckedContinuation<Bool, Never>? = lock.withLock {
                if let c = continuation { continuation = nil; early = value; return c }
                if early == nil { early = value }
                return nil
            }
            c?.resume(returning: value)
        }
    }

    // MARK: - Vision / Core Image per-frame signals (the platform edge)

    /// Raw Vision + Core Image signals for one decoded frame. Internal so the fixture test can drive it
    /// with synthesized sharp-vs-blurry images (the off-device proof that the scorer penalizes blur/empty).
    /// The three Vision requests run in one handler pass.
    func frameSignals(_ cg: CGImage) -> SceneFrameSignals {
        let saliency = VNGenerateAttentionBasedSaliencyImageRequest()
        let faces = VNDetectFaceRectanglesRequest()
        let humans = VNDetectHumanRectanglesRequest()
        _ = try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([saliency, faces, humans])
        let boxes: [VNDetectedObjectObservation] = (faces.results ?? []) + (humans.results ?? [])
        return SceneFrameSignals(
            sharpness: sharpnessEnergy(CIImage(cgImage: cg)),
            saliency: Self.meanSaliency(saliency.results?.first),
            presence: Self.subjectCoverage(boxes)
        )
    }

    private static func generator(for asset: AVAsset) -> AVAssetImageGenerator {
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.requestedTimeToleranceBefore = .init(seconds: 0.5, preferredTimescale: 600)
        gen.requestedTimeToleranceAfter = .init(seconds: 0.5, preferredTimescale: 600)
        gen.maximumSize = CGSize(width: 480, height: 480)   // downscale: Vision/CI cost + plenty for scoring
        return gen
    }

    /// Focus measure = mean squared Laplacian response on the luma. Blurry frame → near 0; sharp → high.
    private func sharpnessEnergy(_ image: CIImage) -> Double {
        let mono = image.applyingFilter("CIPhotoEffectMono")
        let laplacian = mono.applyingFilter("CIConvolution3X3", parameters: [
            "inputWeights": CIVector(values: [0, 1, 0, 1, -4, 1, 0, 1, 0], count: 9),
            "inputBias": 0
        ])
        // Square the response (energy), then average over the frame.
        let squared = laplacian.applyingFilter("CIMultiplyCompositing",
                                               parameters: [kCIInputBackgroundImageKey: laplacian])
        let avg = squared.applyingFilter("CIAreaAverage",
                                         parameters: [kCIInputExtentKey: CIVector(cgRect: image.extent)])
        var px = [Float](repeating: 0, count: 4)
        context.render(avg, toBitmap: &px, rowBytes: 16,
                       bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf, colorSpace: nil)
        return Double((px[0] + px[1] + px[2]) / 3)
    }

    /// Mean attention-based saliency (0…1). Flat/empty frame → low; a clear subject → high.
    private static func meanSaliency(_ obs: VNSaliencyImageObservation?) -> Double {
        guard let buffer = obs?.pixelBuffer else { return 0 }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return 0 }
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        let stride = CVPixelBufferGetBytesPerRow(buffer) / MemoryLayout<Float>.size
        let ptr = base.assumingMemoryBound(to: Float.self)
        var sum: Double = 0
        for y in 0..<h { for x in 0..<w { sum += Double(ptr[y * stride + x]) } }
        let n = Double(w * h)
        return n > 0 ? min(1, max(0, sum / n)) : 0
    }

    /// Fraction of the frame covered by detected faces or human bodies (0…1). No subject → 0.
    private static func subjectCoverage(_ boxes: [VNDetectedObjectObservation]) -> Double {
        guard !boxes.isEmpty else { return 0 }
        // Union is overkill; the largest box is a good, cheap subject-prominence proxy (boundingBox is
        // already normalized 0…1, so area is a coverage fraction).
        let largest = boxes.map { $0.boundingBox.width * $0.boundingBox.height }.max() ?? 0
        return min(1, max(0, largest))
    }

    /// The video of a Photos asset, only when it is on the phone. Requested only for a clip with a frame
    /// the cache lacks.
    private static func photosVideo(_ phAsset: PHAsset) async -> Source? {
        let version = phAsset.modificationDate ?? phAsset.creationDate
        let boxed: AssetBox = await withCheckedContinuation { cont in
            let opts = PHVideoRequestOptions()
            // Scoring never downloads (prompt 323): a clip that is only in iCloud is not scored and takes
            // the reel's mean scene score (`SceneSampling.Lookup`), so it is neither helped nor hurt.
            opts.isNetworkAccessAllowed = false
            opts.deliveryMode = .highQualityFormat
            PHImageManager.default().requestAVAsset(forVideo: phAsset, options: opts) { avAsset, _, _ in
                cont.resume(returning: AssetBox(avAsset))
            }
        }
        return boxed.value.map { Source(asset: $0, version: version) }
    }

    private static func seconds(_ d: Duration) -> Double {
        Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18
    }
}
