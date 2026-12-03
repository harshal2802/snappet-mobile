import Foundation
import CoreGraphics

/// One video clip's HR placed on the composed output timeline — the per-clip analogue of the
/// session-wide `(hrSamples, hrTile)` pair. `samples` are already sliced to the clip's capture window
/// and rebased to clip-local time (`StudioHRPlacement` + `HRWindowSlicer`); the chart normalizes its own
/// x-axis, so only the relative shape matters. `Sendable` so it crosses into the AVFoundation export actor.
struct PlacedClipHR: Sendable, Equatable {
    var startSec: Double          // clip's start on the output timeline
    var durationSec: Double       // clip's output (trim+speed) length
    var samples: [HRPoint]
    /// The resolved HR stat **tile** for this clip — one composite tile drawn at the clip's slot.
    var tile: ResolvedHRTile? = nil
    /// When the tile is shown, if that is not the whole slot (prompt 303): during a transition two
    /// slots overlap, and each clip's tile is shown only over the stretch the clip owns
    /// (`StudioRenderPlan.PlacedMain.ownedStartSec`). `nil` = the slot's own start / end. The
    /// tile's values and its chart keep running over the whole slot either way.
    var visibleStartSec: Double? = nil
    var visibleEndSec: Double? = nil
}

/// The heart-rate tile in the **render plan** (prompt 311). Until prompt 311 the Studio drew it
/// twice: SwiftUI in the preview (`HRTileView`) and a Core Animation layer tree in the export
/// (`StudioOverlays.hrTileLayer`, through `AVVideoCompositionCoreAnimationTool`). Now
/// `StudioCompositor` draws it into the frame, for the preview and the export, from what this file
/// decides, like the text, stickers and climb tags of prompt 310. Foundation and CoreGraphics only.
///
/// The tile is cut into what changes and what does not:
/// - **the tile's face** (`HRTileLook`): the card, the chart and every metric's reading at this
///   moment. Its readings are the export's display segments (`HROverlayValues.segments`, the one
///   resolver of prompt 309, with `readingFraction` and the cut steps of prompt 325 inside), so a
///   face changes only where a reading changes, and its picture is rasterised once per face;
/// - **the chart's playhead dot** (`HRDotLook`): a small picture placed on every frame where the
///   export's dot keyframes put it.
///
/// All geometry is in **canvas pixels, top-left origin**, like the rest of `StudioRenderPlan`.
extension StudioRenderPlan {

    /// The id the HR tile goes by in an overlay feed's hidden set: the editing canvas hides it from
    /// the compositor while the tile is dragged or resized (prompt 310's hand-over). No overlay has it.
    static let hrTileOverlayID = UUID(uuidString: "00000000-0000-0000-0000-0000000003B1")!

    /// Core Animation's `shadowRadius` and Core Graphics' shadow `blur` are not the same unit.
    /// Prompt 310 matched a text shadow of radius 3 (the Core Animation export) with a blur of 10
    /// on the phone's reference; every tile shadow is converted with that ratio.
    static let shadowBlurPerRadius = 10.0 / 3.0

    // MARK: Slots

    /// Where one clip's tile sits on the output timeline: the clip's slot and the stretch it owns.
    struct HRSlot: Equatable, Sendable {
        let clipID: UUID
        let startSec: Double
        let durationSec: Double
        let ownedStartSec: Double
        let ownedEndSec: Double
    }

    static func hrSlots(_ clips: [PlacedMain]) -> [HRSlot] {
        clips.map { HRSlot(clipID: $0.clip.id, startSec: $0.startSec, durationSec: $0.durationSec,
                           ownedStartSec: $0.ownedStartSec, ownedEndSec: $0.ownedEndSec) }
    }

    /// The heart-rate tiles a composition draws, one per clip that has heart-rate content. The
    /// tile's values run over the clip's whole slot; it is SHOWN over the stretch the clip owns, so
    /// two clips' tiles are never drawn on top of each other during a transition (prompt 303). A
    /// clip that owns no stretch gets no tile. With no clip's tile at all, the session-wide tile
    /// (if any) over the whole timeline: the fallback for clips with no media link.
    static func placedHR(slots: [HRSlot], clipHRByID: [UUID: StudioClipHRContent],
                         sessionSamples: [HRPoint] = [], sessionTile: ResolvedHRTile? = nil,
                         totalDuration: Double) -> [PlacedClipHR] {
        let perClip: [PlacedClipHR] = slots.compactMap { slot in
            guard let content = clipHRByID[slot.clipID],
                  slot.ownedEndSec - slot.ownedStartSec > 1e-6 else { return nil }
            return PlacedClipHR(startSec: slot.startSec, durationSec: slot.durationSec,
                                samples: content.samples, tile: content.tile,
                                visibleStartSec: slot.ownedStartSec, visibleEndSec: slot.ownedEndSec)
        }
        if !perClip.isEmpty { return perClip }
        guard let sessionTile, totalDuration > 0 else { return [] }
        return [PlacedClipHR(startSec: 0, durationSec: totalDuration, samples: sessionSamples, tile: sessionTile)]
    }

    // MARK: What is drawn

    /// One metric's reading on the tile at a moment.
    struct HRTileValue: Hashable, Sendable {
        var metricRaw: String
        var value: String
        var unit: String?
        var hex: String
        var fraction: Double?

        init(metricRaw: String, reading: HROverlayValues.Reading) {
            self.metricRaw = metricRaw
            value = reading.value
            unit = reading.unit
            hex = reading.hex
            fraction = reading.fraction
        }

        var metric: HROverlayMetric { HROverlayMetric(rawValue: metricRaw) ?? .bpm }
    }

    /// What the tile looks like at one moment, everything its picture depends on: two moments
    /// with the same look share one rasterised picture.
    struct HRTileLook: Hashable, Sendable {
        var templateRaw: String
        /// The tile's box, in canvas pixels.
        var width: Double
        var height: Double
        var showChart: Bool
        var zoneColored: Bool
        var maxHR: Double
        var window: HRClipWindow?
        /// The clip's samples, as the chart draws them (the chart resamples them itself).
        var samples: [HRPoint]
        /// Every metric the tile lays out, in order, with its reading now.
        var values: [HRTileValue]

        var template: HRTileTemplate { HRTileTemplate(rawValue: templateRaw) ?? .hero }
        var metrics: [HROverlayMetric] { values.map(\.metric) }
    }

    /// The chart's playhead dot: its colour and its size (smaller on a sparkline).
    struct HRDotLook: Hashable, Sendable {
        var hex: String
        var sparkline: Bool
    }

    /// One clip's tile (or the session's), as the compositor draws it.
    struct HRTileLayer: Equatable, Sendable {
        let tile: ResolvedHRTile
        let samples: [HRPoint]
        /// The clip's slot: the tile's readings and its dot run over it.
        let slotStartSec: Double
        let slotDurationSec: Double
        /// Shown over `[visibleStartSec, visibleEndSec)`, or to the end when `reachesEnd`.
        let visibleStartSec: Double
        let visibleEndSec: Double
        let reachesEnd: Bool
        /// The tile's box on the canvas (top-left origin).
        let rect: CGRect
        /// The whole tile's opacity (the user's, at least the legible floor).
        let opacity: Double
        /// Where the chart's dot is, keyed over the slot (`hrDotKeys`); empty with no chart.
        let dotKeys: [HRChartGeometry.PlayheadKey]
        /// The dot's area on the tile (top-left of the tile's box), or `nil` with no chart.
        let chartRect: CGRect?
        let sparkline: Bool
    }

    /// The layer for one placed tile, or `nil` when it draws nothing (no tile, an empty window, an
    /// empty canvas).
    static func hrTileLayer(_ placed: PlacedClipHR, canvas: CGSize, totalDuration: Double) -> HRTileLayer? {
        guard let tile = placed.tile, canvas.width > 0, canvas.height > 0, totalDuration > 0 else { return nil }
        let gate = hrTileGate(slotStartSec: placed.startSec, slotDurationSec: placed.durationSec,
                              visibleStartSec: placed.visibleStartSec, visibleEndSec: placed.visibleEndSec)
        guard hrTileHasWindow(gate) else { return nil }
        let w = max(1, canvas.width * tile.width), h = max(1, canvas.height * tile.height)
        let rect = CGRect(x: tile.centerX * canvas.width - w / 2, y: tile.centerY * canvas.height - h / 2,
                          width: w, height: h)
        let layout = HRTileLayout.layout(template: tile.template, enabledMetrics: tile.enabledMetrics,
                                         tileRect: CGRect(origin: .zero, size: rect.size), hasChart: tile.showChart)
        let chartRect = tile.showChart && placed.samples.count >= 2 ? layout.chartRect : nil
        let sparkline = chartRect.map { $0.height < h * 0.30 } ?? false
        return HRTileLayer(
            tile: tile, samples: placed.samples,
            slotStartSec: placed.startSec, slotDurationSec: max(0, placed.durationSec),
            visibleStartSec: gate.start, visibleEndSec: gate.end,
            reachesEnd: gate.end >= totalDuration - epsilon,
            rect: rect,
            opacity: min(1, max(HRTile.minOpacity, tile.opacity)),
            dotKeys: chartRect == nil ? [] : hrDotKeys(HRChartGeometry.displaySeries(placed.samples), window: tile.window),
            chartRect: chartRect, sparkline: sparkline)
    }

    static func hrTileLayers(_ placed: [PlacedClipHR], canvas: CGSize, totalDuration: Double) -> [HRTileLayer] {
        placed.compactMap { hrTileLayer($0, canvas: canvas, totalDuration: totalDuration) }
    }

    // MARK: Time

    /// When a clip's tile is shown, in output seconds: its slot, narrowed to the given stretch.
    /// The stretch cannot reach outside the slot.
    static func hrTileGate(slotStartSec: Double, slotDurationSec: Double,
                           visibleStartSec: Double?, visibleEndSec: Double?) -> (start: Double, end: Double) {
        let slotEnd = slotStartSec + max(0, slotDurationSec)
        let start = min(slotEnd, max(slotStartSec, visibleStartSec ?? slotStartSec))
        let end = max(start, min(slotEnd, visibleEndSec ?? slotEnd))
        return (start, end)
    }

    /// Whether a tile with this window is drawn at all. An empty window is not.
    static func hrTileHasWindow(_ gate: (start: Double, end: Double)) -> Bool {
        gate.end - gate.start > 1e-6
    }

    /// Whether a tile is drawn at output time `t`. The window is half open (prompt 325's rule):
    /// at its end the tile is already gone, so at the instant one clip's tile hands over to the
    /// next one's (`s == e`), exactly one of them is drawn, the next one. A window that reaches
    /// the end of the timeline is drawn on its last frame.
    static func hrTileShown(_ layer: HRTileLayer, at t: Double) -> Bool {
        t >= layer.visibleStartSec
            && (t < layer.visibleEndSec || (layer.reachesEnd && t <= layer.visibleEndSec + epsilon))
    }

    /// How far through its clip's slot `t` is, 0…1.
    static func slotFraction(_ layer: HRTileLayer, at t: Double) -> Double {
        guard layer.slotDurationSec > 0 else { return 0 }
        return min(1, max(0, (t - layer.slotStartSec) / layer.slotDurationSec))
    }

    /// The tile's face at output time `t`: each metric's reading is the display segment showing at
    /// the slot fraction (`HROverlayValues.segment(in:atFraction:)`, the rule the export's opacity
    /// gates applied), so the number steps exactly where the old export's did, cut steps included.
    /// The gauge and the zone bar step with their reading (the old export's gauge glided between
    /// readings; the preview stepped).
    static func hrTileLook(_ layer: HRTileLayer, at t: Double) -> HRTileLook {
        let f = slotFraction(layer, at: t)
        let values: [HRTileValue] = layer.tile.metrics.compactMap { metric in
            guard let seg = HROverlayValues.segment(in: metric.segments, atFraction: f) ?? metric.segments.last
            else { return nil }
            return HRTileValue(metricRaw: metric.metricRaw, reading: seg.reading)
        }
        return HRTileLook(templateRaw: layer.tile.templateRaw,
                          width: Double(layer.rect.width), height: Double(layer.rect.height),
                          showChart: layer.tile.showChart, zoneColored: layer.tile.zoneColored,
                          maxHR: layer.tile.maxHR, window: layer.tile.window,
                          samples: layer.samples, values: values)
    }

    /// The playhead-dot keyframes the export animated (`HRChartGeometry.playheadKeyframes` over
    /// the chart's display series), with the times the Core Animation tool used: strictly rising
    /// (a key closer than 1e-4 to the one before is dropped) and, with two or more, the first at 0
    /// and the last at 1.
    static func hrDotKeys(_ chart: [HRPoint], window: HRClipWindow?) -> [HRChartGeometry.PlayheadKey] {
        var keys: [HRChartGeometry.PlayheadKey] = []
        var last = -1.0
        for k in HRChartGeometry.playheadKeyframes(chart, window: window) {
            let kt = min(1, max(0, k.keyTime))
            guard kt > last + 1e-4 else { continue }
            var key = k
            key.keyTime = kt
            keys.append(key)
            last = kt
        }
        if keys.count >= 2 {
            keys[0].keyTime = 0
            keys[keys.count - 1].keyTime = 1
        }
        return keys
    }

    /// The dot's normalized chart point (`x` 0…1, `y` 0…1 with 1 the top) and the bpm under it at
    /// slot fraction `f`: linear between the keys, as the export's animation played it.
    static func hrDotPoint(_ keys: [HRChartGeometry.PlayheadKey], at f: Double)
        -> (x: Double, y: Double, bpm: Double)? {
        guard let first = keys.first else { return nil }
        guard keys.count >= 2, f > first.keyTime else { return (first.x, first.y, first.bpm) }
        guard let i = keys.firstIndex(where: { $0.keyTime >= f }) else {
            let end = keys[keys.count - 1]
            return (end.x, end.y, end.bpm)
        }
        let a = keys[i - 1], b = keys[i]
        let span = b.keyTime - a.keyTime
        let p = span > 0 ? (f - a.keyTime) / span : 1
        return (a.x + (b.x - a.x) * p, a.y + (b.y - a.y) * p, a.bpm + (b.bpm - a.bpm) * p)
    }

    /// The dot at output time `t`: its look and its centre on the canvas. `nil` with no chart.
    static func hrDot(_ layer: HRTileLayer, at t: Double) -> (look: HRDotLook, center: CGPoint)? {
        guard let chart = layer.chartRect,
              let point = hrDotPoint(layer.dotKeys, at: slotFraction(layer, at: t)) else { return nil }
        let hex = layer.tile.zoneColored
            ? HeartRateZone.forBpm(point.bpm, maxHR: layer.tile.maxHR).colorHex
            : "#FF3B30"
        let center = CGPoint(x: layer.rect.minX + chart.minX + CGFloat(point.x) * chart.width,
                             y: layer.rect.minY + chart.minY + CGFloat(1 - point.y) * chart.height)
        return (HRDotLook(hex: hex, sparkline: layer.sparkline), center)
    }

    /// The overlay layers the compositor draws for the tiles at output time `t`, on top of the
    /// text, stickers and climb tags (as the Core Animation tool drew the tile over the frame):
    /// each shown tile's face, then its dot, at the tile's opacity. Built for this frame only.
    static func hrOverlayLayers(_ layers: [HRTileLayer], at t: Double)
        -> [(layer: OverlayLayer, opacity: Double)] {
        var out: [(layer: OverlayLayer, opacity: Double)] = []
        for layer in layers where hrTileShown(layer, at: t) {
            func drawn(_ look: OverlayLook, at center: CGPoint) -> OverlayLayer {
                OverlayLayer(overlayID: hrTileOverlayID, kind: .hrTile, look: look, center: center,
                             rotationDegrees: 0, startSec: layer.visibleStartSec, endSec: layer.visibleEndSec,
                             reachesEnd: layer.reachesEnd, opacity: layer.opacity, opacityKeyframes: [])
            }
            out.append((drawn(.hrTile(hrTileLook(layer, at: t)),
                              at: CGPoint(x: layer.rect.midX, y: layer.rect.midY)), layer.opacity))
            if let dot = hrDot(layer, at: t) {
                out.append((drawn(.hrDot(dot.look), at: dot.center), layer.opacity))
            }
        }
        return out
    }
}
