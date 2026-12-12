import Foundation
import CoreGraphics
import CoreText
import UIKit

/// The picture of the Clips feed's title block for `StudioCompositor` (prompt 334): the big line,
/// the small line and the attempt chip, on the dark rounded chip or as plain text with a shadow,
/// drawn once with Core Graphics and Core Text and kept by `StudioOverlayRaster` like a text
/// line's picture. What goes where is `StudioRenderPlan.clipTitleLayout`; this measures the text
/// and draws.
///
/// It is the layer tree "Share with heart rate" built for the Core Animation tool until prompt
/// 334 (`ClipShareService.titleLayer`), which was the export twin of the poster's SwiftUI title
/// (`ClipOverlayChrome.titleView`): the system font at heavy / semibold / bold, one line each, cut
/// with "…" at the block's widest.
enum StudioClipTitleRaster {

    private typealias Look = StudioRenderPlan.ClipTitleLook

    private static func primaryFont(_ look: Look) -> UIFont {
        .systemFont(ofSize: CGFloat(look.primaryFontSize), weight: .heavy)
    }
    private static func secondaryFont(_ look: Look) -> UIFont {
        .systemFont(ofSize: CGFloat(look.secondaryFontSize), weight: .semibold)
    }
    private static func chipFont(_ look: Look) -> UIFont {
        .systemFont(ofSize: CGFloat(look.chipFontSize), weight: .bold)
    }

    /// Where the block's parts sit, from the text as Core Text measures it.
    static func layout(_ look: StudioRenderPlan.ClipTitleLook) -> StudioRenderPlan.ClipTitleLayout {
        StudioRenderPlan.clipTitleLayout(
            look,
            primary: StudioHRTileRaster.measure(look.primary, font: primaryFont(look)),
            secondary: look.secondary.map { StudioHRTileRaster.measure($0, font: secondaryFont(look)) },
            chipLabel: look.chip.map { StudioHRTileRaster.measure($0, font: chipFont(look)) })
    }

    /// The block's size in pixels (the dark chip's size): what the title is placed by.
    static func blockSize(_ look: StudioRenderPlan.ClipTitleLook) -> CGSize { layout(look).block }

    /// The margin the picture has round the block: room for a plain title's shadow (Core
    /// Graphics' blur reaches about twice its value, `StudioOverlayRaster.shadowMargin`).
    static func margin(_ look: StudioRenderPlan.ClipTitleLook) -> CGFloat {
        look.shadowBlur.map { CGFloat(ceil(2 * $0)) } ?? 0
    }

    /// The picture's size: the block, centred, with the margin all round.
    static func pictureSize(_ look: StudioRenderPlan.ClipTitleLook) -> CGSize? {
        guard !look.primary.isEmpty else { return nil }
        let block = blockSize(look), m = margin(look)
        return CGSize(width: block.width + 2 * m, height: block.height + 2 * m)
    }

    static func draw(_ look: StudioRenderPlan.ClipTitleLook) -> StudioOverlayRaster.Picture? {
        guard !look.primary.isEmpty else { return nil }
        let laid = layout(look)
        let m = margin(look)
        let width = Int(laid.block.width + 2 * m), height = Int(laid.block.height + 2 * m)
        guard width > 0, height > 0, let ctx = StudioOverlayRaster.bitmap(width: width, height: height) else { return nil }
        // The layout's rectangles have a top-left origin inside the block; Core Graphics' origin
        // is the bottom left of the picture.
        func flip(_ r: CGRect) -> CGRect {
            CGRect(x: m + r.minX, y: CGFloat(height) - m - r.maxY, width: r.width, height: r.height)
        }
        func rounded(_ rect: CGRect, radius: CGFloat) -> CGPath {
            let r = min(radius, rect.width / 2, rect.height / 2)
            return CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
        }
        if look.onChip {
            ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: StudioRenderPlan.clipTitleChipAlpha))
            ctx.addPath(rounded(flip(CGRect(origin: .zero, size: laid.block)), radius: CGFloat(look.cornerRadius)))
            ctx.fillPath()
        }
        let shadow = look.shadowBlur.map { CGFloat($0) }
        drawLine(ctx, look.primary, font: primaryFont(look), color: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1),
                 frame: flip(laid.primary), shadowBlur: shadow)
        if let text = look.secondary, let rect = laid.secondary {
            drawLine(ctx, text, font: secondaryFont(look),
                     color: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: StudioRenderPlan.clipTitleSecondaryAlpha),
                     frame: flip(rect), shadowBlur: shadow)
        }
        if let text = look.chip, let chip = laid.chip, let label = laid.chipLabel {
            ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            ctx.addPath(rounded(flip(chip), radius: CGFloat(look.chipCornerRadius)))
            ctx.fillPath()
            drawLine(ctx, text, font: chipFont(look), color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1),
                     frame: flip(label), shadowBlur: nil)
        }
        return StudioOverlayRaster.picture(ctx)
    }

    /// One line of text in `frame` (bottom-left space), from its top and its left, cut with "…"
    /// when it is wider than the frame; a soft black shadow when `shadowBlur` is set.
    private static func drawLine(_ ctx: CGContext, _ text: String, font: UIFont, color: CGColor, frame: CGRect,
                                 shadowBlur: CGFloat?) {
        func line(_ s: String) -> CTLine {
            CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font as CTFont,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): color]))
        }
        var drawn = line(text)
        if CGFloat(CTLineGetTypographicBounds(drawn, nil, nil, nil)) > frame.width + 0.5 {
            guard let cut = CTLineCreateTruncatedLine(drawn, Double(max(0, frame.width)), .end, line("…")) else { return }
            drawn = cut
        }
        var ascent: CGFloat = 0
        CTLineGetTypographicBounds(drawn, &ascent, nil, nil)
        ctx.saveGState()
        if let shadowBlur {
            ctx.setShadow(offset: .zero, blur: shadowBlur,
                          color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: StudioRenderPlan.clipTitleShadowAlpha))
        }
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: frame.minX, y: frame.maxY - ascent)
        CTLineDraw(drawn, ctx)
        ctx.restoreGState()
    }
}
