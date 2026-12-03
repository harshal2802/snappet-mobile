import Foundation
import CoreGraphics
@testable import Snappet

/// A loose, per-element comparison of two frames with text, stickers or climb tags over a known
/// fixture picture (prompt 310). The phone's overlay reference was drawn by the Core Animation
/// tool on a phone; the compositor draws on the simulator. The two do not agree pixel for pixel
/// (glyph edges, shadow blur, the phone's encoder), so they are not compared pixel by pixel. Each
/// element is measured in its own region instead, in each frame, and the measures are compared:
///
/// - **present**: how many pixels it changes (against the fixture picture), and whether it is
///   there at all;
/// - **where**: the centroid of those pixels;
/// - **how big**: their bounding box;
/// - **which way**: the turn of their main axis (second moments), when the shape is long enough
///   to have one;
/// - **what colour**: their mean colour, as brightness and as the balance between channels.
///
/// The fixture picture is known exactly (`StudioGoldenPattern`), so "changed" is "differs from the
/// pattern by more than `threshold` in some channel". Pixels within a few pixels of an edge of the
/// pattern (its quarters, the moving block, the corner mark) are left out on both sides: both
/// encoders smear them.
struct StudioOverlayElementCompare {

    /// An element: a name and the region of the frame it is measured in.
    struct Element {
        let name: String
        let region: CGRect
    }

    struct Measure: CustomStringConvertible {
        let count: Int
        let centroid: CGPoint
        let bounds: CGRect
        /// Degrees, y down (positive = clockwise on screen), in -90…90; `nil` for a round shape.
        let angle: Double?
        let mean: (r: Double, g: Double, b: Double)

        var description: String {
            let a = angle.map { String(format: "%.1f°", $0) } ?? "—"
            return String(format: "n %d, at (%.1f, %.1f), %.0f×%.0f, turn %@, colour (%.0f, %.0f, %.0f)",
                          count, centroid.x, centroid.y, bounds.width, bounds.height, a, mean.r, mean.g, mean.b)
        }
    }

    /// How far apart two measures of one element may be.
    struct Tolerance {
        /// Fewer changed pixels than this: the element is absent.
        var presentCount = 150
        /// The changed-pixel count may differ by this share of the larger.
        var countShare = 0.35
        /// Centroids at most this far apart, in pixels.
        var centroid = 2.0
        /// Bounding boxes: each side at most this much bigger or smaller, in pixels.
        var boundsSize = 8.0
        /// Main axes at most this many degrees apart.
        var angle = 4.0
        /// Mean colour: brightness (mean of the channels) at most this far apart …
        var brightness = 16.0
        /// … and the balance between channels (red − green, green − blue) at most this far.
        var hue = 10.0
    }

    /// A channel must differ by more than this from the fixture picture for a pixel to count.
    var threshold = 40
    /// Pixels this close to an edge of the fixture picture are not counted.
    var edgeBand = 3

    /// The changed pixels of `image` inside `region`, measured. `pattern` is the fixture frame.
    func measure(_ image: StudioGoldenImage, pattern: StudioGoldenImage, edges: [Bool], region: CGRect) -> Measure {
        measure(image, region: region) { p, i in
            guard !edges[p] else { return false }
            let dr = abs(Int(image.rgba[i]) - Int(pattern.rgba[i]))
            let dg = abs(Int(image.rgba[i + 1]) - Int(pattern.rgba[i + 1]))
            let db = abs(Int(image.rgba[i + 2]) - Int(pattern.rgba[i + 2]))
            return max(dr, dg, db) > threshold
        }
    }

    /// The pixels of `image` inside `region` that `counts` picks (pixel index, byte index),
    /// measured (prompt 311: the tile's near-white glyphs, its saturated curve).
    func measure(_ image: StudioGoldenImage, region: CGRect, counts: (Int, Int) -> Bool) -> Measure {
        let w = image.width, h = image.height
        let x0 = max(0, Int(region.minX)), x1 = min(w, Int(region.maxX.rounded(.up)))
        let y0 = max(0, Int(region.minY)), y1 = min(h, Int(region.maxY.rounded(.up)))
        var n = 0.0, sx = 0.0, sy = 0.0, sxx = 0.0, syy = 0.0, sxy = 0.0, r = 0.0, g = 0.0, b = 0.0
        var minX = Int.max, minY = Int.max, maxX = Int.min, maxY = Int.min
        if x0 < x1, y0 < y1 {
            for y in y0 ..< y1 {
                for x in x0 ..< x1 {
                    let p = y * w + x
                    let i = p * 4
                    guard counts(p, i) else { continue }
                    let fx = Double(x) + 0.5, fy = Double(y) + 0.5
                    n += 1; sx += fx; sy += fy; sxx += fx * fx; syy += fy * fy; sxy += fx * fy
                    r += Double(image.rgba[i]); g += Double(image.rgba[i + 1]); b += Double(image.rgba[i + 2])
                    minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
                }
            }
        }
        guard n > 0 else {
            return Measure(count: 0, centroid: .zero, bounds: .zero, angle: nil, mean: (0, 0, 0))
        }
        let cx = sx / n, cy = sy / n
        let mu20 = sxx / n - cx * cx, mu02 = syy / n - cy * cy, mu11 = sxy / n - cx * cy
        // The main axis, and how much longer it is than the other.
        let spread = ((mu20 - mu02) * (mu20 - mu02) + 4 * mu11 * mu11).squareRoot()
        let major = (mu20 + mu02 + spread) / 2, minor = (mu20 + mu02 - spread) / 2
        let elongated = minor > 0 ? major / minor > 1.6 : major > 0
        let angle = elongated ? 0.5 * atan2(2 * mu11, mu20 - mu02) * 180 / .pi : nil
        return Measure(count: Int(n), centroid: CGPoint(x: cx, y: cy),
                       bounds: CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1),
                       angle: angle, mean: (r / n, g / n, b / n))
    }

    /// Which pixels of `pattern` are within `edgeBand` of a pixel of another colour.
    func edges(of pattern: StudioGoldenImage) -> [Bool] {
        let w = pattern.width, h = pattern.height
        var out = [Bool](repeating: false, count: w * h)
        func same(_ a: Int, _ b: Int) -> Bool {
            pattern.rgba[a * 4] == pattern.rgba[b * 4] && pattern.rgba[a * 4 + 1] == pattern.rgba[b * 4 + 1]
                && pattern.rgba[a * 4 + 2] == pattern.rgba[b * 4 + 2]
        }
        for y in 0 ..< h {
            for x in 0 ..< w {
                let p = y * w + x
                var edge = false
                for d in 1 ... edgeBand where !edge {
                    if x - d >= 0, !same(p, p - d) { edge = true }
                    if x + d < w, !same(p, p + d) { edge = true }
                    if y - d >= 0, !same(p, p - d * w) { edge = true }
                    if y + d < h, !same(p, p + d * w) { edge = true }
                }
                out[p] = edge
            }
        }
        return out
    }

    /// What differs between two measures of one element, in words; empty when they agree.
    static func differences(_ name: String, actual a: Measure, reference r: Measure, tolerance t: Tolerance) -> [String] {
        let aPresent = a.count >= t.presentCount, rPresent = r.count >= t.presentCount
        guard aPresent == rPresent else {
            return ["\(name): \(aPresent ? "drawn" : "missing") here, \(rPresent ? "drawn" : "missing") in the reference"
                    + " (\(a.count) vs \(r.count) pixels)"]
        }
        guard aPresent else { return [] }
        var out: [String] = []
        let larger = Double(max(a.count, r.count))
        if Double(abs(a.count - r.count)) > t.countShare * larger {
            out.append("\(name): \(a.count) pixels vs \(r.count)")
        }
        let distance = hypot(a.centroid.x - r.centroid.x, a.centroid.y - r.centroid.y)
        if distance > t.centroid {
            out.append(String(format: "%@: centre %.1f px from the reference's", name, distance))
        }
        if abs(a.bounds.width - r.bounds.width) > t.boundsSize || abs(a.bounds.height - r.bounds.height) > t.boundsSize {
            out.append(String(format: "%@: %.0f×%.0f vs %.0f×%.0f", name, a.bounds.width, a.bounds.height,
                              r.bounds.width, r.bounds.height))
        }
        if let aa = a.angle, let ra = r.angle {
            var d = abs(aa - ra).truncatingRemainder(dividingBy: 180)
            d = min(d, 180 - d)
            if d > t.angle { out.append(String(format: "%@: turned %.1f° vs %.1f°", name, aa, ra)) }
        }
        // One long and one round: the bounding boxes above already disagree.
        // Brightness and hue apart: the two renderers differ a little in brightness everywhere
        // (an encoder, a shadow's blur), while a wrong colour moves the balance between channels.
        let brightness = abs((a.mean.r + a.mean.g + a.mean.b) - (r.mean.r + r.mean.g + r.mean.b)) / 3
        let hue = max(abs((a.mean.r - a.mean.g) - (r.mean.r - r.mean.g)),
                      abs((a.mean.g - a.mean.b) - (r.mean.g - r.mean.b)))
        if brightness > t.brightness || hue > t.hue {
            out.append(String(format: "%@: colour (%.0f, %.0f, %.0f) vs (%.0f, %.0f, %.0f)", name,
                              a.mean.r, a.mean.g, a.mean.b, r.mean.r, r.mean.g, r.mean.b))
        }
        return out
    }
}
