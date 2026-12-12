import Foundation
import AVFoundation
import Photos
import OSLog
import HighlightEngine

private let reelLog = Logger(subsystem: "com.snappet.app", category: "ReelExporter")

/// Wraps a non-Sendable value so it can cross an async continuation boundary.
/// Safe here because each boxed value is produced and consumed exactly once, serially.
private struct Box<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

/// Turns a platform-free `ReelPlan` into an actual video using AVFoundation
/// (#60 §5), entirely on-device. Resolves each segment's source `AVAsset` from its
/// PHAsset id, stitches the trimmed ranges into an `AVMutableComposition`, and
/// exports an .mp4 to `Application Support/Reels` (see `exportDestination()`).
///
/// Photos (still segments) are skipped in v1's video stitch — a follow-up can render
/// a Ken-Burns still for `photoStill` seconds. Videos are the core of the reel.
/// Stateless → `Sendable`.
final class ReelExporter: Sendable {

    enum ExportError: LocalizedError {
        case noVideoSegments, exportFailed(String)
        var errorDescription: String? {
            switch self {
            case .noVideoSegments: return "This reel has no video clips to assemble yet."
            case .exportFailed(let m): return "Export failed: \(m)"
            }
        }
    }

    /// Geometry captured per inserted segment so the `AVVideoComposition` can orient + fit each one.
    private struct SegmentLayout {
        let start: CMTime              // segment start on the composition timeline
        let orientedSize: CGSize       // natural size AFTER the preferredTransform is applied
        let preferredTransform: CGAffineTransform
    }

    /// Build the playable composition for a plan, plus a normalizing `AVVideoComposition`. An
    /// `AVMutableComposition` is an `AVAsset`, so this is reused for BOTH in-app preview (wrap in an
    /// `AVPlayer`, no export) and export. The video composition orients each segment via its
    /// `preferredTransform` and aspect-fits it into one render canvas — WITHOUT it, a reel that mixes
    /// clip dimensions/orientations fails to export on device (`AVFoundationErrorDomain -11800 /
    /// OSStatus -12902`): the exporter can't resolve a single output format across the segments.
    /// `sending` lets the freshly-built, otherwise-unreferenced values cross to the `@MainActor`
    /// view model under Swift 6 isolation.
    ///
    /// `renderAspect` (width / height, from `ReelFormat.aspect`) forces the render canvas to a fixed
    /// share format — segments letterbox into it via the same aspect-fit transform. `nil` keeps the
    /// native canvas (first segment's oriented size). Threaded through `makeComposition` (not just
    /// `export`) so the in-app preview shows the SAME framing the export will ship (WYSIWYG).
    func makeComposition(for plan: ReelPlan, renderAspect: Double? = nil) async throws
        -> sending (AVMutableComposition, AVVideoComposition?) {
        let built = try await makePlacedComposition(for: plan, renderAspect: renderAspect)
        return (built.composition, built.videoComposition)
    }

    /// A built composition plus where each segment actually landed on the output timeline — a segment that
    /// fails to load is skipped, so burned per-clip captions (prompt 180) must time from THIS, not the plan.
    struct PlacedComposition: @unchecked Sendable {
        let composition: AVMutableComposition
        let videoComposition: AVVideoComposition?
        let placements: [ActivityProgressReel.Placement]
        /// The Ken-Burns clips rendered into `tmp/` for the plan's photos. The composition reads them for
        /// as long as it is played or exported: whoever is done with the composition deletes them
        /// (`export` does; a preview's are left to the launch sweep, prompt 332).
        var temporaryFiles: [URL] = []
    }

    func makePlacedComposition(for plan: ReelPlan, renderAspect: Double? = nil) async throws -> PlacedComposition {
        // The one renderable rule (`ReelHeartRate.isRenderable`), with each segment's place in
        // the plan kept so a placement can say which segment it is.
        let renderable = plan.segments.enumerated().filter { ReelHeartRate.isRenderable($0.element) }
        guard !renderable.isEmpty else { throw ExportError.noVideoSegments }

        let composition = AVMutableComposition()
        let vTrack = composition.addMutableTrack(withMediaType: .video,
                                                 preferredTrackID: kCMPersistentTrackID_Invalid)
        // Audio track is created LAZILY (only when a segment actually has audio). An EMPTY audio track
        // left in the composition makes the videoComposition re-encode fail `AVFoundationErrorDomain
        // -11838 / OSStatus -16976` ("Operation Stopped") on-device — and real clips (and the bundled
        // test clip) can legitimately have no audio. Same fix the studio's `StudioComposer` carries
        // (live-workout-studio S0 spike); R11 device diagnosis confirmed it for the recap Animate path.
        var aTrack: AVMutableCompositionTrack?
        let photoRenderer = PhotoClipRenderer()
        var cursor = CMTime.zero
        var inserted = 0
        var layouts: [SegmentLayout] = []
        var placements: [ActivityProgressReel.Placement] = []
        var temporaryFiles: [URL] = []
        var built = false
        defer { if !built { Self.remove(temporaryFiles) } }   // a failed build has no reader

        // Iterate segments IN ORDER so photos interleave with videos correctly.
        for (segmentIndex, seg) in renderable {
            if seg.kind == .photo {
                // Render the still to a Ken-Burns clip, then insert it like a video.
                guard let url = await photoRenderer.renderClip(assetId: seg.mediaItemId,
                                                               duration: plan.photoStill) else { continue }
                temporaryFiles.append(url)
                let asset = AVURLAsset(url: url)
                guard let src = try? await asset.loadTracks(withMediaType: .video).first else { continue }
                let dur = try await asset.load(.duration)
                let range = CMTimeRange(start: .zero, duration: dur)
                do {
                    try vTrack?.insertTimeRange(range, of: src, at: cursor)
                    layouts.append(await layout(for: src, start: cursor))
                    placements.append(.init(mediaItemId: seg.mediaItemId, startSec: cursor.seconds,
                                            durationSec: dur.seconds, segmentIndex: segmentIndex))
                    cursor = cursor + dur
                    inserted += 1
                } catch { continue }   // skip a bad photo clip, keep the reel
            } else {
                guard let asset = await avAsset(forLocalIdentifier: seg.mediaItemId) else { continue }
                let range = CMTimeRange(
                    start: CMTime(seconds: seg.startWithinMedia, preferredTimescale: 600),
                    duration: CMTime(seconds: seg.duration, preferredTimescale: 600)
                )
                guard let src = try? await asset.loadTracks(withMediaType: .video).first else { continue }
                do { try vTrack?.insertTimeRange(range, of: src, at: cursor) }
                catch { continue }
                layouts.append(await layout(for: src, start: cursor))
                if let srcA = try? await asset.loadTracks(withMediaType: .audio).first {
                    let track = aTrack ?? composition.addMutableTrack(
                        withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
                    aTrack = track
                    try? track?.insertTimeRange(range, of: srcA, at: cursor)
                }
                placements.append(.init(mediaItemId: seg.mediaItemId, startSec: cursor.seconds,
                                        durationSec: range.duration.seconds, segmentIndex: segmentIndex))
                cursor = cursor + range.duration
                inserted += 1
            }
        }
        guard inserted > 0, let vTrack else { throw ExportError.noVideoSegments }

        let videoComposition = try await makeVideoComposition(composition: composition, track: vTrack,
                                                              layouts: layouts,
                                                              totalDuration: composition.duration,
                                                              renderAspect: renderAspect)
        built = true
        return PlacedComposition(composition: composition, videoComposition: videoComposition,
                                 placements: placements, temporaryFiles: temporaryFiles)
    }

    private static func remove(_ files: [URL]) {
        for file in files { try? FileManager.default.removeItem(at: file) }
    }

    /// Capture a segment's oriented size + transform from its source video track.
    private func layout(for track: AVAssetTrack, start: CMTime) async -> SegmentLayout {
        let natural = (try? await track.load(.naturalSize)) ?? CGSize(width: 1080, height: 1920)
        let transform = (try? await track.load(.preferredTransform)) ?? .identity
        return SegmentLayout(start: start,
                             orientedSize: orientedSize(natural, transform: transform),
                             preferredTransform: transform)
    }

    /// One `AVVideoComposition` over the single composition video track: a render canvas sized to the
    /// FIRST segment's oriented size (so a same-orientation reel keeps native resolution), with a
    /// piecewise `setTransform` per segment that orients then aspect-fits (letterboxes) into the canvas.
    ///
    /// Derived from `AVMutableVideoComposition.videoComposition(withPropertiesOf:)` — NOT a bare
    /// `AVMutableVideoComposition()` — so the composition carries the source track's colour/format tags
    /// and a valid source-track mapping. A bare init fails the device re-encode with
    /// `AVFoundationErrorDomain -11838 / OSStatus -16976` ("Operation Stopped") the moment a
    /// `videoComposition` is attached (with OR without the Core-Animation overlay tool) — the same
    /// reason `StudioComposer` builds its videoComposition this way (R11 device diagnosis; the S0
    /// profiling spike proves this construction exports on-device). renderSize / frameDuration /
    /// instructions are then overridden with our orient-and-letterbox layout.
    private func makeVideoComposition(composition: AVMutableComposition, track: AVCompositionTrack,
                                      layouts: [SegmentLayout],
                                      totalDuration: CMTime,
                                      renderAspect: Double? = nil) async throws -> AVMutableVideoComposition? {
        guard let first = layouts.first else { return nil }
        // Even dimensions keep the encoder happy. A fixed format (`renderAspect`, P1) keeps the first
        // segment's width and derives the height from the aspect — segments then aspect-fit
        // (letterbox) into the share-shaped canvas exactly as they do into the native one.
        let baseWidth = (first.orientedSize.width / 2).rounded() * 2
        let baseHeight: CGFloat
        if let renderAspect, renderAspect > 0 {
            baseHeight = ((baseWidth / renderAspect) / 2).rounded() * 2
        } else {
            baseHeight = (first.orientedSize.height / 2).rounded() * 2
        }
        let renderSize = CGSize(width: baseWidth, height: baseHeight)
        guard renderSize.width >= 2, renderSize.height >= 2 else { return nil }

        let vc = try await AVMutableVideoComposition.videoComposition(withPropertiesOf: composition)
        vc.renderSize = renderSize
        vc.frameDuration = CMTime(value: 1, timescale: 30)

        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: totalDuration)
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        for seg in layouts {
            layer.setTransform(fitTransform(orientedSize: seg.orientedSize,
                                            preferred: seg.preferredTransform,
                                            renderSize: renderSize), at: seg.start)
        }
        instruction.layerInstructions = [layer]
        vc.instructions = [instruction]
        return vc
    }

    /// Size of a track's frame after its `preferredTransform` (rotation) is applied.
    private func orientedSize(_ natural: CGSize, transform: CGAffineTransform) -> CGSize {
        let r = CGRect(origin: .zero, size: natural).applying(transform)
        return CGSize(width: abs(r.width), height: abs(r.height))
    }

    /// Orient (preferredTransform) → uniform-scale to fit the canvas → center. Aspect-preserving, so
    /// a differently-oriented clip letterboxes rather than distorting.
    private func fitTransform(orientedSize o: CGSize, preferred: CGAffineTransform,
                              renderSize r: CGSize) -> CGAffineTransform {
        guard o.width > 0, o.height > 0 else { return preferred }
        let scale = min(r.width / o.width, r.height / o.height)
        let tx = (r.width - o.width * scale) / 2
        let ty = (r.height - o.height * scale) / 2
        return preferred
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: tx, y: ty))
    }

    /// A burned-in HR overlay for the export, sourced from a session's HR window. Reusing the EDITOR's
    /// overlay system (`HROverlayValues` → `HRTile.make(template:)` → `StudioOverlays.makeAnimationTool`)
    /// keeps a single source of truth — the recap-feed "Animate" clip matches the studio's scorebug.
    /// `Sendable` value-type snapshot so it crosses into the AVFoundation export with no `@Model`.
    struct HROverlay: Sendable {
        /// What the reel's heart rate is read from (prompt 309): the media, each session's own
        /// series and the baked clips' time maps. The exporter builds the track itself, from
        /// where it actually put each segment (`ReelHeartRate.slots(plan:placements:)`), so a
        /// segment that failed to load does not shift the readings of the ones after it.
        /// (It was the whole session's series, stretched over the reel.)
        var heartRate: ReelHeartRate.Input
        var clipName: String? = nil
        /// The tile to burn — the user's Clips overlay default (prompt 163). `nil` keeps the built-in
        /// `.feedClipScorebug`, as does a tile that would draw nothing with this session's data.
        var tile: HRTile? = nil
    }

    func export(_ plan: ReelPlan) async throws -> URL {
        try await export(plan, hrOverlay: nil)
    }

    /// The scorebugs to burn, one for each stretch of the reel that has heart rate
    /// (`ReelHeartRate.Run`), each shown only while that stretch plays. Pure. A reel of one
    /// session whose clips all have heart rate gives ONE, over the whole reel, as before prompt
    /// 309; a clip with no heart rate has none over it, so nothing is drawn while it plays and
    /// no line is smoothed into or out of it. Timed from `placements` (where the exporter put
    /// each segment), never from the plan.
    static func placedScorebugs(plan: ReelPlan, placements: [ActivityProgressReel.Placement],
                                totalDuration: Double, overlay: HROverlay) -> [PlacedClipHR] {
        let track = ReelHeartRate.track(plan: plan, placements: placements,
                                        totalDuration: totalDuration, input: overlay.heartRate)
        return track.runs.compactMap { run in
            // Same feed scorebug as the in-app viewer — drops HRR when there's no rest HR (WYSIWYG).
            let tile = overlay.tile.flatMap { run.values.resolveTile($0) }
                ?? run.values.resolveTile(.feedClipScorebug(restHR: run.restHR))
            return tile.map {
                PlacedClipHR(startSec: run.start, durationSec: run.duration, samples: run.samples, tile: $0)
            }
        }
    }

    /// Export, optionally burning a scorebug HR overlay over the stitched reel. When `hrOverlay != nil`,
    /// the editor's Core-Animation overlay tool is attached to the (mutable) video composition. Any miss
    /// (no mutable composition / no resolvable tile / no tool) silently exports WITHOUT the overlay — the
    /// share offer never crashes or blocks on the overlay being renderable.
    /// `renderAspect` forces the share-format canvas (see `makeComposition`); `nil` = native.
    /// `captions` (media id → text) burns one caption over each segment for its span (the progress reel,
    /// prompt 180); empty = none.
    func export(_ plan: ReelPlan, hrOverlay: HROverlay?, renderAspect: Double? = nil,
                captions: [String: String] = [:]) async throws -> URL {
        let built = try await makePlacedComposition(for: plan, renderAspect: renderAspect)
        // The photo clips are read until the export ends, in success and in failure (prompt 332).
        defer { Self.remove(built.temporaryFiles) }
        let composition = built.composition, videoComposition = built.videoComposition
        var exportVideoComposition = videoComposition

        // The iOS **Simulator** has no usable H.264 video encoder: any re-encoding export
        // (`AVAssetExportPresetHighestQuality`, or ANY preset combined with a `videoComposition`)
        // fails with `AVFoundationErrorDomain -11838 / OSStatus -16976` ("Operation Stopped") — the
        // same reason every transcoding/Core-Animation-tool export in `StudioComposerProfilingTests` is
        // device-only. It CAN, however, passthrough-remux. So on the simulator we export the stitched
        // composition with `AVAssetExportPresetPassthrough` and NO `videoComposition` — the hermetic
        // clip-export E2E still drives the real id-chain → selector → planner → composition → export
        // pipeline to a real on-disk MP4, just without the re-encoded orient/letterbox + burned overlay
        // (which can't run on the sim anyway). On **device** nothing changes: HighestQuality re-encode
        // with the oriented videoComposition and the burned HR scorebug, exactly as before.
        #if targetEnvironment(simulator)
        let presetName = AVAssetExportPresetPassthrough
        exportVideoComposition = nil   // passthrough can't apply a videoComposition
        #else
        let presetName = AVAssetExportPresetHighestQuality
        // The HR scorebug is burned in via an `AVVideoCompositionCoreAnimationTool` (offline-render-only).
        if let mvc = videoComposition as? AVMutableVideoComposition {
            let captionOverlays = ActivityProgressReel.captionOverlays(placements: built.placements,
                                                                       captions: captions)
            let scorebugs = hrOverlay.map {
                Self.placedScorebugs(plan: plan, placements: built.placements,
                                     totalDuration: composition.duration.seconds, overlay: $0)
            } ?? []
            #if DEBUG
            ReelHRDebug.shared.exported(scorebugs)   // read by the device test of prompt 319
            #endif
            if !scorebugs.isEmpty || !captionOverlays.isEmpty,
               let tool = StudioOverlays.makeAnimationTool(
                    overlays: captionOverlays, canvas: mvc.renderSize,
                    totalDuration: composition.duration.seconds, clipHR: scorebugs) {
                mvc.animationTool = tool
                exportVideoComposition = mvc
            }
        }
        #endif

        guard let session = AVAssetExportSession(asset: composition, presetName: presetName) else {
            throw ExportError.exportFailed("could not create export session")
        }
        session.videoComposition = exportVideoComposition
        let out: URL
        do { out = try exportDestination() }
        catch { throw ExportError.exportFailed(error.localizedDescription) }
        // Modern async export (iOS 18+): throws on failure, no continuation/data-race.
        do {
            try await session.export(to: out, as: .mp4)
        } catch {
            // The bare localizedDescription is "The operation could not be completed" — useless for
            // diagnosis. Capture domain/code/underlying so a device failure is actionable.
            let ns = error as NSError
            let underlying = (ns.userInfo[NSUnderlyingErrorKey] as? NSError)
            let detail = "\(ns.domain) \(ns.code)"
                + (underlying.map { " · underlying \($0.domain) \($0.code): \($0.localizedDescription)" } ?? "")
            // Developer-facing diagnosis goes to Console (os_log); the user sees only the clean message.
            reelLog.error("Reel export failed: \(detail, privacy: .public) — segments=\(plan.segments.count, privacy: .public)")
            throw ExportError.exportFailed(error.localizedDescription)
        }
        return out
    }

    /// Where a finished reel lands: `Application Support/Reels` — **not** `tmp`, which the system
    /// purges and which made backing out / "Make another cut" destroy the artifact mid-flow
    /// (issue #72 §4). Excluded from backup (regenerable, potentially large full-length renders);
    /// renders beyond the newest `ReelFlowPolicy.keepLatestExports` are swept before each new
    /// export. The kept files are an internal safety net only — nothing in the UI lists or
    /// reopens them — so Save to Photos stays the one durable home the user-facing copy promises
    /// (review fix: no copy may imply a replaced cut is retrievable here).
    private func exportDestination() throws -> URL {
        let fm = FileManager.default
        // A test launch renders into scratch, so its sweep never removes the person's kept renders (prompt 320).
        let support: URL
        if UITestStore.onTestLaunch {
            support = TestLaunchFiles.supportDirectory()
        } else {
            support = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        }
        var dir = ReelFlowPolicy.exportsDirectory(under: support)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? dir.setResourceValues(values)
        sweepOldExports(in: dir)
        return ReelFlowPolicy.exportURL(in: dir, id: UUID())
    }

    /// Best-effort cleanup; which files go is the pure `ReelFlowPolicy.sweepableExports` decision.
    private func sweepOldExports(in dir: URL) {
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let existing = contents.map { url in
            (url: url,
             modifiedAt: (try? url.resourceValues(forKeys: [.contentModificationDateKey])
                .contentModificationDate) ?? .distantPast)
        }
        for url in ReelFlowPolicy.sweepableExports(existing: existing) {
            try? fm.removeItem(at: url)
        }
    }

    private func avAsset(forLocalIdentifier id: String) async -> AVAsset? {
        // Test-only bundled-clip fallback (R11): a sentinel `uitest-bundled://` identifier resolves to
        // a clip bundled in the app — so the recap clip-export E2E runs the real composition/export on
        // the simulator with no Photos. Harmless in prod: no real PHAsset `localIdentifier` uses this
        // scheme, so this branch is unreachable for any real asset.
        if id.hasPrefix(RecapClipSeed.bundledScheme) {
            let name = String(id.dropFirst(RecapClipSeed.bundledScheme.count))   // "recap-uitest-clip.mov"
            let res = (name as NSString).deletingPathExtension
            let ext = (name as NSString).pathExtension
            if let url = Bundle.main.url(forResource: res, withExtension: ext) {
                return AVURLAsset(url: url)
            }
            return nil
        }
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil)
        guard let phAsset = assets.firstObject else { return nil }
        let boxed: Box<AVAsset?> = await withCheckedContinuation { cont in
            let opts = PHVideoRequestOptions()
            opts.isNetworkAccessAllowed = true
            opts.deliveryMode = .highQualityFormat
            PHImageManager.default().requestAVAsset(forVideo: phAsset, options: opts) { avAsset, _, _ in
                cont.resume(returning: Box(avAsset))
            }
        }
        return boxed.value
    }
}
