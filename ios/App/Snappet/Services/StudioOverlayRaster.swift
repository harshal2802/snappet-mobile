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
/// - The Clips feed's title block, for "Share with heart rate" (prompt 334): `StudioClipTitleRaster`.
/// - The heart-rate tile's face at one moment and its chart dot (prompt 311): `StudioHRTileRaster`.
///   A tile's face changes with its readings, so it is drawn again only when a reading changes,
///   and those pictures are never pinned: the least recently used goes first, as for any other.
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

    /// How many bytes of pictures are kept (4 bytes a pixel). A project has a handful of
    /// overlays, but one picture can be large (a 4K-wide caption, a big sticker), and a resize or
    /// a text edit makes a new look: the pictures used longest ago are dropped first. The cache is
    /// emptied when the Studio closes and on a memory warning (`StudioEditorViewModel`).
    static let byteBudget = 80 * 1_048_576

    private struct Cache {
        var pictures: [StudioRenderPlan.OverlayLook: Picture] = [:]
        /// Least recently used first.
        var order: [StudioRenderPlan.OverlayLook] = []
        var bytes = 0
        /// Looks that draw nothing (an unknown symbol), so they are not tried on every frame.
        var empty: Set<StudioRenderPlan.OverlayLook> = []
        /// Picture sizes measured without drawing (the editing canvas's hit boxes). At most
        /// `sizeCapacity` (each is a few bytes; emptied when full).
        var sizes: [StudioRenderPlan.OverlayLook: CGSize] = [:]
        var made = 0
        /// The looks each live composition draws (its feed's working set): never dropped for the
        /// budget, so two big pictures of one project are not drawn again on every frame.
        var pinned: [ObjectIdentifier: Set<StudioRenderPlan.OverlayLook>] = [:]

        func isPinned(_ look: StudioRenderPlan.OverlayLook) -> Bool {
            pinned.values.contains { $0.contains(look) }
        }

        mutating func remember(_ size: CGSize, for look: StudioRenderPlan.OverlayLook) {
            if sizes[look] == nil, sizes.count >= StudioOverlayRaster.sizeCapacity { sizes.removeAll() }
            sizes[look] = size
        }

        mutating func touch(_ look: StudioRenderPlan.OverlayLook) {
            if let i = order.firstIndex(of: look) { order.remove(at: i) }
            order.append(look)
        }
    }
    private static let cache = OSAllocatedUnfairLock(initialState: Cache())

    static func bytes(of picture: Picture) -> Int { Int(picture.size.width) * Int(picture.size.height) * 4 }

    /// How many pictures have been drawn since launch. Read by tests (a picture is drawn once).
    static var drawCount: Int { cache.withLock { $0.made } }
    /// The bytes of the pictures kept now. Read by tests.
    static var keptBytes: Int { cache.withLock { $0.bytes } }

    /// The picture for `look`, drawn on first use. `nil` when it draws nothing (an unknown
    /// symbol, empty text).
    static func picture(for look: StudioRenderPlan.OverlayLook) -> Picture? {
        let hit: Picture?? = cache.withLock { state in
            if let found = state.pictures[look] { state.touch(look); return .some(found) }
            if state.empty.contains(look) { return .some(nil) }
            return nil
        }
        if let hit { return hit }
        let drawn = draw(look)
        cache.withLock { state in
            state.made += 1
            guard let drawn else { state.empty.insert(look); return }
            if let old = state.pictures[look] { state.bytes -= bytes(of: old) }
            state.pictures[look] = drawn
            state.bytes += bytes(of: drawn)
            state.touch(look)
            state.remember(drawn.size, for: look)
            // Over the budget: drop the least recently used, never the one just drawn and never one
            // a live composition draws (the budget floats up to the working set).
            var index = 0
            while state.bytes > byteBudget, index < state.order.count - 1 {
                let candidate = state.order[index]
                guard !state.isPinned(candidate) else { index += 1; continue }
                state.order.remove(at: index)
                if let picture = state.pictures.removeValue(forKey: candidate) { state.bytes -= bytes(of: picture) }
            }
        }
        return drawn
    }

    /// The looks `owner` (a `StudioOverlayFeed`) draws now: kept whatever the budget. Replaces
    /// the owner's previous set; an empty set releases it.
    static func setWorkingSet(_ looks: Set<StudioRenderPlan.OverlayLook>, for owner: ObjectIdentifier) {
        cache.withLock { state in
            if looks.isEmpty { state.pinned[owner] = nil } else { state.pinned[owner] = looks }
        }
    }

    static let sizeCapacity = 512

    /// The picture for `look` if it is already drawn; never draws. The editing canvas asks this
    /// first, so a slider tick does not rasterise on the main thread (the compositor draws on its
    /// own queue).
    static func cachedPicture(for look: StudioRenderPlan.OverlayLook) -> Picture? {
        cache.withLock { state in
            guard let found = state.pictures[look] else { return nil }
            state.touch(look)
            return found
        }
    }

    /// The size of `look`'s picture, measured without drawing it (Core Text's layout for text, the
    /// symbol's size for a sticker); `nil` when it draws nothing. For the canvas's hit boxes.
    static func pictureSize(for look: StudioRenderPlan.OverlayLook) -> CGSize? {
        if let known = cache.withLock({ $0.sizes[look] }) { return known }
        let size: CGSize?
        switch look {
        case .text(let text):
            let laid = layout(text)
            size = laid.length > 0 ? textPictureSize(text, measured: laid.size) : nil
        case .sticker(let sticker):
            size = StudioOverlays.stickerSize(symbol: sticker.symbol, pointSize: CGFloat(sticker.pointSize),
                                              maxSide: CGFloat(sticker.maxSide))
        case .hrTile(let tile):
            size = StudioHRTileRaster.pictureSize(tile)
        case .hrDot(let dot):
            size = StudioHRTileRaster.dotSize(dot)
        case .clipTitle(let title):
            size = StudioClipTitleRaster.pictureSize(title)
        }
        if let size {
            cache.withLock { state in
                state.remember(size, for: look)
            }
        }
        return size
    }

    /// Forget every picture: when the Studio closes, on a memory warning, and in tests.
    static func removeAll() {
        cache.withLock { state in
            let made = state.made, pinned = state.pinned
            state = Cache()
            state.made = made
            state.pinned = pinned      // the live compositions' working sets stay; their pictures go
        }
    }

    /// Empty the cache on every memory warning from now on. Called by the Studio; registers once.
    @MainActor static func emptyOnMemoryWarnings() {
        guard memoryWarningObserver == nil else { return }
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil) { _ in
            removeAll()
        }
    }
    @MainActor private static var memoryWarningObserver: NSObjectProtocol?

    static func draw(_ look: StudioRenderPlan.OverlayLook) -> Picture? {
        switch look {
        case .text(let text): return drawText(text)
        case .sticker(let sticker): return drawSticker(sticker)
        case .hrTile(let tile): return StudioHRTileRaster.drawTile(tile)
        case .hrDot(let dot): return StudioHRTileRaster.drawDot(dot)
        case .clipTitle(let title): return StudioClipTitleRaster.draw(title)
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
        textBox(look, measured: layout(look).size).box
    }

    private static func textBox(_ look: StudioRenderPlan.TextLook, measured: CGSize)
        -> (box: CGSize, textOrigin: CGPoint, text: CGSize) {
        StudioRenderPlan.textBox(textSize: measured, wrapWidth: look.wrapWidth, maxHeight: look.maxHeight)
    }

    /// The margin a text picture has round its box: room for the shadow. Core Graphics' blur
    /// reaches about twice its value before it is invisible, so the margin is that (less and the
    /// faint edge of the shadow was cut off in a straight line).
    static func shadowMargin(_ look: StudioRenderPlan.TextLook) -> Double {
        look.highlightHex == nil ? ceil(2 * StudioRenderPlan.textShadowBlur) : 0
    }

    private static func textPictureSize(_ look: StudioRenderPlan.TextLook, measured: CGSize) -> CGSize {
        let box = textBox(look, measured: measured).box
        let margin = shadowMargin(look)
        return CGSize(width: box.width + 2 * margin, height: box.height + 2 * margin)
    }

    private static func drawText(_ look: StudioRenderPlan.TextLook) -> Picture? {
        let laid = layout(look)
        guard laid.length > 0 else { return nil }
        let box = textBox(look, measured: laid.size)
        // A shadow reaches past the glyphs; the picture grows by that all round so the box stays
        // centred in it.
        let margin = shadowMargin(look)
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
        // One pixel of slack in the frame so the measured lines are never wrapped again: half on
        // each side across (the lines are centred), and below the text, because Core Text lays
        // the lines out from the frame's top, which stays the text's top (y is up here).
        let textRect = CGRect(x: margin + box.textOrigin.x - 0.5,
                              y: margin + box.textOrigin.y - 1,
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

    static func bitmap(width: Int, height: Int) -> CGContext? {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.setAllowsAntialiasing(true)
        context?.setShouldSmoothFonts(false)
        context?.interpolationQuality = .high
        return context
    }

    static func picture(_ context: CGContext) -> Picture? {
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
