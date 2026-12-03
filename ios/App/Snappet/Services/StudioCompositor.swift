import Foundation
import AVFoundation
import CoreImage
import CoreVideo
import Metal
import os

/// One time range of a Studio video composition (prompt 300): a `StudioRenderPlan.Segment` plus the
/// composition tracks that hold its sources. Immutable, so it is safe to hand to AVFoundation's
/// render threads. `StudioComposer` makes one per plan segment; `StudioCompositor` draws it.
final class StudioCompositionInstruction: NSObject, AVVideoCompositionInstructionProtocol, Sendable {

    /// A composition track and how to turn one of its frames upright.
    struct Source: Sendable {
        let trackID: CMPersistentTrackID
        /// Maps the track's natural pixels to its oriented pixels, top-left origin, with the
        /// oriented picture's corner at the origin (`preferredTransform`, moved to the origin).
        let orient: CGAffineTransform
    }

    let timeRange: CMTimeRange
    /// No Core Animation tool draws over a Studio frame since prompt 311 (the compositor draws
    /// the heart-rate tile), so there is no post-processing. (`true` only in the test that times
    /// the old way, `StudioHRTileExportTimingTests`.)
    let enablePostProcessing: Bool
    let containsTweening: Bool
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    /// Only the tracks this segment draws, so AVFoundation does not decode the others.
    var requiredSourceTrackIDs: [NSValue]? {
        (main.map(\.source.trackID) + pips.map(\.source.trackID)).map { NSNumber(value: $0) }
    }

    let canvas: CGSize
    let background: StudioBackground
    let main: [(layer: StudioRenderPlan.MainLayer, source: Source)]
    let pips: [(layer: StudioRenderPlan.PiPLayer, source: Source)]
    /// Text, stickers and climb tags (prompt 310) and the heart-rate tiles (prompt 311), drawn on
    /// top of everything else. The same feed for every instruction of a composition; `nil` when
    /// there are none to draw.
    let overlays: StudioOverlayFeed?

    init(timeRange: CMTimeRange, canvas: CGSize, background: StudioBackground,
         main: [(layer: StudioRenderPlan.MainLayer, source: Source)],
         pips: [(layer: StudioRenderPlan.PiPLayer, source: Source)],
         overlays: StudioOverlayFeed? = nil, postProcessing: Bool = false) {
        self.timeRange = timeRange
        self.enablePostProcessing = postProcessing
        self.canvas = canvas
        self.background = background
        self.main = main
        self.pips = pips
        self.overlays = overlays
        // An overlay can appear, fade or (in the preview) move while the source frames stay the
        // same (a slowed clip shows each source frame twice), so such a frame is never reused.
        self.containsTweening = main.contains { $0.layer.isTweened } || pips.contains { $0.layer.isTweened }
            || overlays.map { $0.isLive || !$0.isEmpty } == true
    }

    /// The same instruction as a new object. A paused preview is asked for a new frame with a
    /// video composition whose instructions are new objects (`StudioComposer.redrawPaused`): one
    /// whose instructions are the same objects can be taken as unchanged and not drawn again.
    func copied(postProcessing: Bool? = nil) -> StudioCompositionInstruction {
        StudioCompositionInstruction(timeRange: timeRange, canvas: canvas, background: background,
                                     main: main, pips: pips, overlays: overlays,
                                     postProcessing: postProcessing ?? enablePostProcessing)
    }
}

/// The Studio's **one** video compositor (prompt 300). It draws a `StudioCompositionInstruction`
/// with Core Image: background, the main clip (orientation, crop or base frame, Ken-Burns scale,
/// filter, adjust), the incoming clip of a transition, the picture-in-picture layers, and on top
/// the text lines, stickers and climb tags (prompt 310) and the heart-rate tile (prompt 311) — in
/// the preview and in the export, from the same plan. It decides nothing; `StudioRenderPlan` does.
///
/// Frames are rendered one at a time on a private serial queue through one shared Metal-backed
/// `CIContext`. Output is SDR BT.709. HDR and wide-colour sources are converted to SDR BT.709 by
/// AVFoundation before they arrive, because `supportsHDRSourceFrames` and
/// `supportsWideColorSourceFrames` are left at their default of `false`.
///
/// **Colour (prompt 304).** Core Image reads a source frame with the colour space its pixel
/// buffer is tagged with, and for BT.709 video that is `CGColorSpace.coreMedia709` (a plain 1.961
/// gamma). The output frame is written with the colour space of the OUTPUT buffer's own tags —
/// the same one, because the video composition asks for BT.709 — so a clip with no edits comes
/// out with the pixel values it went in with. (Writing it with `CGColorSpace.itur_709`, a
/// different curve, made every export about 18 levels brighter in the mid-tones.) Filters and
/// adjust work in Core Image's linear working space, as they always have. Layers are then laid
/// over one another in the output's encoded values, not in linear light: that is what
/// AVFoundation's opacity ramps did before prompt 300, and it is what a dissolve is expected to
/// look like (half-way, each pixel is the mean of the two clips' values).
final class StudioCompositor: NSObject, AVVideoCompositing, Sendable {

    /// One context for every compositor instance (preview and export each get their own instance
    /// from AVFoundation). Building a `CIContext` is expensive and it caches compiled kernels.
    static let context: CIContext = {
        let options: [CIContextOption: Any] = [.cacheIntermediates: false, .name: "snappet.studio.compositor"]
        if let device = MTLCreateSystemDefaultDevice() {
            return CIContext(mtlDevice: device, options: options)
        }
        return CIContext(options: options)
    }()

    /// BT.709 as video pixel buffers carry it. Used when an output buffer has no colour tags.
    static let videoColorSpace = CGColorSpace(name: CGColorSpace.coreMedia709)
        ?? CGColorSpace(name: CGColorSpace.itur_709) ?? CGColorSpaceCreateDeviceRGB()

    /// The colour space a pixel buffer's tags describe (primaries, transfer function, matrix).
    static func colorSpace(of buffer: CVPixelBuffer) -> CGColorSpace {
        if let attachments = CVBufferCopyAttachments(buffer, .shouldPropagate),
           let space = CVImageBufferCreateColorSpaceFromAttachments(attachments)?.takeRetainedValue() {
            return space
        }
        return videoColorSpace
    }

    private let queue = DispatchQueue(label: "snappet.studio.compositor", qos: .userInitiated)
    /// Bumped by a cancel. A queued request that was started under an older value is answered
    /// with `finishCancelledRequest` and not rendered.
    private let generation = OSAllocatedUnfairLock(initialState: 0)

    let sourcePixelBufferAttributes: [String: any Sendable]? = [
        kCVPixelBufferPixelFormatTypeKey as String: [
            kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
            kCVPixelFormatType_32BGRA],
        kCVPixelBufferMetalCompatibilityKey as String: true]

    /// BGRA.
    let requiredPixelBufferAttributesForRenderContext: [String: any Sendable] = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferMetalCompatibilityKey as String: true]

    /// Nothing is kept from a render context: each request carries its own.
    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        let started = generation.withLock { $0 }
        queue.async { [generation] in
            guard generation.withLock({ $0 }) == started else {
                request.finishCancelledRequest()
                return
            }
            autoreleasepool { Self.render(request) }
        }
    }

    /// Blocks until every request that was pending has been answered: the ones still queued are
    /// cancelled, the one being rendered finishes.
    func cancelAllPendingVideoCompositionRequests() {
        generation.withLock { $0 += 1 }
        queue.sync {}
    }

    private static func render(_ request: AVAsynchronousVideoCompositionRequest) {
        guard let instruction = request.videoCompositionInstruction as? StudioCompositionInstruction,
              let output = request.renderContext.newPixelBuffer() else {
            request.finish(with: NSError(domain: AVFoundationErrorDomain,
                                         code: AVError.Code.failedToParse.rawValue))
            return
        }
        let size = request.renderContext.size
        let space = colorSpace(of: output)
        let t = request.compositionTime.seconds
        // The overlays of this frame and the feed's generation they belong to (prompt 310).
        let overlayFrame = instruction.overlays?.frame(at: t)
        var image = compose(instruction, at: t, blendSpace: space, overlays: overlayFrame?.overlays) { trackID in
            request.sourceFrame(byTrackID: trackID).map { CIImage(cvPixelBuffer: $0) }
        }
        // The plan works top-left; a pixel buffer drawn by Core Image is bottom-left. Flip once,
        // and scale if the render context is not the canvas size (`renderScale` other than 1).
        let canvas = instruction.canvas
        image = image.transformed(by: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: canvas.height))
        if canvas.width > 0, canvas.height > 0, size != canvas {
            image = image.transformed(by: CGAffineTransform(scaleX: size.width / canvas.width,
                                                            y: size.height / canvas.height))
        }
        context.render(image, to: output, bounds: CGRect(origin: .zero, size: size), colorSpace: space)
        request.finish(withComposedVideoFrame: output)
        if let overlayFrame { instruction.overlays?.markRendered(overlayFrame.generation) }
    }

    // MARK: Drawing (Core Image only — no AVFoundation below this line)

    /// The frame for `instruction` at output time `t`, in **canvas pixels with a top-left origin**
    /// (the caller flips it for a pixel buffer). `frame` returns a track's current source frame as
    /// Core Image sees it (bottom-left origin), or `nil` when the track has none at this time; a
    /// layer with no frame is left out.
    ///
    /// `blendSpace` is the output's colour space. Each layer is converted to its encoded values
    /// before it is laid over the others, and the finished frame is converted back, so the
    /// result is an ordinary colour-managed image.
    static func compose(_ instruction: StudioCompositionInstruction, at t: Double,
                        blendSpace: CGColorSpace = videoColorSpace,
                        overlays: [(layer: StudioRenderPlan.OverlayLayer, opacity: Double)]? = nil,
                        frame: (CMPersistentTrackID) -> CIImage?) -> CIImage {
        // A decoded video frame can hold values a little under 0 and over 1 (a fully saturated
        // colour, an overshoot at an edge). The output cannot show them, and a value under 0
        // does not survive the encoding curve: it spoils the mix (a red-to-blue dissolve lost
        // its blue). So a layer is brought into 0...1 first.
        func encoded(_ image: CIImage) -> CIImage {
            let inRange = image.applyingFilter("CIColorClamp", parameters: [
                "inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1)])
            return inRange.matchedFromWorkingSpace(to: blendSpace) ?? inRange
        }
        let canvas = instruction.canvas
        let canvasRect = CGRect(origin: .zero, size: canvas)

        // Each main layer's upright source, filtered. Kept apart from placement so the blurred
        // background can reuse the first one.
        let mains: [(layer: StudioRenderPlan.MainLayer, image: CIImage)] = instruction.main.compactMap { entry in
            guard let raw = frame(entry.source.trackID) else { return nil }
            var image = upright(raw, orient: entry.source.orient)
            if entry.layer.filter != .none {
                image = StudioFilters.apply(entry.layer.filter, intensity: entry.layer.filterIntensity, to: image)
            }
            image = StudioFilters.applyAdjust(entry.layer.adjust, to: image)
            return (entry.layer, image)
        }

        // Black and white are the same in linear and in encoded values; only the blur needs encoding.
        var result = encoded(backgroundImage(instruction.background, canvas: canvasRect, behind: mains.first?.image))

        var curtain = 0.0
        for (layer, source) in mains {
            var transform = layer.placement.transform
            let zoom = StudioRenderPlan.kenBurnsScale(layer, at: t)
            if abs(zoom - 1) > 0.0001 {
                let clip = layer.placement.clip
                transform = transform.concatenating(
                    StudioRenderPlan.scale(zoom, about: CGPoint(x: clip.midX, y: clip.midY)))
            }
            var image = encoded(source.transformed(by: transform).cropped(to: layer.placement.clip))
            var opacity = 1.0
            if let phase = layer.leaving {
                let p = phase.progress(at: t)
                let pose = StudioRenderPlan.pose(kind: phase.kind, role: .outgoing, progress: p, canvas: canvas)
                image = image.transformed(by: pose.transform)
                opacity *= pose.opacity
                curtain = max(curtain, StudioRenderPlan.curtain(kind: phase.kind, progress: p))
            }
            if let phase = layer.entering {
                let p = phase.progress(at: t)
                let pose = StudioRenderPlan.pose(kind: phase.kind, role: .incoming, progress: p, canvas: canvas)
                image = image.transformed(by: pose.transform)
                opacity *= pose.opacity
                curtain = max(curtain, StudioRenderPlan.curtain(kind: phase.kind, progress: p))
            }
            guard opacity > 0.001 else { continue }
            result = faded(image, opacity).composited(over: result)
        }
        if curtain > 0.001 {
            result = faded(CIImage(color: .black).cropped(to: canvasRect), curtain).composited(over: result)
        }

        for entry in instruction.pips {
            let opacity = StudioRenderPlan.pipOpacity(entry.layer, at: t)
            guard opacity > 0.001, let raw = frame(entry.source.trackID) else { continue }
            var image = encoded(upright(raw, orient: entry.source.orient)
                .transformed(by: entry.layer.transform)
                .cropped(to: entry.layer.frame))
            if abs(entry.layer.rotationDegrees) > 0.01 {
                let f = entry.layer.frame
                image = image.transformed(by: StudioRenderPlan.rotation(
                    degrees: entry.layer.rotationDegrees, about: CGPoint(x: f.midX, y: f.midY)))
            }
            result = faded(image, opacity).composited(over: result)
        }

        // Text, stickers and climb tags (prompt 310), then the heart-rate tile's face and its dot
        // (prompt 311): each one's finished picture, placed, turned and faded. Nothing is laid out
        // here; `StudioOverlayRaster` drew each picture once (a tile's face once per reading).
        // A tile's dot is laid on its face first and the two are faded together, once, as the
        // Core Animation tool faded the tile's layer group: faded apart, the curve showed through
        // a dot below full opacity (prompt 311 review).
        var tile: (image: CIImage, opacity: Double)?
        func layTile() {
            if let group = tile { result = faded(group.image, group.opacity).composited(over: result) }
            tile = nil
        }
        for (layer, opacity) in overlays ?? instruction.overlays?.visible(at: t) ?? [] {
            guard let picture = StudioOverlayRaster.picture(for: layer.look) else { continue }
            let image = encoded(overlayImage(picture, layer))
            switch layer.look {
            case .hrTile:
                layTile()
                tile = (image, opacity)
            case .hrDot where tile != nil:
                if let face = tile { tile = (image.composited(over: face.image), face.opacity) }
            default:
                layTile()
                result = faded(image, opacity).composited(over: result)
            }
        }
        layTile()
        let finished = result.cropped(to: canvasRect)
        return finished.matchedToWorkingSpace(from: blendSpace) ?? finished
    }

    /// A source frame turned upright with a top-left origin: flip Core Image's bottom-left rows,
    /// then apply the track's orientation.
    private static func upright(_ raw: CIImage, orient: CGAffineTransform) -> CIImage {
        let e = raw.extent
        return raw
            .transformed(by: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: -e.minX, ty: e.maxY))
            .transformed(by: orient)
    }

    /// An overlay's picture on the canvas (top-left origin): flipped from Core Image's bottom-left
    /// rows, then placed and turned as the plan says.
    static func overlayImage(_ picture: StudioOverlayRaster.Picture, _ layer: StudioRenderPlan.OverlayLayer) -> CIImage {
        let size = picture.size
        return picture.ciImage
            .transformed(by: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: size.height))
            .transformed(by: StudioRenderPlan.overlayPlacement(size: size, center: layer.center,
                                                               rotationDegrees: layer.rotationDegrees))
    }

    private static func faded(_ image: CIImage, _ opacity: Double) -> CIImage {
        guard opacity < 0.999 else { return image }
        return image.applyingFilter("CIColorMatrix", parameters: [
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(max(0, opacity)))])
    }

    /// The canvas fill. `blur` is the main clip filling the canvas, blurred; with no frame to blur
    /// it is black.
    private static func backgroundImage(_ background: StudioBackground, canvas: CGRect,
                                        behind main: CIImage?) -> CIImage {
        switch background {
        case .white:
            return CIImage(color: .white).cropped(to: canvas)
        case .blur:
            let black = CIImage(color: .black).cropped(to: canvas)
            guard let main else { return black }
            let radius = max(8, canvas.width / 24)
            return StudioFilters.aspectFill(main, to: canvas.size)
                .clampedToExtent()
                .applyingGaussianBlur(sigma: radius)
                .cropped(to: canvas)
                .composited(over: black)
        case .black:
            return CIImage(color: .black).cropped(to: canvas)
        }
    }
}
