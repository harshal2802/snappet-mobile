import Foundation
import Photos
import AVFoundation

// MARK: - Clips feed — share a single clip's video (prompt 87)
//
// Exports one Clips-feed clip to a temp file for the system share sheet (`ShareSheet`). Two lanes:
// - `exportForSharing` — the RAW clip (passthrough, no re-encode): "Share original clip".
// - `exportWithHeartRate` (prompt 160) — the clip's kept range re-encoded with the feed's HR tile and
//   title burned in: "Share with heart rate". Since prompt 334 the Studio's compositor draws it
//   (`ClipShareScene` → `StudioComposer.assemble` → `StudioCompositor`), the path a Studio export takes;
//   the share's own video composition, Core Animation tool and title layers are gone.
// Device-only: needs the real `PHAsset`, so both return nil on the simulator / for a missing or non-video
// asset (the caller shows the "couldn't prepare" alert). `render` / `composition` take a resolved asset
// and run anywhere (the unit tests and golden frames use them).

enum ClipShareService {

    /// Export the clip's video by Photos `localIdentifier` to a temp `.mov` for sharing, or nil on failure.
    static func exportForSharing(localIdentifier: String) async -> URL? {
        guard let avAsset = await videoAsset(localIdentifier: localIdentifier) else { return nil }

        // Try passthrough (no re-encode → fast, original quality) into a .mov first. Passthrough can
        // CONSTRUCT fine yet FAIL at export when the source codec/track layout can't remux into a QuickTime
        // container (e.g. some HEVC/HDR / multi-track captures) — so on failure, re-encode to a .mp4 (a
        // HighestQuality re-encode produces a compatible file), instead of silently giving up.
        if let url = await export(avAsset, preset: AVAssetExportPresetPassthrough, fileType: .mov) { return url }
        return await export(avAsset, preset: AVAssetExportPresetHighestQuality, fileType: .mp4)
    }

    /// Render the clip's kept range with its HR tile + title burned in (prompt 160 · style 163) to a temp `.mp4`,
    /// or nil on failure. One clip, native orientation + resolution — the share looks like the poster.
    ///
    /// Drawn by the Studio's compositor since prompt 334 (`render`). On the simulator, when that render
    /// fails, the kept range is handed over without the overlay (a simulator may have no video encoder,
    /// see `ReelExporter.export`), so the share sheet can still be driven there.
    static func exportWithHeartRate(_ plan: ClipSharePlan.Plan) async -> URL? {
        guard let avAsset = await videoAsset(localIdentifier: plan.localIdentifier) else { return nil }
        if let url = await render(plan, asset: avAsset) { return url }
        #if targetEnvironment(simulator)
        guard let again = await videoAsset(localIdentifier: plan.localIdentifier) else { return nil }
        return await keptRangePassthrough(plan, asset: again)
        #else
        return nil
        #endif
    }

    /// The share's video for an already-resolved asset: the testable seam, decoupled from Photos (the
    /// render tests and the golden frames drive it with a video made in code). Builds the composition
    /// (`composition`) and exports it the way the Studio exports (`StudioComposer.export(composition:)`,
    /// which deletes a partial file when the export fails), then gives the file the share's own name.
    ///
    /// The tile's and the title's pictures are the Studio's (`StudioOverlayRaster`), and nothing but
    /// the Studio emptied that cache: after a share they would stay for the app's life. So they are
    /// forgotten when the render ends, whether it gave a file or not (`removeAll` keeps the working
    /// sets of live compositions, so an open Studio only draws its pictures again), and a memory
    /// warning empties the cache from the first share on, as from the first Studio.
    static func render(_ plan: ClipSharePlan.Plan, asset: sending AVAsset) async -> URL? {
        await StudioOverlayRaster.emptyOnMemoryWarnings()
        let exported = await renderedFile(plan, asset: asset)
        StudioOverlayRaster.removeAll()
        guard let exported else { return nil }
        let out = FileManager.default.temporaryDirectory
            .appendingPathComponent("snappet-clip-\(UUID().uuidString).mp4")
        do {
            try FileManager.default.moveItem(at: exported, to: out)
            return out
        } catch {
            return exported
        }
    }

    /// The export of `render`, under the composer's own file name. The composition (and with it the
    /// overlay feed that pins its pictures) is gone when this returns.
    private static func renderedFile(_ plan: ClipSharePlan.Plan, asset: sending AVAsset) async -> URL? {
        let composer = StudioComposer()
        guard let built = await composition(for: plan, asset: asset, composer: composer) else { return nil }
        return try? await composer.export(composition: built.0, videoComposition: built.1,
                                          audioMix: built.2, quality: .highest)
    }

    /// The composition "Share with heart rate" exports: `ClipShareScene` (pure) says what is in it,
    /// and `StudioComposer.assemble` builds it — the Studio's one render path (prompt 334). So the
    /// tile's look, its place, its readings and its dot per frame are the compositor's
    /// (`StudioRenderPlan.hrTileLook` / `hrDot`, `StudioHRTileRaster`), exactly as in a Studio export,
    /// and the title block is one more picture the compositor places (`StudioClipTitleRaster`).
    ///
    /// What the composer does for every composition holds here too, and is why the share's own copy of
    /// these rules is gone: a sound track only when the source has sound, and a video composition made
    /// from the composition's own properties (an empty sound track, or a bare video composition, fails
    /// the re-encode on a phone with -11838 / -16976: the `ReelExporter` and S0 lessons); the frame is
    /// the video's upright size at its own resolution; the output is SDR BT.709 at 30 frames a second.
    ///
    /// `nil` when the asset has no video track or its size cannot be read, nothing is left after the
    /// trim start, the composer finds nothing to render or would use another frame size than the
    /// scene was laid out on, or **the tile or the title cannot be drawn**. The compositor leaves out
    /// a picture that fails to draw and goes on (right for a Studio project with one bad sticker);
    /// for this share that would be a file with no heart rate and no error. So the first frame's
    /// tile face, its dot and the title are drawn here, before anything is exported, and a failure
    /// is the caller's "couldn't prepare". `draws` is that check (a test passes its own).
    /// `forPlayback` builds the preview's twin (the golden frames compare both).
    static func composition(for plan: ClipSharePlan.Plan, asset: sending AVAsset, forPlayback: Bool = false,
                            composer: StudioComposer = StudioComposer(),
                            draws: @Sendable (StudioRenderPlan.OverlayLook) -> Bool = ClipShareService.draws) async
        -> sending (AVMutableComposition, AVVideoComposition?, AVAudioMix?)? {
        guard let video = try? await asset.loadTracks(withMediaType: .video).first,
              let assetDuration = try? await asset.load(.duration).seconds,
              let natural = try? await video.load(.naturalSize) else { return nil }
        let transform = (try? await video.load(.preferredTransform)) ?? .identity
        guard let scene = ClipShareScene.make(
            plan, assetDuration: assetDuration,
            orientedSize: ClipShareScene.orientedSize(natural: natural, preferredTransform: transform))
        else { return nil }
        // The title's place depends on its size, and its size on the text as Core Text measures it.
        let title = scene.title.flatMap { scene.titleLayer(blockSize: StudioClipTitleRaster.blockSize($0)) }
        guard let built = try? await composer.assemble(
            resolved: [(scene.clip, asset)], aspect: .original, sourceDurations: scene.sourceDurations,
            clipHRByID: scene.heartRate, fixedOverlayLayers: title.map { [$0] } ?? [],
            forPlayback: forPlayback) else { return nil }
        // The scene placed the tile and the title on its own frame; the composer reads the video's
        // size itself. They are one rule, but a share laid out on another frame is not handed over.
        guard built.1?.renderSize == scene.canvas else { return nil }
        guard firstFrameDraws(plan, title: title, feed: StudioComposer.overlayFeed(of: built.1), draws: draws)
        else { return nil }
        return built
    }

    /// True when `look` has a picture (drawn now if it was not yet).
    static let draws: @Sendable (StudioRenderPlan.OverlayLook) -> Bool = {
        StudioOverlayRaster.picture(for: $0) != nil
    }

    /// The share's overlays at its first frame all have a picture: the tile's face and its dot when
    /// the plan has a tile (so a plan with a tile and no tile layer is a failure too), and the title.
    static func firstFrameDraws(_ plan: ClipSharePlan.Plan, title: StudioRenderPlan.OverlayLayer?,
                                feed: StudioOverlayFeed?,
                                draws: (StudioRenderPlan.OverlayLook) -> Bool) -> Bool {
        var looks: [StudioRenderPlan.OverlayLook] = []
        if plan.hr.tile != nil {
            let tile = StudioRenderPlan.hrOverlayLayers(feed?.hrLayers ?? [], at: 0).map(\.layer.look)
            guard !tile.isEmpty else { return false }
            looks += tile
        }
        if let title { looks.append(title.look) }
        return looks.allSatisfy(draws)
    }

    #if targetEnvironment(simulator)
    /// The clip's kept range with no overlay and no re-encode: the simulator's fallback.
    private static func keptRangePassthrough(_ plan: ClipSharePlan.Plan, asset: AVAsset) async -> URL? {
        guard let srcVideo = try? await asset.loadTracks(withMediaType: .video).first,
              let assetDuration = try? await asset.load(.duration).seconds,
              let plan = ClipSharePlan.clamped(plan, assetDuration: assetDuration) else { return nil }
        let composition = AVMutableComposition()
        let range = CMTimeRange(start: CMTime(seconds: plan.start, preferredTimescale: 600),
                                duration: CMTime(seconds: plan.duration, preferredTimescale: 600))
        guard let vTrack = composition.addMutableTrack(withMediaType: .video,
                                                       preferredTrackID: kCMPersistentTrackID_Invalid),
              (try? vTrack.insertTimeRange(range, of: srcVideo, at: .zero)) != nil else { return nil }
        if let srcAudio = try? await asset.loadTracks(withMediaType: .audio).first {
            let aTrack = composition.addMutableTrack(withMediaType: .audio,
                                                     preferredTrackID: kCMPersistentTrackID_Invalid)
            try? aTrack?.insertTimeRange(range, of: srcAudio, at: .zero)
        }
        return await export(composition, preset: AVAssetExportPresetPassthrough, fileType: .mp4)
    }
    #endif

    /// Resolve a Photos video by `localIdentifier` (iCloud download allowed), or nil.
    private static func videoAsset(localIdentifier: String) async -> AVAsset? {
        #if DEBUG
        // Test-only (prompt 336): the simulator seed's `uitest-generated://` clips are a video made in
        // code (as `StudioComposer` resolves them, prompt 306), so a UI test can share one there. No
        // Photos identifier has that form.
        if let generated = await StudioHRTimingSeed.asset(forLocalIdentifier: localIdentifier) { return generated }
        #endif
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil)
        guard let phAsset = assets.firstObject, phAsset.mediaType == .video else { return nil }

        // AVAsset isn't Sendable → box it across the continuation (mirrors StudioComposer.avAsset).
        let boxed: Box<AVAsset?> = await withCheckedContinuation { cont in
            let opts = PHVideoRequestOptions()
            opts.isNetworkAccessAllowed = true            // allow an iCloud-stored clip to download
            opts.deliveryMode = .highQualityFormat
            PHImageManager.default().requestAVAsset(forVideo: phAsset, options: opts) { avAsset, _, _ in
                cont.resume(returning: Box(avAsset))
            }
        }
        return boxed.value
    }

    /// Run one export attempt to a fresh temp file; nil if the session can't be made or the export throws.
    private static func export(_ asset: AVAsset, preset: String, fileType: AVFileType) async -> URL? {
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else { return nil }
        let ext = fileType == .mp4 ? "mp4" : "mov"
        let out = FileManager.default.temporaryDirectory
            .appendingPathComponent("snappet-clip-\(UUID().uuidString).\(ext)")
        do {
            try await session.export(to: out, as: fileType)
        } catch {
            try? FileManager.default.removeItem(at: out)   // the partial file (prompt 332)
            return nil
        }
        return out
    }

    /// Wraps a non-Sendable value so it can cross an async continuation boundary (produced + consumed once).
    private struct Box<T>: @unchecked Sendable {
        let value: T
        init(_ value: T) { self.value = value }
    }
}
