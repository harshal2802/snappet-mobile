import Foundation
import CoreGraphics
import CoreImage
import CoreText
import UIKit
import os

/// The pictures of the Studio's text lines, climb tags and stickers (prompt 310): each
/// `StudioRenderPlan.OverlayLook` is drawn once into a bitmap at **one pixel per output pixel**
/// and kept, so the compositor only places, turns and fades a finished picture on each frame.
/// The editing canvas shows the same picture while an overlay is dragged.
///
/// - Text: Core Text measures and draws (`CTFramesetter`), lines centred, wrapped at the look's
///   wrap width; the highlight is a rounded rectangle under it; with no highlight the text has a
///   soft black shadow. The sizes are `StudioRenderPlan`'s (the ones the Core Animation export
///   used, so a file looks as it did).
/// - Stickers: `StudioOverlays.stickerImage` (prompt 308: the tinted symbol, not its raster).
///
/// **Colour.** Every picture is 8-bit sRGB, premultiplied, and tagged sRGB, the space the
/// overlay's `#RRGGBB` is in. `StudioCompositor` converts it into the output buffer's own colour
/// space like the video layers (prompt 304), and blends it in the output's encoded values.
///
/// Thread-safe: the compositor calls it from its render queue, the canvas from the main thread.
enum StudioOverlayRaster {

    /// A finished overlay picture.
    struct Picture: @unchecked Sendable {   // CGImage and CIImage are immutable
        let cgImage: CGImage
        /// The same picture for Core Image, made once.
        let ciImage: CIImage
        /// In pixels. The look's box is centred in it (a shadow adds the same margin all round).
        let size: CGSize
    }

    /// How many pictures are kept. A project has a handful of overlays; a resize or a text edit
    /// makes a new look, and the old one is dropped when the cache is full.
    static let capacity = 64

    private struct Cache {
        var pictures: [StudioRenderPlan.OverlayLook: Picture] = [:]
        var order: [StudioRenderPlan.OverlayLook] = []
        /// Looks that draw nothing (an unknown symbol), so they are not tried on every frame.
        var empty: Set<StudioRenderPlan.OverlayLook> = []
        var made = 0
    }
    private static let cache = OSAllocatedUnfairLock(initialState: Cache())

    /// How many pictures have been drawn since launch. Read by tests (a picture is drawn once).
    static var drawCount: Int { cache.withLock { $0.made } }

    /// The picture for `look`, drawn on first use. `nil` when it draws nothing (an unknown
    /// symbol, empty text).
    static func picture(for look: StudioRenderPlan.OverlayLook) -> Picture? {
        let hit: Picture?? = cache.withLock { state in
            if let found = state.pictures[look] { return .some(found) }
            if state.empty.contains(look) { return .some(nil) }
            return nil
        }
        if let hit { return hit }
        let drawn = draw(look)
        cache.withLock { state in
            state.made += 1
            guard let drawn else { state.empty.insert(look); return }
            if state.pictures[look] == nil { state.order.append(look) }
            state.pictures[look] = drawn
            while state.order.count > capacity {
                state.pictures[state.order.removeFirst()] = nil
            }
        }
        return drawn
    }

    /// Forget every picture. For tests.
    static func removeAll() {
        cache.withLock { $0 = Cache() }
    }

    static func draw(_ look: StudioRenderPlan.OverlayLook) -> Picture? {
        switch look {
        case .text(let text): return drawText(text)
        case .sticker(let sticker): return drawSticker(sticker)
        }
    }

    // MARK: Text

    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    /// The text as Core Text lays it out, with its measured size.
    static func layout(_ look: StudioRenderPlan.TextLook) -> (framesetter: CTFramesetter, size: CGSize, length: Int) {
        let font = uiFont(look) as CTFont
        var alignment = CTTextAlignment.center
        let paragraph = withUnsafeBytes(of: &alignment) { raw in
            var setting = CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size,
                                                  value: raw.baseAddress!)
            return CTParagraphStyleCreate(&setting, 1)
        }
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): cgColor(look.colorHex),
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paragraph]
        let string = NSAttributedString(string: look.text, attributes: attributes)
        let framesetter = CTFramesetterCreateWithAttributedString(string as CFAttributedString)
        let size = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter, CFRange(location: 0, length: 0), nil,
            CGSize(width: look.wrapWidth, height: .greatestFiniteMagnitude), nil)
        return (framesetter, size, string.length)
    }

    /// The box a text look is drawn in (the highlight's size), in pixels.
    static func textBoxSize(_ look: StudioRenderPlan.TextLook) -> CGSize {
        StudioRenderPlan.textBox(textSize: layout(look).size, wrapWidth: look.wrapWidth).box
    }

    private static func drawText(_ look: StudioRenderPlan.TextLook) -> Picture? {
        let laid = layout(look)
        guard laid.length > 0 else { return nil }
        let box = StudioRenderPlan.textBox(textSize: laid.size, wrapWidth: look.wrapWidth)
        // A shadow reaches about its blur past the glyphs; the picture grows by that all round so
        // the box stays centred in it.
        let margin = look.highlightHex == nil ? ceil(StudioRenderPlan.textShadowBlur) + 2 : 0
        let width = Int(box.box.width + 2 * margin), height = Int(box.box.height + 2 * margin)
        guard width > 0, height > 0, let context = bitmap(width: width, height: height) else { return nil }

        // Core Graphics' origin is the bottom left; the box is symmetric, so only the text's
        // rectangle needs flipping.
        let boxRect = CGRect(x: margin, y: margin, width: box.box.width, height: box.box.height)
        if let highlight = look.highlightHex {
            context.setFillColor(cgColor(highlight, alpha: StudioRenderPlan.highlightAlpha))
            let radius = min(StudioRenderPlan.highlightCornerRadius, boxRect.width / 2, boxRect.height / 2)
            context.addPath(CGPath(roundedRect: boxRect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.fillPath()
        } else {
            context.setShadow(offset: .zero, blur: StudioRenderPlan.textShadowBlur,
                              color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: StudioRenderPlan.textShadowAlpha))
        }
        // One pixel of slack in the frame so the measured lines are never wrapped again; the
        // lines are centred in it and laid out from its top.
        let textRect = CGRect(x: margin + box.textOrigin.x - 0.5,
                              y: margin + box.textOrigin.y,
                              width: box.text.width + 1, height: box.text.height + 1)
        let frame = CTFramesetterCreateFrame(laid.framesetter, CFRange(location: 0, length: 0),
                                             CGPath(rect: textRect, transform: nil), nil)
        context.textMatrix = .identity
        CTFrameDraw(frame, context)
        return picture(context)
    }

    /// The overlay's font: its preset design, weight and italic (the export's rule since S4).
    static func uiFont(_ look: StudioRenderPlan.TextLook) -> UIFont {
        let design: UIFontDescriptor.SystemDesign
        switch look.font {
        case .system: design = .default
        case .rounded: design = .rounded
        case .serif: design = .serif
        case .mono: design = .monospaced
        }
        let size = CGFloat(look.fontSize)
        let base = UIFont.systemFont(ofSize: size, weight: look.bold ? .bold : .regular)
        var descriptor = base.fontDescriptor.withDesign(design) ?? base.fontDescriptor
        var traits: UIFontDescriptor.SymbolicTraits = []
        if look.bold { traits.insert(.traitBold) }
        if look.italic { traits.insert(.traitItalic) }
        if !traits.isEmpty, let traited = descriptor.withSymbolicTraits(traits) { descriptor = traited }
        return UIFont(descriptor: descriptor, size: size)
    }

    // MARK: Stickers

    private static func drawSticker(_ look: StudioRenderPlan.StickerLook) -> Picture? {
        guard let symbol = StudioOverlays.stickerImage(symbol: look.symbol, colorHex: look.colorHex,
                                                       pointSize: CGFloat(look.pointSize),
                                                       maxSide: CGFloat(look.maxSide)) else { return nil }
        // Redrawn into our own sRGB bitmap so every picture has the same pixel format and tag.
        let width = Int(symbol.size.width), height = Int(symbol.size.height)
        guard width > 0, height > 0, let context = bitmap(width: width, height: height) else { return nil }
        context.draw(symbol.cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        return picture(context)
    }

    // MARK: Bitmaps

    private static func bitmap(width: Int, height: Int) -> CGContext? {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.setAllowsAntialiasing(true)
        context?.setShouldSmoothFonts(false)
        context?.interpolationQuality = .high
        return context
    }

    private static func picture(_ context: CGContext) -> Picture? {
        guard let image = context.makeImage() else { return nil }
        return Picture(cgImage: image, ciImage: CIImage(cgImage: image),
                       size: CGSize(width: image.width, height: image.height))
    }

    /// `#RRGGBB` as an sRGB colour; anything unreadable is white (the export's rule).
    static func cgColor(_ hex: String, alpha: Double = 1) -> CGColor {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else {
            return CGColor(srgbRed: 1, green: 1, blue: 1, alpha: alpha)
        }
        return CGColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                       blue: CGFloat(v & 0xFF) / 255, alpha: alpha)
    }
}
