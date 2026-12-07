import Foundation
import CoreGraphics

// MARK: - The heart-rate tile and the climb tag keep clear of each other (prompt 331 review, pure)
//
// The Studio's tile now starts where the feed draws it — with no feed default, the Broadcast band against
// the bottom edge — and a climb tag is added at y 0.85. Without a rule the tag sits inside the band, in
// the preview and the export. The feed has `ClipOverlayStyle.titleOrigin` for the same clash; this is the
// Studio's rule. It runs only when one of the two is ADDED: the one being added moves clear of the other
// (vertically), the other stays where it is, and nothing moves afterwards (the user's drags win).
//
// - A tag added while a tile is there: above a tile in the lower half, below a tile in the upper half
//   (the feed's stacking: at the bottom the title sits above the tile).
// - A tile added while tags are there: above the tags when the tile is in the lower half, below them when
//   it is in the upper half.
//
// All values are normalized to the canvas (0…1, y down). Unit-tested in `StudioTileTagLayoutTests`.

enum StudioTileTagLayout {

    /// The space left between the tile and a tag.
    static let gap = 0.015

    /// A vertical span, `top < bottom`.
    struct Span: Equatable, Sendable {
        var top: Double
        var bottom: Double
        var height: Double { bottom - top }
        var center: Double { (top + bottom) / 2 }
        init(top: Double, bottom: Double) { self.top = top; self.bottom = bottom }
        init(center: Double, height: Double) { self.init(top: center - height / 2, bottom: center + height / 2) }
        func overlaps(_ other: Span) -> Bool { top < other.bottom + gap && other.top < bottom + gap }
    }

    /// The climb tag's height as the render draws it, estimated: each line is the tag's font
    /// (`StudioOverlayPlan.climbTagFontFraction` of the canvas height × `scale`) at 1.25 line height, plus
    /// the box's padding (about 1 % of the height). `lines` should count a line that can be switched on
    /// later (the attempt), so the tile stays clear when it is.
    static func tagHeight(lines: Int, scale: Double) -> Double {
        Double(max(1, lines)) * StudioOverlayPlan.climbTagFontFraction * max(0.1, scale) * 1.25 + 0.012
    }

    /// The lines a climb tag can show: its rendered text's lines, plus the attempt line while it is off.
    static func tagLines(_ overlay: OverlayItem) -> Int {
        let rendered = StudioOverlayPlan.renderedContent(overlay)
        let lines = rendered.split(separator: "\n", omittingEmptySubsequences: false).count
        return max(1, lines) + (overlay.attemptNumber != nil && !overlay.showsAttempt ? 1 : 0)
    }

    /// The centre y of a tag being added at `preferredY`, clear of `tile` (none → `preferredY`).
    static func tagCenterY(preferredY: Double, tagHeight: Double, tile: Span?) -> Double {
        let tag = Span(center: preferredY, height: tagHeight)
        guard let tile, tag.overlaps(tile) else { return preferredY }
        let y = tile.center >= 0.5
            ? tile.top - gap - tagHeight / 2          // above a tile in the lower half
            : tile.bottom + gap + tagHeight / 2       // below a tile in the upper half
        return clamp(y, half: tagHeight / 2)
    }

    /// The centre y of a tile being added at `preferredY` with `height`, clear of every tag in `tags`.
    static func tileCenterY(preferredY: Double, height: Double, tags: [Span]) -> Double {
        let tile = Span(center: preferredY, height: height)
        let hit = tags.filter { $0.overlaps(tile) }
        guard !hit.isEmpty else { return preferredY }
        let y = tile.center >= 0.5
            ? (hit.map(\.top).min() ?? 0) - gap - height / 2       // above the tags
            : (hit.map(\.bottom).max() ?? 1) + gap + height / 2    // below the tags
        return clamp(y, half: height / 2)
    }

    private static func clamp(_ y: Double, half: Double) -> Double {
        guard half < 0.5 else { return 0.5 }
        return min(1 - half, max(half, y))
    }
}
