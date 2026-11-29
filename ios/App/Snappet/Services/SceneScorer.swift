import Foundation
import AVFoundation
import Vision
import CoreImage
import Photos
import OSLog
import HighlightEngine

/// Wraps a non-Sendable value so it can cross an async boundary (produced/consumed once).
private struct Box<T>: @unchecked Sendable { let value: T; init(_ v: T) { value = v } }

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
    static func normalized(_ raw: [SceneFrameSignals]) -> [Double] {
        let maxSharp = max(raw.map(\.sharpness).max() ?? 0, 1e-9)
        let maxSal = max(raw.map(\.saliency).max() ?? 0, 1e-9)
        return raw.map {
            score(SceneFrameSignals(sharpness: $0.sharpness / maxSharp, saliency: $0.saliency / maxSal,
                                    presence: $0.presence))
        }
    }
}

/// The thin PLATFORM EDGE for #83 Step 1: samples frames across a workout's video media and scores each
/// with Apple's Vision + Core Image (saliency, sharpness, face/body presence). Only the resulting scalar
/// scores cross into `HighlightEngine` (via `SceneHighlightSelector.visualScore`) — the engine stays
/// platform-free. Real-footage selection quality is device-verified; the off-device proof is the
/// synthesized blurry-vs-sharp fixture test (`SceneScorerTests`).
///
/// Prompt 323 (a reel waited minutes on "Building your reel…"):
/// - it reads only the frames `SceneSampling` plans (a few per clip, a cap per reel), every clip's middle
///   frame first, up to `Budget.width` clips at a time, one image generator per clip;
/// - each Photos load and each frame decode has its own limit (`Budget.loadSeconds`, `frameSeconds`); a
///   clip that runs over gets a strike and the reel's mean score this reel; after `strikesToGiveUp` it
///   is given up until relaunch or until its modification date changes, so a stuck clip neither starves
///   the others nor costs every Regenerate again. The reel's own limit cutting a reader off is no strike;
/// - a clip whose video is only in iCloud takes the mean this reel and is looked at again next reel;
/// - timed-out or cancelled Photos requests are cancelled (`cancelImageRequest`);
/// - the whole read stops at `Budget.seconds` and when its task is cancelled;
/// - raw signals stay in memory per asset version and frame, so the next reel of the same clips decodes
///   nothing; a frame that failed to decode is tried once more on a later reel;
/// - at most one reader per clip at a time, across calls: a reel that meets a clip another reel is
///   reading skips it (mean score, `Stats.clipsBusy`), so two overlapping reels may pick differently.
// `@unchecked Sendable`: the `CIContext` is documented thread-safe but not marked `Sendable`; every
// mutable property is guarded by `lock`.
final class SceneScorer: @unchecked Sendable {
    private let context = CIContext(options: [.useSoftwareRenderer: false])

    /// A clip's version (for the cache key, cheap) and a way to load its video (may be slow). The app
    /// reads Photos; tests pass files and fakes.
    struct Source: Sendable {
        let version: Date?
        let load: @Sendable () async -> AVAsset?
    }
    /// Sources for a reel's clip ids, all at once (one Photos fetch). A missing id has no source.
    typealias AssetSource = @Sendable ([String]) -> [String: Source]

    /// What one call did (the measurement and tests read it; the log prints it).
    struct Stats: Sendable, Equatable {
        var clips = 0
        var framesPlanned = 0
        var framesRead = 0          // scored frames this reel used = framesDecoded + framesFromCache
        var framesDecoded = 0       // decoded by this call and used
        var framesFromCache = 0     // read earlier
        var framesFailed = 0
        var requestsTimedOut = 0    // a clip's own load or frame limit (a strike), not the reel's limit
        var clipsUnavailable = 0    // given up for the session (strikes)
        var clipsBusy = 0           // another reel is reading them right now: mean score this reel
        var clipsNotLocal = 0       // video only in iCloud: mean score this reel, looked at again next reel
        var decodeSeconds = 0.0
        var visionSeconds = 0.0
        var seconds = 0.0
        var hitTimeLimit = false
    }

    /// One call's answer: the selector's score (nil when nothing could be read) and what it did.
    struct Scene: Sendable {
        let visualScore: (@Sendable (Double) -> Double)?
        let stats: Stats
    }

    private let assetSource: AssetSource?
    let budget: SceneSampling.Budget
    private let maxCachedClips: Int

    private struct ClipEntry {
        var frames: [Int: SceneFrameSignals] = [:]
        var failures: [Int: Int] = [:]   // frame → failed decodes (tried at most twice)
        var lastUsed: UInt64 = 0
    }
    private let lock = NSLock()
    private var cache: [String: ClipEntry] = [:]   // by `SceneSampling.cacheKey`
    private var strikes: [String: Int] = [:]    // clip → times it ran over its own limit
    private var inFlight: Set<String> = []
    private var tick: UInt64 = 0

    init(assetSource: AssetSource? = nil, budget: SceneSampling.Budget = .standard, maxCachedClips: Int = 400) {
        self.assetSource = assetSource
        self.budget = budget
        self.maxCachedClips = maxCachedClips
    }

    /// The `visualScore` for `SceneHighlightSelector`, keyed by **workout-offset seconds** (the engine
    /// timeline): for media at `startOffset S`, a frame read at media-time `t` maps to `S + t`, and an
    /// offset takes the nearest frame read from its own clip (`SceneSampling.Lookup`). Signals are
    /// normalized relative to the sharpest/most salient frame read, so the score ranks moments WITHIN the
    /// reel (all the selector needs). `nil` when nothing could be read — the caller then adds no scene
    /// term (HR-only), never a crash.
    @concurrent
    func visualScore(for media: [MediaItem]) async -> (@Sendable (Double) -> Double)? {
        await scene(for: media).visualScore
    }

    /// `visualScore(for:)` with what the call did.
    @concurrent
    func scene(for media: [MediaItem]) async -> Scene {
        let videos = media.filter { $0.kind == .video && $0.duration > 0.1 }
        guard !videos.isEmpty else { return Scene(visualScore: nil, stats: Stats()) }
        let interval = scenePoints.beginInterval("sceneScores", "\(videos.count) clips")
        let clock = ContinuousClock()
        let started = clock.now

        let counts = SceneSampling.frameCounts(videos.map { .init(id: $0.id, duration: $0.duration) }, budget: budget)
        let plan = zip(videos, counts).map { SceneSampling.times(duration: $0.duration, count: $1, budget: budget) }
        let sources = assetSource?(videos.map(\.id)) ?? Self.photosSources(videos.map(\.id))
        let keys: [Int: String] = Dictionary(uniqueKeysWithValues: videos.enumerated().compactMap { i, item in
            sources[item.id].map { (i, SceneSampling.cacheKey(id: item.id, modified: $0.version)) }
        })
        let progress = Progress()
        progress.stats.clips = videos.count
        progress.stats.framesPlanned = plan.reduce(0) { $0 + $1.count }

        // The reading runs in its own task; this call returns when it is done or at the time limit,
        // whichever is first.
        let inTime = await Self.race(seconds: budget.seconds) { [self] in
            await self.readFrames(videos: videos, plan: plan, sources: sources, keys: keys, progress: progress)
        } != nil

        // This reel's frames, per clip, from the cache. Stats first: a reader cut off by the limit may
        // still store a frame after this point; it then counts as cached, so read = decoded + cached.
        var stats = progress.lock.withLock { progress.stats }
        var raw: [(clip: Int, offset: Double, signals: SceneFrameSignals)] = []
        lock.withLock {
            tick += 1
            for (i, item) in videos.enumerated() {
                guard let key = keys[i], var entry = cache[key] else { continue }
                entry.lastUsed = tick
                cache[key] = entry
                for t in plan[i] {
                    if let s = entry.frames[SceneSampling.timeKey(t)] {
                        raw.append((clip: i, offset: item.startOffset + t, signals: s))
                    }
                }
            }
        }
        stats.framesRead = raw.count
        stats.framesDecoded = min(stats.framesDecoded, raw.count)
        stats.framesFromCache = raw.count - stats.framesDecoded
        stats.hitTimeLimit = !inTime
        stats.seconds = Self.seconds(clock.now - started)
        scenePoints.endInterval("sceneScores", interval)
        sceneLog.info("""
            Scene scores: \(stats.framesRead, privacy: .public)/\(stats.framesPlanned, privacy: .public) frames of \
            \(stats.clips, privacy: .public) clips, \(stats.framesDecoded, privacy: .public) decoded, \
            \(stats.framesFromCache, privacy: .public) cached, \(stats.requestsTimedOut, privacy: .public) timed out, \
            \(stats.clipsUnavailable, privacy: .public) given up, \(stats.clipsBusy, privacy: .public) busy, \
            \(stats.clipsNotLocal, privacy: .public) not on the phone, \
            \(stats.seconds, format: .fixed(precision: 2), privacy: .public) s\
            \(stats.hitTimeLimit ? " (time limit)" : "", privacy: .public)
            """)
        guard !raw.isEmpty else { return Scene(visualScore: nil, stats: stats) }

        let scores = SceneScoring.normalized(raw.map(\.signals))
        let clips = videos.enumerated().map { i, item in
            SceneSampling.Lookup.Clip(range: item.startOffset ... item.endOffset,
                                      frames: zip(raw, scores).filter { $0.0.clip == i }.map { ($0.0.offset, $0.1) })
        }
        let lookup = SceneSampling.Lookup(clips: clips)
        return Scene(visualScore: { lookup.score(at: $0) }, stats: stats)
    }

    // MARK: - Reading frames within the budget

    /// One call's progress, written by the reading tasks and read when they end or time runs out.
    private final class Progress: @unchecked Sendable {
        let lock = NSLock()
        var stats = Stats()
        func add(_ change: (inout Stats) -> Void) { lock.withLock { change(&stats) } }
    }

    /// Two passes — every clip's middle frame, then the rest — each over the clips `Budget.width` at a
    /// time. A clip that another reel is reading, or that is unavailable, is skipped.
    private func readFrames(videos: [MediaItem], plan: [[Double]], sources: [String: Source],
                            keys: [Int: String], progress: Progress) async {
        let protected = Set(keys.values)
        let assets = AssetCache()
        for pass in SceneSampling.passes(plan) {
            if Task.isCancelled { return }
            await withTaskGroup(of: Void.self) { group in
                var running = 0
                for (clip, times) in pass {
                    guard let key = keys[clip], let source = sources[videos[clip].id] else { continue }
                    if running >= max(1, budget.width) { await group.next(); running -= 1 }
                    if Task.isCancelled { break }
                    group.addTask { [self] in
                        await self.readClip(key: key, source: source, times: times, assets: assets,
                                            protected: protected, progress: progress)
                    }
                    running += 1
                }
            }
        }
    }

    /// This call's loaded videos and generators, one per clip.
    private final class AssetCache: @unchecked Sendable {
        let lock = NSLock()
        var generators: [String: AVAssetImageGenerator] = [:]
        var doneForThisReel: Set<String> = []   // struck or not on the phone: not tried again this reel
    }

    private func readClip(key: String, source: Source, times: [Double], assets: AssetCache,
                          protected: Set<String>, progress: Progress) async {
        if assets.lock.withLock({ assets.doneForThisReel.contains(key) }) { return }
        enum Claim { case work([Double]), givenUp, busy }
        let claim: Claim = lock.withLock {
            if strikes[key, default: 0] >= budget.strikesToGiveUp { return .givenUp }
            let entry = cache[key]
            let todo = times.filter {
                let tk = SceneSampling.timeKey($0)
                return entry?.frames[tk] == nil && (entry?.failures[tk] ?? 0) < 2
            }
            if todo.isEmpty { return .work([]) }
            if inFlight.contains(key) { return .busy }
            inFlight.insert(key)
            return .work(todo)
        }
        let missing: [Double]
        switch claim {
        case .givenUp: progress.add { $0.clipsUnavailable += 1 }; return
        case .busy: progress.add { $0.clipsBusy += 1 }; return
        case .work(let todo): missing = todo
        }
        guard !missing.isEmpty else { return }
        defer { _ = lock.withLock { inFlight.remove(key) } }

        // The video (Photos may never answer: its own limit).
        var gen = assets.lock.withLock { assets.generators[key] }
        if gen == nil {
            let load = source.load
            guard let loaded = await Self.race(seconds: budget.loadSeconds, { Box(await load()) }) else {
                if Task.isCancelled { return }   // the reel's own limit, not this clip's fault
                strike(key, assets: assets, progress: progress)
                return
            }
            // Only in iCloud (or gone): the mean this reel, looked at again next reel (no network).
            guard let asset = loaded.value else {
                assets.lock.withLock { _ = assets.doneForThisReel.insert(key) }
                progress.add { $0.clipsNotLocal += 1 }
                return
            }
            let made = Self.generator(for: asset)
            assets.lock.withLock { assets.generators[key] = made }
            gen = made
        }
        guard let gen else { return }
        let genBox = Box(gen)

        let clock = ContinuousClock()
        for time in missing {
            if Task.isCancelled { return }
            let tk = SceneSampling.timeKey(time)
            let t0 = clock.now
            let decoded = await Self.race(seconds: budget.frameSeconds) { await Self.decode(genBox, at: time) }
            let t1 = clock.now
            guard let decoded else {
                Self.workQueue.async { genBox.value.cancelAllCGImageGeneration() }   // may block: off the pool
                if Task.isCancelled { return }   // the whole read ran out of time, not this clip's fault
                strike(key, assets: assets, progress: progress)
                return
            }
            guard let image = decoded.value else {
                if Task.isCancelled { return }
                store(key, protected: protected) { $0.failures[tk, default: 0] += 1 }
                progress.add { $0.framesFailed += 1 }
                continue
            }
            let signals = await signalsOffPool(image)
            let t2 = clock.now
            store(key, protected: protected) { $0.frames[tk] = signals; $0.failures[tk] = nil }
            progress.add {
                $0.framesDecoded += 1
                $0.decodeSeconds += Self.seconds(t1 - t0)
                $0.visionSeconds += Self.seconds(t2 - t1)
            }
        }
    }

    /// The clip ran over its own load or frame limit: skipped for this reel; given up for the session
    /// after `Budget.strikesToGiveUp` (a cold start that was slow once gets another chance).
    private func strike(_ key: String, assets: AssetCache, progress: Progress) {
        lock.withLock { strikes[key, default: 0] += 1 }
        assets.lock.withLock { _ = assets.doneForThisReel.insert(key) }
        progress.add { $0.requestsTimedOut += 1 }
    }

    /// Change one clip's entry. A new entry over the limit evicts the least recently used clip that is
    /// not in the current reel.
    private func store(_ key: String, protected: Set<String>, _ change: (inout ClipEntry) -> Void) {
        lock.withLock {
            if cache[key] == nil, cache.count >= maxCachedClips,
               let victim = cache.filter({ !protected.contains($0.key) }).min(by: { $0.value.lastUsed < $1.value.lastUsed })?.key {
                cache[victim] = nil
            }
            var entry = cache[key] ?? ClipEntry(lastUsed: tick)
            change(&entry)
            cache[key] = entry
        }
    }

    /// Clips in the cache (tests).
    var cachedClipCount: Int { lock.withLock { cache.count } }
    func isCached(id: String, modified: Date?) -> Bool {
        let key = SceneSampling.cacheKey(id: id, modified: modified)
        return lock.withLock { cache[key] != nil }
    }

    // MARK: - Racing a request against a limit; blocking work off the cooperative pool

    private static let timerQueue = DispatchQueue(label: "com.snappet.scene.timer")
    /// Vision + Core Image run here, never on the cooperative pool (they block their thread).
    private static let workQueue = DispatchQueue(label: "com.snappet.scene.work", qos: .userInitiated,
                                                 attributes: .concurrent)

    /// One frame through the callback API: the decode never blocks a cooperative thread, and
    /// `cancelAllCGImageGeneration` resumes it (with no image).
    private static func decode(_ gen: Box<AVAssetImageGenerator>, at seconds: Double) async -> Box<CGImage?> {
        await withCheckedContinuation { cont in
            gen.value.generateCGImageAsynchronously(for: CMTime(seconds: seconds, preferredTimescale: 600)) { image, _, _ in
                cont.resume(returning: Box(image))
            }
        }
    }

    /// `frameSignals` on `workQueue`.
    private func signalsOffPool(_ image: CGImage) async -> SceneFrameSignals {
        let box = Box(image)
        return await withCheckedContinuation { cont in
            Self.workQueue.async { cont.resume(returning: self.frameSignals(box.value)) }
        }
    }

    /// Run `work` in its own task and return its value, or `nil` after `seconds` (the work is cancelled,
    /// but a request that ignores cancellation is left to finish on its own). Cancelling the caller
    /// cancels the work too. The timer is cancelled as soon as the work is done.
    ///
    /// The timer runs on a DISPATCH queue, not as a task: when blocking work fills Swift's small
    /// cooperative thread pool (a CI VM has ~3 threads: CI hung 70 min on 2026-11-29), a task-based timer
    /// never runs and the limit never fires.
    static func race<T: Sendable>(seconds: Double, _ work: @escaping @Sendable () async -> T) async -> T? {
        let worker = Task { await work() }
        let once = Once<T>()
        let value: T? = await withTaskCancellationHandler {
            await withCheckedContinuation { (done: CheckedContinuation<T?, Never>) in
                once.set(done)
                Task {
                    let v = await worker.value
                    once.resume(v)
                }
                if seconds.isFinite {
                    let timer = DispatchWorkItem { once.resume(nil) }
                    once.attach(timer)
                    timerQueue.asyncAfter(deadline: .now() + .milliseconds(SceneSampling.sleepMilliseconds(seconds)),
                                          execute: timer)
                }
            }
        } onCancel: {
            worker.cancel()
            once.resume(nil)
        }
        if value == nil { worker.cancel() }
        return value
    }

    /// Resumes a continuation exactly once, from whichever side gets there first, then cancels the timer.
    private final class Once<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<T?, Never>?
        private var result: T??          // set once: .some(value) — value nil = timed out
        private var timer: DispatchWorkItem?

        func set(_ c: CheckedContinuation<T?, Never>) {
            let ready: T?? = lock.withLock {
                if let result { return result }
                continuation = c
                return nil
            }
            if let ready { c.resume(returning: ready) }
        }
        func attach(_ t: DispatchWorkItem) {
            let done = lock.withLock { () -> Bool in
                if result != nil { return true }
                timer = t
                return false
            }
            if done { t.cancel() }
        }
        func resume(_ value: T?) {
            let (c, t): (CheckedContinuation<T?, Never>?, DispatchWorkItem?) = lock.withLock {
                guard result == nil else { return (nil, nil) }
                result = .some(value)
                defer { continuation = nil; timer = nil }
                return (continuation, timer)
            }
            t?.cancel()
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

    // MARK: - Photos

    /// Every clip's version from ONE Photos fetch; the video is requested only when a frame is missing.
    private static func photosSources(_ ids: [String]) -> [String: Source] {
        let fetched = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        var out: [String: Source] = [:]
        fetched.enumerateObjects { asset, _, _ in
            let boxed = Box(asset)
            out[asset.localIdentifier] = Source(version: asset.modificationDate ?? asset.creationDate) {
                await photosVideo(boxed.value)
            }
        }
        return out
    }

    /// The video of a Photos asset, only when it is on the phone. Scoring never downloads (prompt 323): a
    /// clip that is only in iCloud is not scored and takes the reel's mean scene score.
    /// A request that runs over its limit (or whose reel ends) is cancelled with `cancelImageRequest`, so
    /// abandoned requests do not pile up in Photos.
    private static func photosVideo(_ phAsset: PHAsset) async -> AVAsset? {
        let request = PhotosRequest()
        let boxed: Box<AVAsset?> = await withTaskCancellationHandler {
            await withCheckedContinuation { cont in
                let opts = PHVideoRequestOptions()
                opts.isNetworkAccessAllowed = false
                opts.deliveryMode = .highQualityFormat
                let id = PHImageManager.default().requestAVAsset(forVideo: phAsset, options: opts) { avAsset, _, _ in
                    cont.resume(returning: Box(avAsset))
                }
                request.set(id)
            }
        } onCancel: {
            request.cancel()
        }
        return boxed.value
    }

    /// A Photos request id that may be cancelled from another thread, before or after it is known.
    private final class PhotosRequest: @unchecked Sendable {
        private let lock = NSLock()
        private var id: PHImageRequestID?
        private var cancelled = false
        func set(_ newID: PHImageRequestID) {
            let cancelNow = lock.withLock { id = newID; return cancelled }
            if cancelNow { PHImageManager.default().cancelImageRequest(newID) }
        }
        func cancel() {
            let known = lock.withLock { cancelled = true; return id }
            if let known { PHImageManager.default().cancelImageRequest(known) }
        }
    }

    private static func seconds(_ d: Duration) -> Double {
        Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18
    }
}
