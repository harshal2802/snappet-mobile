import Foundation
import CoreGraphics

/// The Clips feed's title block in the **render plan** (prompt 334): the big line, the small line
/// and the attempt chip a post draws over its video (`ClipOverlayChrome.titleView`, prompt 163), as
/// one picture `StudioCompositor` places on the frame. Until prompt 334 "Share with heart rate"
/// built it as Core Animation layers of its own (`ClipShareService.titleLayer`); the sizes here are
/// that layer tree's, which are the poster's scaled by the frame's width.
///
/// Foundation and CoreGraphics only: what the block says, how big each part is and where each part
/// sits. Measuring the text and drawing it is `StudioClipTitleRaster`.
extension StudioRenderPlan {

    /// What a title block looks like, everything its picture depends on.
    struct ClipTitleLook: Hashable, Sendable {
        var primary: String
        var secondary: String?
        /// The attempt, on its own white chip (the chip look only, `ClipOverlayStyle.titleText`).
        var chip: String?
        /// True for the dark rounded chip behind the block; false for plain text with a shadow.
        var onChip: Bool
        /// Frame pixels per poster point: the frame's width over `ClipOverlayStyle.referenceWidth`.
        var scale: Double
        /// The widest the block may be, in frame pixels (the frame less the poster's inset each side).
        var maxWidth: Double

        init(_ title: ClipOverlayStyle.TitleText, look: ClipOverlayStyle.TitleLook, canvas: CGSize) {
            primary = title.primary
            secondary = title.secondary
            chip = title.chip
            onChip = look == .chip
            scale = Double(canvas.width / ClipOverlayStyle.referenceWidth)
            maxWidth = Double(canvas.width * (1 - 2 * ClipOverlayStyle.insetFraction))
        }

        // The poster's sizes (`ClipOverlayChrome.titleView`), in frame pixels.
        var primaryFontSize: Double { 20 * scale }
        var secondaryFontSize: Double { 15 * scale }
        var chipFontSize: Double { 11 * scale }
        /// Between the block's edge and its text: the dark chip's padding; none for plain text.
        var padding: Double { onChip ? 10 * scale : 0 }
        var cornerRadius: Double { 10 * scale }
        var chipCornerRadius: Double { 6 * scale }
        /// The white chip is this much wider and taller than its label.
        var chipInset: CGSize { CGSize(width: 14 * scale, height: 4 * scale) }
        var secondaryGap: Double { 3 * scale }
        var chipGap: Double { 6 * scale }
        /// The widest a line may be before it is cut with "…".
        var textMaxWidth: Double { max(1, maxWidth - 2 * padding) }
        /// The shadow behind plain text, as a Core Graphics blur (the layer tree's radius of 5
        /// poster points, converted like every other shadow, `shadowBlurPerRadius`); `nil` on a chip.
        var shadowBlur: Double? { onChip ? nil : 5 * scale * StudioRenderPlan.shadowBlurPerRadius }
    }

    /// The dark chip behind a title: black at this opacity.
    static let clipTitleChipAlpha = 0.4
    /// The shadow behind a plain title: black at this opacity.
    static let clipTitleShadowAlpha = 0.9
    /// The small line's white, at this opacity.
    static let clipTitleSecondaryAlpha = 0.9

    /// Where each part of a title block sits, in the block's own pixels (top-left origin).
    struct ClipTitleLayout: Equatable, Sendable {
        /// The whole block (the dark chip's size), whole pixels.
        var block: CGSize
        var primary: CGRect
        var secondary: CGRect?
        /// The white attempt chip and the label centred in it.
        var chip: CGRect?
        var chipLabel: CGRect?
    }

    /// The block for measured text: the lines stacked from the top, left-aligned, each no wider
    /// than `textMaxWidth`, the chip under them, the padding all round. Sizes are rounded up to
    /// whole pixels, the block included, so its picture is not resampled when it is placed.
    static func clipTitleLayout(_ look: ClipTitleLook, primary: CGSize, secondary: CGSize?,
                                chipLabel: CGSize?) -> ClipTitleLayout {
        let pad = CGFloat(look.padding)
        let limit = CGFloat(look.textMaxWidth)
        func fitted(_ size: CGSize, limit: CGFloat) -> CGSize {
            CGSize(width: min(ceil(max(0, size.width)), max(1, limit)), height: ceil(max(0, size.height)))
        }
        var y = pad
        var width: CGFloat = 0
        let first = fitted(primary, limit: limit)
        let primaryRect = CGRect(x: pad, y: y, width: first.width, height: first.height)
        y += first.height
        width = max(width, first.width)

        var secondaryRect: CGRect?
        if look.secondary != nil, let secondary {
            let size = fitted(secondary, limit: limit)
            y += CGFloat(look.secondaryGap)
            secondaryRect = CGRect(x: pad, y: y, width: size.width, height: size.height)
            y += size.height
            width = max(width, size.width)
        }

        var chipRect: CGRect?, labelRect: CGRect?
        if look.chip != nil, let chipLabel {
            let inset = look.chipInset
            let label = fitted(chipLabel, limit: limit - inset.width)
            let size = CGSize(width: label.width + inset.width, height: label.height + inset.height)
            y += CGFloat(look.chipGap)
            let chip = CGRect(x: pad, y: y, width: size.width, height: size.height)
            chipRect = chip
            labelRect = CGRect(x: chip.midX - label.width / 2, y: chip.midY - label.height / 2,
                               width: label.width, height: label.height)
            y += size.height
            width = max(width, size.width)
        }
        return ClipTitleLayout(block: CGSize(width: ceil(width + 2 * pad), height: ceil(y + pad)),
                               primary: primaryRect, secondary: secondaryRect,
                               chip: chipRect, chipLabel: labelRect)
    }
}
