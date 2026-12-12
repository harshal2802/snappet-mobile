import Foundation
import CoreGraphics

/// Text, stickers and climb tags in the **render plan** (prompt 310). Until prompt 310 they were
/// drawn twice: by SwiftUI in the preview (`StudioOverlayCanvas`) and by a Core Animation layer
/// tree in the export (`StudioOverlays`). Now `StudioCompositor` draws them into the frame, for the
/// preview and the export, from what this file decides. Foundation and CoreGraphics only.
///
/// They are a function of time, not cut into the plan's segments: an overlay edit does not change
/// the instruction list, so a live preview can show it without rebuilding its player item.
///
/// All geometry is in **canvas pixels, top-left origin**, like the rest of `StudioRenderPlan`. The
/// sizes are the ones `StudioOverlays` used for the export (so a file looks as it did), which are
/// what the phone's overlay reference (prompt 307) shows.
extension StudioRenderPlan {

    // MARK: Sizes

    /// A text line's font size: this share of the canvas height × the overlay's scale.
    static let textFontFraction = 0.05
    /// A climb tag's font size share.
    static let climbTagFontFraction = 0.04
    static let minimumFontSize = 8.0
    /// Padding between the text and its box, in canvas pixels.
    static let textPadding = CGSize(width: 12, height: 6)
    /// The text wraps to this share of the canvas width, box included.
    static let textWrapFraction = 0.9
    /// A highlight is the colour at this opacity, with this corner radius in canvas pixels.
    static let highlightAlpha = 0.55
    static let highlightCornerRadius = 8.0
    /// The shadow behind text with no highlight: black at this opacity, this blur in pixels.
    static let textShadowAlpha = 0.6
    static let textShadowBlur = 10.0
    /// A climb tag with no highlight of its own gets this one.
    static let climbTagDefaultHighlight = "#000000"
    /// A sticker's point size: this share of the canvas height × the overlay's scale.
    static let stickerFraction = 0.12
    static let minimumStickerSize = 24.0

    // MARK: What is drawn

    /// `hrTile` (prompt 311) is the heart-rate tile's face and its chart dot, made for one frame by
    /// `hrOverlayLayers`; never an `OverlayItem`. `clipTitle` (prompt 334) is the Clips feed's title
    /// block, which "Share with heart rate" hands to the composer as a ready layer
    /// (`ClipShareScene.titleLayer`); never an `OverlayItem` either.
    enum OverlayKind: String, Equatable, Sendable { case text, sticker, climbTag, hrTile, clipTitle }

    /// What a text line or climb tag looks like, everything its picture depends on. Two overlays
    /// with the same look share one rasterised picture.
    struct TextLook: Hashable, Sendable {
        var text: String
        var font: StudioFont
        var bold: Bool
        var italic: Bool
        var colorHex: String
        /// The highlight behind the text, resolved (a climb tag's default included); `nil` = none,
        /// and the text gets a shadow instead.
        var highlightHex: String?
        /// In canvas pixels.
        var fontSize: Double
        /// The widest the text itself may be before it wraps, in canvas pixels.
        var wrapWidth: Double
        /// The tallest the text may be, in canvas pixels (the canvas height less the padding):
        /// a very long text is cut there, so its picture is never taller than the frame.
        var maxHeight: Double = .greatestFiniteMagnitude
    }

    /// What a sticker looks like.
    struct StickerLook: Hashable, Sendable {
        var symbol: String
        var colorHex: String
        /// The symbol's point size, in canvas pixels.
        var pointSize: Double
        /// The picture's longest side is at most this (the canvas's longest side, prompt 308).
        var maxSide: Double
    }

    enum OverlayLook: Hashable, Sendable {
        case text(TextLook)
        case sticker(StickerLook)
        /// The heart-rate tile at one moment, and its chart's dot (prompt 311, `StudioHRTilePlan`).
        case hrTile(HRTileLook)
        case hrDot(HRDotLook)
        /// The Clips feed's title block (prompt 334, `ClipTitlePlan`).
        case clipTitle(ClipTitleLook)

        /// The tile's pictures change with its readings: they are not pinned for a live feed.
        var isHeartRate: Bool {
            switch self {
            case .hrTile, .hrDot: return true
            case .text, .sticker, .clipTitle: return false
            }
        }
    }

    /// One text, sticker or climb tag, as the compositor draws it.
    struct OverlayLayer: Equatable, Sendable {
        let overlayID: UUID
        let kind: OverlayKind
        let look: OverlayLook
        /// The centre of its box, in canvas pixels.
        let center: CGPoint
        /// Positive = clockwise on screen (the editor's `.rotationEffect`, prompt 321).
        let rotationDegrees: Double
        /// Shown over `[startSec, endSec)`, or to the end when `reachesEnd`.
        let startSec: Double
        let endSec: Double
        let reachesEnd: Bool
        let opacity: Double
        /// Absolute output seconds, as the editor stores them.
        let opacityKeyframes: [StudioKeyframe]
        /// The Fade in / Fade out lengths (prompt 330), fitted to `[startSec, endSec]`
        /// (`StudioOverlayFade.lengths`); `0` = none.
        var fadeInSec: Double = 0
        var fadeOutSec: Double = 0
    }

    // MARK: Building the layers

    /// The kind an overlay is drawn as; `nil` for a picture-in-picture (a video track).
    static func overlayKind(_ kind: OverlayItem.Kind) -> OverlayKind? {
        switch kind {
        case .text: return .text
        case .sticker: return .sticker
        case .climbName: return .climbTag
        case .video: return nil
        }
    }

    /// The layer for one overlay, or `nil` when nothing is drawn for it: a picture-in-picture, an
    /// empty text, a window of no length, or an empty canvas. The window is cut to the timeline.
    static func overlayLayer(_ overlay: OverlayItem, canvas: CGSize, totalDuration: Double) -> OverlayLayer? {
        guard let kind = overlayKind(overlay.kind), !overlay.content.isEmpty,
              canvas.width > 0, canvas.height > 0 else { return nil }
        let total = max(0, totalDuration)
        let start = max(0, overlay.startSec)
        let end = total > 0 ? min(overlay.endSec, total) : overlay.endSec
        guard end - start > 1e-6 else { return nil }
        let fades = StudioOverlayFade.lengths(fadeIn: overlay.fadeInSec, fadeOut: overlay.fadeOutSec,
                                              windowSec: end - start)
        let look: OverlayLook
        switch kind {
        case .sticker:
            look = .sticker(stickerLook(overlay, canvas: canvas))
        case .text, .climbTag:
            look = .text(textLook(overlay, kind: kind, canvas: canvas))
        case .hrTile, .clipTitle:
            return nil
        }
        return OverlayLayer(
            overlayID: overlay.id, kind: kind, look: look,
            center: CGPoint(x: overlay.position.x * canvas.width, y: overlay.position.y * canvas.height),
            rotationDegrees: overlay.rotationDegrees.isFinite ? overlay.rotationDegrees : 0,
            startSec: start, endSec: end,
            reachesEnd: total > 0 && end >= total - epsilon,
            opacity: min(1, max(0, overlay.opacity)),
            opacityKeyframes: overlay.opacityKeyframes,
            fadeInSec: fades.fadeIn, fadeOutSec: fades.fadeOut)
    }

    /// Every text, sticker and climb tag, in overlay order (the later one on top).
    static func overlayLayers(_ overlays: [OverlayItem], canvas: CGSize, totalDuration: Double) -> [OverlayLayer] {
        overlays.compactMap { overlayLayer($0, canvas: canvas, totalDuration: totalDuration) }
    }

    static func textLook(_ overlay: OverlayItem, kind: OverlayKind, canvas: CGSize) -> TextLook {
        let fraction = kind == .climbTag ? climbTagFontFraction : textFontFraction
        let scale = overlay.scale.isFinite && overlay.scale > 0 ? overlay.scale : 1
        return TextLook(
            text: overlay.content, font: overlay.font, bold: overlay.bold, italic: overlay.italic,
            colorHex: overlay.colorHex,
            highlightHex: overlay.highlightHex ?? (kind == .climbTag ? climbTagDefaultHighlight : nil),
            fontSize: max(minimumFontSize, canvas.height * fraction * scale),
            wrapWidth: max(1, canvas.width * textWrapFraction - 2 * textPadding.width),
            maxHeight: max(1, canvas.height - 2 * textPadding.height))
    }

    static func stickerLook(_ overlay: OverlayItem, canvas: CGSize) -> StickerLook {
        let scale = overlay.scale.isFinite && overlay.scale > 0 ? overlay.scale : 1
        return StickerLook(symbol: overlay.content, colorHex: overlay.colorHex,
                           pointSize: max(minimumStickerSize, canvas.height * stickerFraction * scale),
                           maxSide: max(canvas.width, canvas.height))
    }

    // MARK: Time

    /// An overlay's opacity at output time `t`: `0` outside its window, else its keyframes read
    /// the editor's way (`StudioGeometry.value`, easing included), else its fixed opacity, times
    /// its Fade in / Fade out envelope (prompt 330, `fadeEnvelope`).
    ///
    /// The window is half open (prompt 325's rule): at `endSec` the overlay is already gone, so
    /// where one overlay ends and the next begins, one of them is drawn on that frame. A window
    /// that reaches the end of the timeline is shown on its last frame.
    static func overlayOpacity(_ layer: OverlayLayer, at t: Double) -> Double {
        guard t >= layer.startSec, t < layer.endSec || (layer.reachesEnd && t <= layer.endSec + epsilon)
        else { return 0 }
        let value = StudioGeometry.value(of: layer.opacityKeyframes, at: t, default: layer.opacity)
            * fadeEnvelope(layer, at: t)
        return value.isFinite ? min(1, max(0, value)) : 0
    }

    /// The layer's Fade in / Fade out at `t` (`1` with neither), over the window it is drawn in.
    static func fadeEnvelope(_ layer: OverlayLayer, at t: Double) -> Double {
        StudioOverlayFade.envelope(at: t, start: layer.startSec, end: layer.endSec,
                                   fadeIn: layer.fadeInSec, fadeOut: layer.fadeOutSec)
    }

    /// The layers drawn at `t`, bottom first, with their opacity. `hidden` are left out (the
    /// editing canvas draws an overlay itself while it is dragged).
    static func visibleOverlays(_ layers: [OverlayLayer], at t: Double,
                                hidden: Set<UUID> = []) -> [(layer: OverlayLayer, opacity: Double)] {
        layers.compactMap { layer in
            guard !hidden.contains(layer.overlayID) else { return nil }
            let opacity = overlayOpacity(layer, at: t)
            return opacity > 0.001 ? (layer, opacity) : nil
        }
    }

    // MARK: Layout

    /// The box around measured text: the text's size rounded up, capped at the wrap width, plus
    /// the padding on each side. `textOrigin` is where the text starts inside the box (top-left).
    static func textBox(textSize: CGSize, wrapWidth: Double,
                        maxHeight: Double = .greatestFiniteMagnitude) -> (box: CGSize, textOrigin: CGPoint, text: CGSize) {
        let text = CGSize(width: min(wrapWidth, ceil(max(0, textSize.width))),
                          height: min(maxHeight, ceil(max(0, textSize.height))))
        let box = CGSize(width: text.width + 2 * textPadding.width, height: text.height + 2 * textPadding.height)
        return (box, CGPoint(x: textPadding.width, y: textPadding.height), text)
    }

    /// Where a picture of `size` (its own pixels, top-left origin) goes on the canvas: centred on
    /// `center`, then turned about it. When it is not turned its corner lands on a whole pixel,
    /// so the picture is not resampled.
    static func overlayPlacement(size: CGSize, center: CGPoint, rotationDegrees: Double) -> CGAffineTransform {
        var origin = CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2)
        let turned = abs(rotationDegrees) > 0.01
        if !turned { origin = CGPoint(x: origin.x.rounded(), y: origin.y.rounded()) }
        let move = CGAffineTransform(translationX: origin.x, y: origin.y)
        guard turned else { return move }
        return move.concatenating(rotation(degrees: rotationDegrees, about: center))
    }

    // MARK: The editing canvas

    /// The smallest side of an overlay's hit box on the editing canvas, in points.
    static let minimumHitSide = 24.0

    /// An overlay's picture on the editing canvas: `draw` is the picture at its own size on the
    /// display (`displayScale` = display points per canvas pixel), so the item the canvas draws
    /// during a drag is the size the compositor draws; `hit` is that size grown to at least
    /// `minimumHitSide` on each side, for the finger only. (Growing the drawn picture stretched a
    /// small one: a landscape climb tag 13 pt tall was drawn 24 pt tall.)
    static func chipSizes(picture: CGSize, displayScale: Double) -> (draw: CGSize, hit: CGSize) {
        let k = displayScale.isFinite && displayScale > 0 ? displayScale : 1
        let draw = CGSize(width: max(0, picture.width) * k, height: max(0, picture.height) * k)
        return (draw, CGSize(width: max(minimumHitSide, draw.width), height: max(minimumHitSide, draw.height)))
    }

    /// A selected overlay is kept at least this visible on the canvas, so it stays grabbable.
    static let selectedMinimumOpacity = 0.15

    /// The opacity the canvas draws a selected overlay with, ON TOP of the compositor's drawing
    /// of it at `compositorOpacity`, so that together they are `floor` visible — and nothing when
    /// the compositor already draws it at least that much. (Drawing it at `floor` on top of a
    /// faint compositor drawing made it darker than the floor.) Over a picture, two layers at
    /// `a` and `b` cover `1 − (1 − a)(1 − b)`.
    static func canvasTopUpOpacity(compositorOpacity: Double, floor: Double = selectedMinimumOpacity) -> Double {
        let o = min(1, max(0, compositorOpacity))
        guard o < floor else { return 0 }
        return 1 - (1 - floor) / (1 - o)
    }

    // MARK: Climb tags

    /// A climb tag's text as the editor shows it and the render draws it: the base caption, the
    /// setter when it is switched on and known, and "Attempt N" on its own line when switched on
    /// (`KilterClimbCaption.composeClimbTag`). Any other overlay's text is unchanged.
    static func renderedContent(_ overlay: OverlayItem, setter: String? = nil) -> String {
        guard overlay.kind == .climbName else { return overlay.content }
        return KilterClimbCaption.composeClimbTag(
            base: overlay.content, setter: overlay.showsSetter ? setter : nil, showSetter: overlay.showsSetter,
            attempt: overlay.attemptNumber, showAttempt: overlay.showsAttempt)
    }
}
