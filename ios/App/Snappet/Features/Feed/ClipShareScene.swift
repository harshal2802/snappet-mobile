import Foundation
import CoreGraphics

// MARK: - Clips feed — "Share with heart rate" as a Studio scene (prompt 334, pure)
//
// "Share with heart rate" renders through the Studio's compositor (`StudioComposer.assemble` →
// `StudioCompositor`), like a Studio export. This is the mapping from the share's plan
// (`ClipSharePlan.Plan`: the kept range, the post's heart-rate tile and its title) to what the
// composer is handed: ONE clip trimmed to the kept range on a frame of the video's own size, the
// tile as that clip's heart-rate content placed where a post draws it (`ClipOverlayStyle.placed`),
// and the title as one overlay layer (`StudioRenderPlan.ClipTitleLook`).
//
// The compositor then decides the tile's readings and its dot per frame from the clip's slot, with
// the rules a Studio export uses (`StudioRenderPlan.hrTileLook` / `hrDot`). Foundation and
// CoreGraphics only; `ClipShareService` resolves the video and runs the export.

enum ClipShareScene {

    /// The id the title goes by among the composition's overlay layers. No Studio overlay has it.
    static let titleOverlayID = UUID(uuidString: "00000000-0000-0000-0000-0000000003B4")!

    /// The id of the scene's one clip. Fixed, so the same plan on the same video gives the same scene
    /// (and the export's and the preview's compositions name the same clip); it only keys the
    /// clip's heart-rate content inside one composition.
    static let clipID = UUID(uuidString: "00000000-0000-0000-0000-0000000003B5")!

    struct Scene: Equatable, Sendable {
        /// The one clip the composer places: the source trimmed to the kept range, nothing else
        /// (speed 1, no crop, no filter, its own sound at full volume).
        var clip: TimelineClip
        /// The source video's real length, in seconds.
        var assetDurationSec: Double
        /// The frame: the video's own upright size (`ClipEditGeometry.renderSize` for `.original`,
        /// the rule the composer applies to the same size).
        var canvas: CGSize
        /// The render's length: the kept range, cut to what the video holds.
        var durationSec: Double
        /// The tile and its samples, keyed by `clip.id`; empty when the plan has no tile.
        var heartRate: [UUID: StudioClipHRContent]
        /// The title block, or `nil` when the post draws none.
        var title: StudioRenderPlan.ClipTitleLook?
        /// Where the tile and the title go (the post's style).
        var style: ClipOverlayStyle

        /// What `StudioComposer.assemble` takes as the clip's source length.
        var sourceDurations: [UUID: Double] { [clip.id: assetDurationSec] }

        /// The tile's height on the frame, in pixels; `nil` with no tile.
        var tileHeight: CGFloat? {
            heartRate[clip.id]?.tile.map { CGFloat($0.height) * canvas.height }
        }

        /// The tile on the output timeline as the compositor's plan places it (the composer does
        /// this itself from the same clip; this is the same rule, for the tests and for reading
        /// what a share drew): one slot from 0 for the render's length.
        var placedHR: [PlacedClipHR] {
            let plan = StudioRenderPlan.make(clips: [clip], sourceDurations: sourceDurations,
                                             orientedSizes: [clip.id: canvas], canvas: canvas)
            return StudioRenderPlan.placedHR(slots: StudioRenderPlan.hrSlots(plan.clips), clipHRByID: heartRate,
                                             totalDuration: plan.totalDuration)
        }

        /// The title as an overlay layer, given its block's measured size in pixels
        /// (`StudioClipTitleRaster.blockSize`): where a post draws it (`ClipOverlayStyle.titleOrigin`,
        /// out of the tile's way when they share an edge), shown for the whole render. `nil` with
        /// no title or an empty block.
        func titleLayer(blockSize: CGSize) -> StudioRenderPlan.OverlayLayer? {
            guard let title, blockSize.width > 0, blockSize.height > 0 else { return nil }
            let origin = style.titleOrigin(blockSize: blockSize, canvas: canvas, tileHeight: tileHeight)
            return StudioRenderPlan.OverlayLayer(
                overlayID: ClipShareScene.titleOverlayID, kind: .clipTitle, look: .clipTitle(title),
                center: CGPoint(x: origin.x + blockSize.width / 2, y: origin.y + blockSize.height / 2),
                rotationDegrees: 0,
                // To the end, whatever length the composition's time scale rounds the render to.
                startSec: 0, endSec: .greatestFiniteMagnitude, reachesEnd: true,
                opacity: 1, opacityKeyframes: [])
        }
    }

    /// A video's upright size: its stored size after its `preferredTransform`.
    static func orientedSize(natural: CGSize, preferredTransform: CGAffineTransform) -> CGSize {
        let rect = CGRect(origin: .zero, size: natural).applying(preferredTransform)
        return CGSize(width: abs(rect.width), height: abs(rect.height))
    }

    /// The scene for `plan` on a video `assetDuration` seconds long whose upright size is
    /// `orientedSize`. `nil` when nothing is left after the trim start (`ClipSharePlan.clamped`)
    /// or the video has no size.
    static func make(_ plan: ClipSharePlan.Plan, assetDuration: Double, orientedSize: CGSize,
                     clipID: UUID = ClipShareScene.clipID) -> Scene? {
        guard orientedSize.width >= 1, orientedSize.height >= 1,
              let plan = ClipSharePlan.clamped(plan, assetDuration: assetDuration) else { return nil }
        let canvas = ClipEditGeometry.renderSize(for: .original, sourceSize: orientedSize)
        let clip = TimelineClip(id: clipID, sessionMediaID: nil, localIdentifier: plan.localIdentifier,
                                isPhoto: false, order: 0,
                                trimStart: plan.start, trimEnd: plan.start + plan.duration)
        var heartRate: [UUID: StudioClipHRContent] = [:]
        if let tile = plan.hr.tile {
            // Where the POST draws it (prompt 163): the design's poster size and side at the style's
            // edge. A session's Studio tile keeps its design and stats; its Studio position is not used.
            heartRate[clip.id] = StudioClipHRContent(
                samples: plan.hr.samples,
                tile: ClipOverlayStyle.placed(tile, edge: plan.style.hrEdge, canvas: canvas))
        }
        return Scene(clip: clip, assetDurationSec: assetDuration, canvas: canvas,
                     durationSec: StudioGeometry.clipOutputDuration(clip, sourceDuration: assetDuration),
                     heartRate: heartRate,
                     title: plan.title.map { StudioRenderPlan.ClipTitleLook($0, look: plan.style.titleLook, canvas: canvas) },
                     style: plan.style)
    }
}
