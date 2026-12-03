import Foundation
import CoreGraphics
import CoreText
import UIKit

/// The heart-rate tile's pictures for `StudioCompositor` (prompt 311): the tile's face at one
/// moment (`StudioRenderPlan.HRTileLook`) and its chart's playhead dot (`HRDotLook`). Drawn with
/// Core Graphics and Core Text into the same 8-bit sRGB bitmaps as the text and stickers
/// (`StudioOverlayRaster`, which keeps them in its cache under its 80 MB budget).
///
/// This is the Core Animation export's tile (`StudioOverlays.hrTileLayer`) drawn without Core
/// Animation, element by element, with the same numbers: `HRTileLayout` places every slot,
/// `HRTileStyle` gives every colour and radius, `HRChartGeometry` the curve, its zone stops and the
/// peak. Where the two cannot be the same:
/// - **Shadows**: Core Animation's `shadowRadius` r is drawn as a Core Graphics blur of
///   r × `StudioRenderPlan.shadowBlurPerRadius` (prompt 310's measured match).
/// - **Moments**: the old export cross-faded one layer per reading with opacity keyframes; here
///   the face is drawn with the reading of the moment (`hrTileLook`), so a reading changes on the
///   frame its segment starts, and the gauge steps instead of gliding.
/// - **The dot** is its own small picture, placed on every frame (`hrDot`), so a moving dot does
///   not make the tile be drawn again.
///
/// Drawn in the tile's own space with a **bottom-left** origin (Core Graphics', and the one the
/// Core Animation tool's tree used), so the export's frames carry over unchanged; the finished
/// picture is upright. Thread-safe: no state.
enum StudioHRTileRaster {

    private static let k = CGFloat(StudioRenderPlan.shadowBlurPerRadius)

    // MARK: Sizes

    /// The margin round the tile's box: room for the card's shadow.
    static func margin(_ look: StudioRenderPlan.HRTileLook) -> CGFloat {
        let radius = HRTileStyle.tileRadius(w: CGFloat(look.width), h: CGFloat(look.height))
        return ceil(max(8, 2 * radius * 0.45 * k))
    }

    static func pictureSize(_ look: StudioRenderPlan.HRTileLook) -> CGSize {
        let m = margin(look)
        return CGSize(width: ceil(CGFloat(look.width)) + 2 * m, height: ceil(CGFloat(look.height)) + 2 * m)
    }

    static func dotSize(_ look: StudioRenderPlan.HRDotLook) -> CGSize {
        let side: CGFloat = look.sparkline ? 11 : 16
        return CGSize(width: side, height: side)
    }

    // MARK: The tile

    static func drawTile(_ look: StudioRenderPlan.HRTileLook) -> StudioOverlayRaster.Picture? {
        let w = CGFloat(look.width), h = CGFloat(look.height)
        guard w >= 1, h >= 1 else { return nil }
        let size = pictureSize(look)
        guard let ctx = StudioOverlayRaster.bitmap(width: Int(size.width), height: Int(size.height)) else { return nil }
        // The tile's box, centred in the picture (the margin is the same all round).
        ctx.translateBy(x: (size.width - w) / 2, y: (size.height - h) / 2)

        let radius = HRTileStyle.tileRadius(w: w, h: h)
        let layout = HRTileLayout.layout(template: look.template, enabledMetrics: look.metrics,
                                         tileRect: CGRect(x: 0, y: 0, width: w, height: h), hasChart: look.showChart)
        func flip(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: h - r.maxY, width: r.width, height: r.height) }

        // The card's soft shadow is the shadow of everything on it (Core Animation's container
        // shadow), so the whole tile is drawn in one transparency layer that casts it.
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: radius * 0.45 * k,
                      color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: HRTileStyle.shadowAlpha))
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)

        // The "Glass HUD" panel: the kit's translucent fill and a hairline edge.
        let card = CGRect(x: 0, y: 0, width: w, height: h)
        ctx.addPath(CGPath(roundedRect: card, cornerWidth: radius, cornerHeight: radius, transform: nil))
        ctx.setFillColor(color(HRTileStyle.glassFillHex, HRTileStyle.glassFillAlpha))
        ctx.fillPath()
        let edge = card.insetBy(dx: 0.5, dy: 0.5)
        let edgeRadius = max(0, radius - 0.5)
        ctx.addPath(CGPath(roundedRect: edge, cornerWidth: edgeRadius, cornerHeight: edgeRadius, transform: nil))
        ctx.setStrokeColor(color(HRTileStyle.hairlineHex, HRTileStyle.hairlineAlpha))
        ctx.setLineWidth(1)
        ctx.strokePath()

        // Template chrome, coloured by the clip's overall zone (average bpm), static.
        let avg = averageBPM(look.samples)
        let zoneHex = avg > 0 ? HeartRateZone.forBpm(avg, maxHR: look.maxHR).colorHex : HeartRateZone.aerobic.colorHex
        for d in layout.decorations {
            drawDecoration(ctx, d, frame: flip(d.frame), zoneHex: zoneHex, tileRadius: radius)
        }

        if look.showChart, let chartRect = layout.chartRect, look.samples.count >= 2 {
            drawChart(ctx, look, frame: flip(chartRect), sparkline: chartRect.height < h * 0.30)
        }

        let valueByMetric = Dictionary(look.values.map { ($0.metricRaw, $0) }, uniquingKeysWith: { a, _ in a })
        for slot in layout.slots {
            guard let value = valueByMetric[slot.metric.rawValue] else { continue }
            drawSlot(ctx, slot, value: value, frame: flip(slot.frame))
        }

        ctx.endTransparencyLayer()
        ctx.restoreGState()
        return StudioOverlayRaster.picture(ctx)
    }

    // MARK: Slots

    private static func drawSlot(_ ctx: CGContext, _ slot: HRTileLayout.MetricSlot,
                                 value: StudioRenderPlan.HRTileValue, frame: CGRect) {
        switch slot.role {
        case .pill:
            drawPill(ctx, value, frame: frame, fontSize: slot.fontSize, align: slot.align)
        case .gauge:
            drawGauge(ctx, value, frame: frame)
        case .zoneBar:
            drawZoneBar(ctx, value, frame: frame, vertical: slot.zoneBarVertical)
        case .hero:
            drawHero(ctx, value, frame: frame, fontSize: slot.fontSize, align: slot.align)
        case .chip:
            ctx.addPath(CGPath(roundedRect: frame, cornerWidth: HRTileStyle.chipRadius(h: frame.height),
                               cornerHeight: HRTileStyle.chipRadius(h: frame.height), transform: nil))
            ctx.setFillColor(color(HRTileStyle.chipFillHex, HRTileStyle.chipFillAlpha))
            ctx.fillPath()
            // Caption at the top, the value under it.
            let capH = slot.showsLabel ? frame.height * 0.34 : 0
            if capH > 0 {
                drawPlain(ctx, slot.metric.tileCaption.uppercased(), color: heroWhite(HRTileStyle.captionAlpha),
                          fontSize: slot.fontSize * 0.62, weight: .semibold, align: .center,
                          in: CGRect(x: frame.minX, y: frame.maxY - capH, width: frame.width, height: capH),
                          shadow: false)
            }
            drawPlain(ctx, value.value, color: valueColor(value), fontSize: slot.fontSize, weight: .bold,
                      align: .center,
                      in: CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height - capH),
                      shadow: false)
        case .field where slot.showsLabel && slot.align == .leading:
            // A label column (leading) and a value column (trailing).
            drawPlain(ctx, slot.metric.tileCaption.uppercased(), color: heroWhite(HRTileStyle.captionAlpha),
                      fontSize: slot.fontSize * 0.62, weight: .semibold, align: .leading,
                      in: CGRect(x: frame.minX, y: frame.minY, width: frame.width * 0.5, height: frame.height),
                      shadow: true)
            drawValueUnit(ctx, value, fontSize: slot.fontSize, align: .trailing, in: frame)
        case .field:
            // The value, with its caption under it, or the value alone.
            let capH = slot.showsLabel ? frame.height * 0.32 : 0
            drawValueUnit(ctx, value, fontSize: slot.fontSize, align: slot.align,
                          in: CGRect(x: frame.minX, y: frame.minY + capH, width: frame.width, height: frame.height - capH))
            if capH > 0 {
                drawPlain(ctx, slot.metric.tileCaption.uppercased(), color: heroWhite(HRTileStyle.captionAlpha),
                          fontSize: slot.fontSize * 0.62, weight: .semibold, align: slot.align,
                          in: CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: capH), shadow: true)
            }
        }
    }

    /// The hero number and its small unit ("156" + "BPM") on one bottom line, shrunk to fit the
    /// column (never below half), like `HRTileView.heroValue`.
    private static func drawHero(_ ctx: CGContext, _ value: StudioRenderPlan.HRTileValue, frame: CGRect,
                                 fontSize base: CGFloat, align: HRTileLayout.TextAlign) {
        drawInline(ctx, value, in: frame, base: base, align: align, valueWeight: .heavy, unitScale: 0.34,
                   unitWeight: .bold, gapScale: 0.08, valueColor: heroWhite(), truncates: false)
    }

    /// A field's value with a small inline unit (the unit at half the value's size).
    private static func drawValueUnit(_ ctx: CGContext, _ value: StudioRenderPlan.HRTileValue, fontSize base: CGFloat,
                                      align: HRTileLayout.TextAlign, in rect: CGRect) {
        drawInline(ctx, value, in: rect, base: base, align: align, valueWeight: .bold, unitScale: 0.5,
                   unitWeight: .semibold, gapScale: 0.1, valueColor: valueColor(value), truncates: true)
    }

    private static func drawInline(_ ctx: CGContext, _ value: StudioRenderPlan.HRTileValue, in frame: CGRect,
                                   base: CGFloat, align: HRTileLayout.TextAlign, valueWeight: UIFont.Weight,
                                   unitScale: CGFloat, unitWeight: UIFont.Weight, gapScale: CGFloat,
                                   valueColor: CGColor, truncates: Bool) {
        func natural(_ size: CGFloat) -> CGFloat {
            let v = measure(value.value, font: tileFont(size, valueWeight)).width
            guard let unit = value.unit else { return ceil(v) }
            return ceil(v + size * gapScale + measure(unit, font: tileFont(size * unitScale, unitWeight)).width)
        }
        let fontSize = StudioOverlays.shrinkToFit(fontSize: base, naturalWidth: natural(base), available: frame.width)
        let valueFont = tileFont(fontSize, valueWeight)
        let vs = measure(value.value, font: valueFont)
        let unitFont = tileFont(fontSize * unitScale, unitWeight)
        let us = value.unit.map { measure($0, font: unitFont) } ?? .zero
        let gap = fontSize * gapScale
        let vw = min(vs.width, frame.width)
        let totalW = min(frame.width, vw + (value.unit != nil ? gap + us.width : 0))
        let startX: CGFloat
        switch align {
        case .leading: startX = 0
        case .trailing: startX = frame.width - totalW
        case .center: startX = (frame.width - totalW) / 2
        }
        let valY = (frame.height - vs.height) / 2
        let blur = max(3, fontSize * 0.08) * k
        drawLine(ctx, value.value, font: valueFont, color: valueColor,
                 frame: CGRect(x: frame.minX + startX, y: frame.minY + valY, width: vw, height: vs.height),
                 truncateTo: truncates ? vw : nil, shadowBlur: blur)
        if let unit = value.unit {
            // Its frame's bottom on the value's: about one baseline.
            drawLine(ctx, unit, font: unitFont, color: heroWhite(HRTileStyle.captionAlpha),
                     frame: CGRect(x: frame.minX + startX + vw + gap, y: frame.minY + valY,
                                   width: us.width, height: us.height),
                     truncateTo: nil, shadowBlur: blur)
        }
    }

    /// The zone pill: a zone-tinted capsule with a leading dot and the zone's uppercase label.
    private static func drawPill(_ ctx: CGContext, _ value: StudioRenderPlan.HRTileValue, frame: CGRect,
                                 fontSize: CGFloat, align: HRTileLayout.TextAlign) {
        let font = tileFont(fontSize, .bold)
        let text = value.value.uppercased()
        let ts = measure(text, font: font)
        let dotD = fontSize * 0.42, dotGap = fontSize * 0.34, hPad = fontSize * 0.6
        let textW = min(ceil(ts.width), frame.width - 2 * hPad - dotD - dotGap)
        let pw = min(frame.width, dotD + dotGap + textW + 2 * hPad)
        let ph = min(frame.height, ceil(ts.height) + fontSize * 0.56)
        let px: CGFloat
        switch align {
        case .leading: px = frame.minX
        case .trailing: px = frame.maxX - pw
        case .center: px = frame.midX - pw / 2
        }
        let pill = CGRect(x: px, y: frame.midY - ph / 2, width: pw, height: ph)
        ctx.addPath(CGPath(roundedRect: pill, cornerWidth: ph / 2, cornerHeight: ph / 2, transform: nil))
        ctx.setFillColor(color(value.hex, 0.16))
        ctx.fillPath()
        let edge = pill.insetBy(dx: 0.5, dy: 0.5)
        let edgeRadius = max(0, ph / 2 - 0.5)
        ctx.addPath(CGPath(roundedRect: edge, cornerWidth: edgeRadius, cornerHeight: edgeRadius, transform: nil))
        ctx.setStrokeColor(color(value.hex, 0.35))
        ctx.setLineWidth(1)
        ctx.strokePath()
        ctx.setFillColor(color(value.hex))
        ctx.fillEllipse(in: CGRect(x: px + hPad, y: pill.minY + (ph - dotD) / 2, width: dotD, height: dotD))
        guard textW > 0 else { return }
        drawLine(ctx, text, font: font, color: color(value.hex),
                 frame: CGRect(x: px + hPad + dotD + dotGap, y: pill.minY + (ph - ceil(ts.height)) / 2,
                               width: textW, height: ceil(ts.height)),
                 truncateTo: textW, shadowBlur: nil)
    }

    /// The %HRR sweep gauge: a faint full circle and the zone-coloured arc to the reading's
    /// fraction, clockwise from the top.
    private static func drawGauge(_ ctx: CGContext, _ value: StudioRenderPlan.HRTileValue, frame: CGRect) {
        let zone = color(value.hex)
        let frac = CGFloat(max(0.02, min(1, value.fraction ?? 1)))
        let lw = max(3, frame.width * 0.09)
        let r = (min(frame.width, frame.height) - lw) / 2
        guard r > 0 else { return }
        let c = CGPoint(x: frame.midX, y: frame.midY)
        ctx.setLineWidth(lw)
        ctx.setStrokeColor(color(value.hex, 0.16))
        ctx.strokeEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 3 * k, color: color(value.hex, 0.6))
        ctx.setStrokeColor(zone)
        ctx.setLineCap(.round)
        // y is up: from the top, decreasing angles go clockwise on screen.
        ctx.addArc(center: c, radius: r, startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi * frac, clockwise: true)
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// The segmented zone bar: five dim cells, the current zone's lit and glowing.
    private static func drawZoneBar(_ ctx: CGContext, _ value: StudioRenderPlan.HRTileValue, frame: CGRect,
                                    vertical: Bool) {
        let n = 5, gap: CGFloat = 3
        func cellFrame(_ i: Int) -> CGRect {
            if vertical {
                let cellH = (frame.height - gap * CGFloat(n - 1)) / CGFloat(n)
                // y is up: cell 0 is the top one.
                return CGRect(x: frame.minX, y: frame.maxY - CGFloat(i + 1) * cellH - CGFloat(i) * gap,
                              width: frame.width, height: cellH)
            }
            let cellW = (frame.width - gap * CGFloat(n - 1)) / CGFloat(n)
            return CGRect(x: frame.minX + CGFloat(i) * (cellW + gap), y: frame.minY, width: cellW, height: frame.height)
        }
        func zoneHex(_ z: Int) -> String { (HeartRateZone(rawValue: z) ?? .aerobic).colorHex }
        func cell(_ rect: CGRect) -> CGPath { CGPath(roundedRect: rect, cornerWidth: 2, cornerHeight: 2, transform: nil) }
        for i in 0 ..< n {
            let z = vertical ? 5 - i : i + 1
            ctx.addPath(cell(cellFrame(i)))
            ctx.setFillColor(color(zoneHex(z), 0.22))
            ctx.fillPath()
        }
        let current = HeartRateZone.zoneIndex(forColorHex: value.hex)
        guard (1 ... 5).contains(current) else { return }
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 2 * k, color: color(zoneHex(current), 0.7))
        ctx.addPath(cell(cellFrame(vertical ? 5 - current : current - 1)))
        ctx.setFillColor(color(zoneHex(current)))
        ctx.fillPath()
        ctx.restoreGState()
    }

    private static func drawDecoration(_ ctx: CGContext, _ d: HRTileLayout.Decoration, frame: CGRect,
                                       zoneHex: String, tileRadius: CGFloat) {
        switch d.kind {
        case .accentBar:
            ctx.saveGState()
            ctx.setShadow(offset: .zero, blur: 3 * k, color: color(zoneHex, 0.7))
            let r = min(frame.width, frame.height) / 2
            ctx.addPath(CGPath(roundedRect: frame, cornerWidth: min(frame.width / 2, r),
                               cornerHeight: min(frame.width / 2, r), transform: nil))
            ctx.setFillColor(color(zoneHex))
            ctx.fillPath()
            ctx.restoreGState()
        case .gradientSkin:
            let r = min(tileRadius, frame.width / 2, frame.height / 2)
            ctx.saveGState()
            ctx.addPath(CGPath(roundedRect: frame, cornerWidth: r, cornerHeight: r, transform: nil))
            ctx.clip()
            if let gradient = CGGradient(colorsSpace: StudioOverlayRaster.sRGB,
                                         colors: [color("#0E3A4A", 0.5), color(zoneHex, 0.5)] as CFArray,
                                         locations: [0, 1]) {
                ctx.drawLinearGradient(gradient, start: CGPoint(x: frame.minX, y: frame.midY),
                                       end: CGPoint(x: frame.maxX, y: frame.midY), options: [])
            }
            ctx.restoreGState()
        }
    }

    // MARK: The chart

    /// The zone-banded heart-rate trace (`PremiumHRCurve` / the old `tileChartLayer`), without its
    /// playhead dot (`drawDot`).
    private static func drawChart(_ ctx: CGContext, _ look: StudioRenderPlan.HRTileLook, frame rect: CGRect,
                                  sparkline: Bool) {
        let chart = HRChartGeometry.displaySeries(look.samples)
        let sparse = HRCadence.summarize(look.samples).isSparse(windowSec: look.samples.last?.t ?? 0)
        let pts = HRChartGeometry.normalizedPoints(chart)
        guard pts.count >= 2 else { return }
        func local(_ n: CGPoint) -> CGPoint {
            CGPoint(x: rect.minX + n.x * rect.width, y: rect.minY + n.y * rect.height)   // y = 1 is the top
        }
        let mapped = pts.map(local)

        // The extended window's panes and its footage ticks (prompt 115).
        if let window = look.window, window.isExtended, let maxT = chart.map(\.t).max(), maxT > 0 {
            let fs = window.footageStartFraction(maxT: maxT)
            let fe = window.footageEndFraction(maxT: maxT)
            for p in HRWindowRegionStyle.panes(footageStart: fs, footageEnd: fe) {
                ctx.setFillColor(color(p.hex, p.alpha))
                ctx.fill(CGRect(x: rect.minX + p.from * rect.width, y: rect.minY,
                                width: (p.to - p.from) * rect.width, height: rect.height))
            }
            for x in HRWindowRegionStyle.tickXs(footageStart: fs, footageEnd: fe) {
                ctx.setFillColor(color(HRWindowRegionStyle.tickHex, HRWindowRegionStyle.tickAlpha))
                ctx.fill(CGRect(x: rect.minX + x * rect.width - HRWindowRegionStyle.tickWidth / 2, y: rect.minY,
                                width: HRWindowRegionStyle.tickWidth, height: rect.height))
            }
        }
        let smooth = HRChartGeometry.smoothedPath(through: mapped)
        let lw: CGFloat = sparkline ? HRTileStyle.lineWidthSpark : HRTileStyle.lineWidthFull
        let dash: [CGFloat] = sparse ? [lw * 2.2, lw * 1.8] : []
        let peakZone = HeartRateZone.forBpm(HRChartGeometry.peakBPM(look.samples), maxHR: look.maxHR)
        let glowHex = look.zoneColored ? peakZone.colorHex : "#FF3B30"

        // The area under the curve, a flat wash.
        let area = CGMutablePath()
        area.addPath(smooth)
        if let first = mapped.first, let last = mapped.last {
            area.addLine(to: CGPoint(x: last.x, y: rect.minY))
            area.addLine(to: CGPoint(x: first.x, y: rect.minY))
            area.closeSubpath()
        }
        ctx.addPath(area)
        ctx.setFillColor(color(glowHex, HRTileStyle.areaTopAlpha * (sparse ? 0.22 : 0.55)))
        ctx.fillPath()

        func strokeStyle() {
            ctx.setLineWidth(lw)
            ctx.setLineCap(sparse ? .butt : .round)
            ctx.setLineJoin(.round)
            ctx.setLineDash(phase: 0, lengths: dash)
        }

        // The glow under the stroke.
        ctx.saveGState()
        ctx.setAlpha(sparse ? 0.7 : 1)
        ctx.setShadow(offset: .zero, blur: (sparkline ? 2 : 3) * k, color: color(glowHex, HRTileStyle.curveGlowAlpha))
        ctx.addPath(smooth)
        strokeStyle()
        ctx.setStrokeColor(color(glowHex))
        ctx.strokePath()
        ctx.restoreGState()

        // The zone-banded stroke: a horizontal gradient through the stroke's shape.
        let stops = look.zoneColored ? HRChartGeometry.zoneStops(chart, maxHR: look.maxHR) : []
        ctx.saveGState()
        ctx.addPath(smooth)
        strokeStyle()
        if stops.count >= 2,
           let gradient = CGGradient(colorsSpace: StudioOverlayRaster.sRGB,
                                     colors: stops.map { color($0.hex) } as CFArray,
                                     locations: stops.map { CGFloat($0.location) }) {
            ctx.replacePathWithStrokedPath()
            ctx.clip()
            ctx.drawLinearGradient(gradient, start: CGPoint(x: rect.minX, y: rect.midY),
                                   end: CGPoint(x: rect.maxX, y: rect.midY), options: [])
        } else {
            ctx.setStrokeColor(color(look.zoneColored ? peakZone.colorHex : "#FF3B30"))
            ctx.strokePath()
        }
        ctx.restoreGState()

        // The peak's number above the hump (full chart only).
        if !sparkline, let pk = HRChartGeometry.peakIndex(pts), let peak = HRChartGeometry.peakBPM(look.samples) {
            let f = max(9, rect.height * 0.16)
            let center = min(rect.maxY - f / 2, mapped[pk].y + rect.height * 0.18)
            drawPlain(ctx, "\(Int(peak.rounded()))", color: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.9),
                      fontSize: f, weight: .bold, align: .center,
                      in: CGRect(x: mapped[pk].x - f * 1.5, y: center - f / 2, width: f * 3, height: f), shadow: true)
        }
    }

    // MARK: The dot

    /// The chart's playhead dot: a zone-tinted halo, a white disc and a zone-coloured core.
    static func drawDot(_ look: StudioRenderPlan.HRDotLook) -> StudioOverlayRaster.Picture? {
        let size = dotSize(look)
        guard let ctx = StudioOverlayRaster.bitmap(width: Int(size.width), height: Int(size.height)) else { return nil }
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        func disc(_ d: CGFloat, _ fill: CGColor) {
            ctx.setFillColor(fill)
            ctx.fillEllipse(in: CGRect(x: c.x - d / 2, y: c.y - d / 2, width: d, height: d))
        }
        disc(look.sparkline ? 11 : 16, color(look.hex, 0.35))
        disc(look.sparkline ? 7 : 10, CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        disc(look.sparkline ? 4 : 6, color(look.hex))
        return StudioOverlayRaster.picture(ctx)
    }

    // MARK: Text

    /// The kit's tabular rounded font (SF Rounded, monospaced figures), as the export used.
    static func tileFont(_ size: CGFloat, _ weight: UIFont.Weight) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        var desc = base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor
        let tabular: [UIFontDescriptor.FeatureKey: Int] = [.type: kNumberSpacingType, .selector: kMonospacedNumbersSelector]
        desc = desc.addingAttributes([.featureSettings: [tabular]])
        return UIFont(descriptor: desc, size: size)
    }

    private static func line(_ text: String, font: UIFont, color: CGColor) -> CTLine {
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font as CTFont,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color]
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
    }

    /// A line's width and its height (ascent + descent + leading), the size a text layer took.
    static func measure(_ text: String, font: UIFont) -> CGSize {
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let width = CTLineGetTypographicBounds(line(text, font: font, color: CGColor(gray: 1, alpha: 1)),
                                               &ascent, &descent, &leading)
        return CGSize(width: CGFloat(width), height: ceil(ascent + descent + leading))
    }

    /// One line of text in `frame` (bottom-left space), from its top, as a text layer draws it:
    /// cut with "…" to `truncateTo` when it is wider; a soft black shadow when `shadowBlur` is set.
    private static func drawLine(_ ctx: CGContext, _ text: String, font: UIFont, color: CGColor, frame: CGRect,
                                 truncateTo: CGFloat?, shadowBlur: CGFloat?) {
        var drawn = line(text, font: font, color: color)
        if let limit = truncateTo, CGFloat(CTLineGetTypographicBounds(drawn, nil, nil, nil)) > limit + 0.5 {
            let ellipsis = line("…", font: font, color: color)
            guard let cut = CTLineCreateTruncatedLine(drawn, Double(max(0, limit)), .end, ellipsis) else { return }
            drawn = cut
        }
        var ascent: CGFloat = 0
        CTLineGetTypographicBounds(drawn, &ascent, nil, nil)
        ctx.saveGState()
        if let shadowBlur {
            ctx.setShadow(offset: .zero, blur: shadowBlur,
                          color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: HRTileStyle.textShadowAlpha))
        }
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: frame.minX, y: frame.maxY - ascent)
        CTLineDraw(drawn, ctx)
        ctx.restoreGState()
    }

    /// A single line aligned in `rect` and centred in its height (the old `plainTextLayer`).
    private static func drawPlain(_ ctx: CGContext, _ text: String, color: CGColor, fontSize: CGFloat,
                                  weight: UIFont.Weight, align: HRTileLayout.TextAlign, in rect: CGRect, shadow: Bool) {
        let font = tileFont(fontSize, weight)
        let size = measure(text, font: font)
        let tw = min(rect.width, ceil(size.width)), th = size.height
        let x: CGFloat
        switch align {
        case .leading: x = rect.minX
        case .center: x = rect.midX - tw / 2
        case .trailing: x = rect.maxX - tw
        }
        drawLine(ctx, text, font: font, color: color, frame: CGRect(x: x, y: rect.midY - th / 2, width: tw, height: th),
                 truncateTo: tw, shadowBlur: shadow ? max(3, fontSize * 0.08) * k : nil)
    }

    // MARK: Colours

    private static func color(_ hex: String, _ alpha: CGFloat = 1) -> CGColor {
        StudioOverlayRaster.cgColor(hex, alpha: Double(alpha))
    }

    private static func heroWhite(_ alpha: CGFloat = 1) -> CGColor { color(HRTileStyle.heroTextHex, alpha) }

    /// Zone hue for the live-intensity metrics, near-white for the aggregates.
    private static func valueColor(_ value: StudioRenderPlan.HRTileValue) -> CGColor {
        switch value.metric {
        case .zone, .hrr, .redline, .recovery: return color(value.hex)
        default: return heroWhite(HRTileStyle.valueAlpha)
        }
    }

    private static func averageBPM(_ samples: [HRPoint]) -> Double {
        let v = samples.map(\.bpm).filter { $0 > 0 }
        return v.isEmpty ? 0 : v.reduce(0, +) / Double(v.count)
    }
}
