import Foundation

/// The one-tap **Fade in** / **Fade out** of a text, sticker or climb tag (prompt 330). Pure, so
/// the editor, the canvas, the compositor and the tests read one rule.
///
/// A fade is stored on the overlay as a length in seconds (`OverlayItem.fadeInSec` /
/// `fadeOutSec`), relative to the overlay's window: it starts at the window's start (fade in) or
/// ends at its end (fade out), wherever the window is moved, trimmed or resolved to (a climb tag
/// follows its clip's slot). The fade is an **envelope** that multiplies the overlay's own opacity,
/// keyframed or fixed (`StudioRenderPlan.overlayOpacity`). Manual keyframes are left alone by the
/// fade buttons, and the fade buttons by manual keyframes.
enum StudioOverlayFade {

    enum Edge: String, Sendable, CaseIterable {
        case fadeIn, fadeOut
        var title: String { self == .fadeIn ? "Fade in" : "Fade out" }
    }

    /// What one tap gives: half a second.
    static let defaultSec = 0.5

    /// Text, stickers and climb tags fade. A picture-in-picture is a video track with its own
    /// opacity path; its fades are keyframes for now.
    static func supports(_ kind: OverlayItem.Kind) -> Bool { kind != .video }

    /// The stored length of one edge's fade, `nil` when off.
    static func seconds(_ overlay: OverlayItem, _ edge: Edge) -> Double? {
        let value = edge == .fadeIn ? overlay.fadeInSec : overlay.fadeOutSec
        guard let value, value.isFinite, value > 0 else { return nil }
        return value
    }

    static func isOn(_ overlay: OverlayItem, _ edge: Edge) -> Bool { seconds(overlay, edge) != nil }

    /// The overlay with that edge's fade on (`seconds`) or off (`nil`).
    static func setting(_ overlay: OverlayItem, _ edge: Edge, seconds: Double?) -> OverlayItem {
        var ov = overlay
        let value = seconds.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        switch edge {
        case .fadeIn: ov.fadeInSec = value
        case .fadeOut: ov.fadeOutSec = value
        }
        return ov
    }

    /// The fade lengths as drawn over a window of `windowSec`. Each is at most the window; when the
    /// two together are longer than the window they are shortened in proportion, so the fade in
    /// ends where the fade out begins (a short overlay rises and falls, it never jumps).
    static func lengths(fadeIn: Double?, fadeOut: Double?, windowSec: Double) -> (fadeIn: Double, fadeOut: Double) {
        let window = windowSec.isFinite ? max(0, windowSec) : 0
        func clean(_ v: Double?) -> Double { v.map { $0.isFinite ? max(0, $0) : 0 } ?? 0 }
        var a = min(clean(fadeIn), window), b = min(clean(fadeOut), window)
        let sum = a + b
        if sum > window, sum > 0 {
            a *= window / sum
            b *= window / sum
        }
        return (a, b)
    }

    /// The envelope `0…1` at output time `t` for a window `[start, end]` with fades of the given
    /// (already fitted) lengths: a straight ramp up over `fadeIn` from `start`, down over `fadeOut`
    /// to `end`, `1` between. Outside the window it holds the ramp's end (`0` before a fade in,
    /// `0` after a fade out); the window itself is gated elsewhere.
    static func envelope(at t: Double, start: Double, end: Double, fadeIn: Double, fadeOut: Double) -> Double {
        guard t.isFinite else { return 0 }
        var e = 1.0
        if fadeIn > 0 { e = min(e, (t - start) / fadeIn) }
        if fadeOut > 0 { e = min(e, (end - t) / fadeOut) }
        return min(1, max(0, e))
    }

    /// The envelope for an overlay over the window `[start, end]` it is drawn in (the resolved,
    /// cut-to-the-timeline window).
    static func envelope(_ overlay: OverlayItem, at t: Double, start: Double, end: Double) -> Double {
        let l = lengths(fadeIn: overlay.fadeInSec, fadeOut: overlay.fadeOutSec, windowSec: end - start)
        return envelope(at: t, start: start, end: end, fadeIn: l.fadeIn, fadeOut: l.fadeOut)
    }
}
