import XCTest
@testable import Snappet

/// The heart-rate tile in the render plan (prompt 311), pure: which tile is shown when (one on the
/// handover frame), what it shows at a moment, where its dot is, and how the tiles are placed.
final class StudioHRTilePlanTests: XCTestCase {

    private let canvas = CGSize(width: 540, height: 960)

    private func reading(_ value: String, _ hex: String = "#FF9500", fraction: Double? = nil) -> HROverlayValues.Reading {
        HROverlayValues.Reading(text: value, hex: hex, value: value, unit: "BPM", fraction: fraction)
    }

    /// A hero tile whose number is `values[i]` over the i-th equal part of the clip.
    private func tile(_ values: [String], chart: Bool = true, opacity: Double = 1) -> ResolvedHRTile {
        let n = Double(values.count)
        let segments = values.enumerated().map { i, v in
            HROverlayValues.Segment(reading: reading(v), start: Double(i) / n, end: Double(i + 1) / n)
        }
        return ResolvedHRTile(templateRaw: HRTileTemplate.hero.rawValue, centerX: 0.5, centerY: 0.5,
                              width: 0.62, height: 0.16, showChart: chart, zoneColored: true, maxHR: 190,
                              opacity: opacity, window: nil,
                              metrics: [ResolvedTileMetric(metricRaw: HROverlayMetric.bpm.rawValue, segments: segments)])
    }

    private var samples: [HRPoint] { StudioGoldenScene.heartRate }

    /// Two 1 s clips and a 0.6 s transition: A 0–1 s, B 0.4–1.4 s, A owns up to 0.7 s.
    private func transitionLayers(_ tile: ResolvedHRTile) -> [StudioRenderPlan.HRTileLayer] {
        let a = UUID(), b = UUID()
        let slots = [StudioRenderPlan.HRSlot(clipID: a, startSec: 0, durationSec: 1, ownedStartSec: 0, ownedEndSec: 0.7),
                     StudioRenderPlan.HRSlot(clipID: b, startSec: 0.4, durationSec: 1, ownedStartSec: 0.7, ownedEndSec: 1.4)]
        let content = StudioClipHRContent(samples: samples, tile: tile)
        let placed = StudioRenderPlan.placedHR(slots: slots, clipHRByID: [a: content, b: content], totalDuration: 1.4)
        return StudioRenderPlan.hrTileLayers(placed, canvas: canvas, totalDuration: 1.4)
    }

    private func tileFaces(_ layers: [StudioRenderPlan.HRTileLayer], at t: Double) -> [StudioRenderPlan.HRTileLook] {
        StudioRenderPlan.hrOverlayLayers(layers, at: t).compactMap {
            if case .hrTile(let look) = $0.layer.look { return look }
            return nil
        }
    }

    // MARK: One tile on the handover frame (acceptance 2)

    /// At the instant one clip's tile hands over to the next one's (`s == e`), exactly one is
    /// drawn: the next one. The Core Animation export drew both there before prompt 325 (the
    /// overlay reference's `ref-hr-tile-transition-f021`, captured 2026-11-26).
    func testExactlyOneTileAtTheHandoverInstant() throws {
        let layers = transitionLayers(tile(["118", "131"]))
        XCTAssertEqual(layers.count, 2)
        let (a, b) = (layers[0], layers[1])
        XCTAssertEqual(a.visibleEndSec, b.visibleStartSec, "the windows meet: s == e")
        let handover = a.visibleEndSec
        XCTAssertFalse(StudioRenderPlan.hrTileShown(a, at: handover), "the window is half open: gone at its end")
        XCTAssertTrue(StudioRenderPlan.hrTileShown(b, at: handover))
        XCTAssertEqual(tileFaces(layers, at: handover).count, 1)
        // B's face: 0.3 of its slot, so its first number.
        XCTAssertEqual(tileFaces(layers, at: handover).first?.values.first?.value, "118")
        // A hair before: A alone, at 0.7 of its slot.
        XCTAssertEqual(tileFaces(layers, at: handover - 1e-6).map { $0.values.first?.value }, ["131"])
        // Every frame of the scene draws exactly one tile.
        for frame in 0 ..< 42 {
            XCTAssertEqual(tileFaces(layers, at: Double(frame) / 30).count, 1, "frame \(frame)")
        }
        // The output frame times the compositor gets at 600 ticks a second.
        XCTAssertEqual(tileFaces(layers, at: CMTimeSeconds(420)).count, 1)
    }

    private func CMTimeSeconds(_ ticks: Int) -> Double { Double(ticks) / 600 }

    /// The last tile is drawn on the timeline's last frame (its window reaches the end).
    func testTheLastTileIsDrawnAtTheEnd() {
        let layers = transitionLayers(tile(["118"]))
        XCTAssertTrue(layers[1].reachesEnd)
        XCTAssertFalse(layers[0].reachesEnd)
        XCTAssertEqual(tileFaces(layers, at: 1.4).count, 1)
        XCTAssertEqual(tileFaces(layers, at: 1.4 + 0.01).count, 0)
        XCTAssertEqual(tileFaces(layers, at: -0.01).count, 0)
    }

    /// The gate: the slot, narrowed to the owned stretch, never outside the slot; an empty
    /// stretch draws nothing (the rule the composer's tiles have been gated with since prompt 303).
    func testTheGateIsTheSlotNarrowedToTheOwnedStretch() {
        typealias Case = (start: Double, dur: Double, vs: Double?, ve: Double?, gate: (Double, Double), shown: Bool)
        let cases: [Case] = [
            (0, 1, nil, nil, (0, 1), true),            // the whole slot
            (0.4, 1, 0.7, 1.4, (0.7, 1.4), true),      // the incoming clip of a transition
            (1, 2, 0.5, 4, (1, 3), true),              // a stretch reaching outside the slot is cut to it
            (0, 1, 0.6, 0.6, (0.6, 0.6), false),       // owns nothing: not drawn
            (0, 1, 0.8, 0.2, (0.8, 0.8), false)]       // an end before the start: empty
        for c in cases {
            let gate = StudioRenderPlan.hrTileGate(slotStartSec: c.start, slotDurationSec: c.dur,
                                                   visibleStartSec: c.vs, visibleEndSec: c.ve)
            XCTAssertEqual(gate.start, c.gate.0, accuracy: 1e-12, "\(c)")
            XCTAssertEqual(gate.end, c.gate.1, accuracy: 1e-12, "\(c)")
            XCTAssertEqual(StudioRenderPlan.hrTileHasWindow(gate), c.shown, "\(c)")
        }
    }

    // MARK: Placement

    func testAClipThatOwnsNoStretchGetsNoTileAndTheSessionTileIsTheFallback() {
        let a = UUID(), b = UUID()
        let slots = [StudioRenderPlan.HRSlot(clipID: a, startSec: 0, durationSec: 1, ownedStartSec: 0, ownedEndSec: 1),
                     StudioRenderPlan.HRSlot(clipID: b, startSec: 1, durationSec: 1, ownedStartSec: 1, ownedEndSec: 1)]
        let content = StudioClipHRContent(samples: samples, tile: tile(["1"]))
        XCTAssertEqual(StudioRenderPlan.placedHR(slots: slots, clipHRByID: [a: content, b: content],
                                                 sessionTile: tile(["9"]), totalDuration: 2).count, 1)
        // No clip's content: the session tile over the whole timeline.
        let session = StudioRenderPlan.placedHR(slots: slots, clipHRByID: [:], sessionSamples: samples,
                                                sessionTile: tile(["9"]), totalDuration: 2)
        XCTAssertEqual(session.count, 1)
        XCTAssertEqual(session.first?.startSec, 0)
        XCTAssertEqual(session.first?.durationSec, 2)
        let layer = StudioRenderPlan.hrTileLayers(session, canvas: canvas, totalDuration: 2)
        XCTAssertEqual(layer.first?.visibleStartSec, 0)
        XCTAssertEqual(layer.first?.visibleEndSec, 2)
        XCTAssertEqual(StudioRenderPlan.placedHR(slots: slots, clipHRByID: [:], totalDuration: 2), [])
        // The composer's own entry point keeps its rule (no session fallback there).
        XCTAssertEqual(StudioComposer.placedHR(clips: [], clipHRByID: [a: content]), [])
    }

    func testTheTilesBoxOpacityAndChart() throws {
        let layers = transitionLayers(tile(["1"], opacity: 0.1))
        let layer = try XCTUnwrap(layers.first)
        XCTAssertEqual(layer.rect.midX, 270, accuracy: 1e-9)
        XCTAssertEqual(layer.rect.midY, 480, accuracy: 1e-9)
        XCTAssertEqual(layer.rect.width, 540 * 0.62, accuracy: 1e-9)
        XCTAssertEqual(layer.rect.height, 960 * 0.16, accuracy: 1e-9)
        XCTAssertEqual(layer.opacity, HRTile.minOpacity, "clamped to the legible floor, as the export did")
        let chart = try XCTUnwrap(layer.chartRect)
        XCTAssertTrue(CGRect(origin: .zero, size: layer.rect.size).contains(chart))
        XCTAssertTrue(layer.sparkline, "the hero's chart is a sparkline")
        // No chart: no dot.
        let plain = transitionLayers(tile(["1"], chart: false))[0]
        XCTAssertNil(plain.chartRect)
        XCTAssertNil(StudioRenderPlan.hrDot(plain, at: 0.5))
        XCTAssertEqual(StudioRenderPlan.hrOverlayLayers([plain], at: 0.5).count, 1)
        // Every drawn layer carries the tile's id (the canvas hides the tile by it) and opacity.
        for drawn in StudioRenderPlan.hrOverlayLayers(layers, at: 0.2) {
            XCTAssertEqual(drawn.layer.overlayID, StudioRenderPlan.hrTileOverlayID)
            XCTAssertEqual(drawn.layer.kind, .hrTile)
            XCTAssertEqual(drawn.opacity, HRTile.minOpacity)
        }
    }

    // MARK: The face at a moment

    /// The face is the display segment showing at the slot fraction: the number steps where the
    /// segment starts (half open), and two moments in one segment have the same face, so the
    /// picture is drawn once per reading.
    func testTheFaceStepsWithItsSegment() throws {
        let layer = try XCTUnwrap(transitionLayers(tile(["118", "131"])).first)
        let before = StudioRenderPlan.hrTileLook(layer, at: 0.4999)
        let at = StudioRenderPlan.hrTileLook(layer, at: 0.5)
        XCTAssertEqual(before.values.map(\.value), ["118"])
        XCTAssertEqual(at.values.map(\.value), ["131"])
        XCTAssertEqual(StudioRenderPlan.hrTileLook(layer, at: 0.1), StudioRenderPlan.hrTileLook(layer, at: 0.3))
        XCTAssertNotEqual(before, at)
        // Thirty frames of a clip whose number changes once: two faces.
        let faces = Set((0 ..< 30).map { StudioRenderPlan.hrTileLook(layer, at: Double($0) / 30) })
        XCTAssertEqual(faces.count, 2)
    }

    /// A cut step (prompt 325): the new clip's number is put up `cutLeadSec` (2 ms) before the
    /// cut, and the face shows it from there, the same step the export's segments make.
    func testTheFaceTakesACutStepTwoMillisecondsEarly() throws {
        let cutAt = 0.5, lead = HROverlayValues.cutLeadSec / 10   // a 10 s slot: 2 ms is 0.0002
        let segments = [HROverlayValues.Segment(reading: reading("140"), start: 0, end: cutAt - lead),
                        HROverlayValues.Segment(reading: reading("101"), start: cutAt - lead, end: 1, atCut: true)]
        var t = tile(["x"])
        t.metrics = [ResolvedTileMetric(metricRaw: HROverlayMetric.bpm.rawValue, segments: segments)]
        let placed = PlacedClipHR(startSec: 0, durationSec: 10, samples: samples, tile: t)
        let layer = try XCTUnwrap(StudioRenderPlan.hrTileLayer(placed, canvas: canvas, totalDuration: 10))
        XCTAssertEqual(StudioRenderPlan.hrTileLook(layer, at: 4.997).values.first?.value, "140")
        XCTAssertEqual(StudioRenderPlan.hrTileLook(layer, at: 4.999).values.first?.value, "101", "1 ms before the cut")
        XCTAssertEqual(StudioRenderPlan.hrTileLook(layer, at: 5).values.first?.value, "101")
    }

    /// A gauge or a zone bar takes its reading's fraction and colour with the reading.
    func testTheFaceCarriesEachMetricsReading() throws {
        var t = tile(["150"])
        t.metrics.append(ResolvedTileMetric(metricRaw: HROverlayMetric.hrr.rawValue, segments: [
            .init(reading: HROverlayValues.Reading(text: "40", hex: "#34C759", value: "40", unit: "%", fraction: 0.4),
                  start: 0, end: 0.5),
            .init(reading: HROverlayValues.Reading(text: "80", hex: "#FF3B30", value: "80", unit: "%", fraction: 0.8),
                  start: 0.5, end: 1)]))
        let layer = try XCTUnwrap(StudioRenderPlan.hrTileLayer(
            PlacedClipHR(startSec: 0, durationSec: 2, samples: samples, tile: t), canvas: canvas, totalDuration: 2))
        let late = StudioRenderPlan.hrTileLook(layer, at: 1.5)
        XCTAssertEqual(late.values.map(\.metricRaw), [HROverlayMetric.bpm.rawValue, HROverlayMetric.hrr.rawValue])
        XCTAssertEqual(late.values[1].fraction, 0.8)
        XCTAssertEqual(late.values[1].hex, "#FF3B30")
        XCTAssertEqual(StudioRenderPlan.hrTileLook(layer, at: 0.5).values[1].fraction, 0.4)
    }

    // MARK: The dot

    func testTheDotKeysAreTheExportsAndTheDotMovesBetweenThem() throws {
        let keys = StudioRenderPlan.hrDotKeys(HRChartGeometry.displaySeries(samples), window: nil)
        XCTAssertGreaterThanOrEqual(keys.count, 2)
        XCTAssertEqual(keys.first?.keyTime, 0)
        XCTAssertEqual(keys.last?.keyTime, 1)
        for (a, b) in zip(keys, keys.dropFirst()) { XCTAssertGreaterThan(b.keyTime, a.keyTime + 1e-4 - 1e-12) }
        // Linear between two keys.
        let a = keys[3], b = keys[4]
        let mid = try XCTUnwrap(StudioRenderPlan.hrDotPoint(keys, at: (a.keyTime + b.keyTime) / 2))
        XCTAssertEqual(mid.x, (a.x + b.x) / 2, accuracy: 1e-9)
        XCTAssertEqual(mid.y, (a.y + b.y) / 2, accuracy: 1e-9)
        XCTAssertEqual(mid.bpm, (a.bpm + b.bpm) / 2, accuracy: 1e-9)
        // Held at both ends.
        XCTAssertEqual(StudioRenderPlan.hrDotPoint(keys, at: -1)?.x, keys.first?.x)
        XCTAssertEqual(StudioRenderPlan.hrDotPoint(keys, at: 2)?.x, keys.last?.x)
        XCTAssertNil(StudioRenderPlan.hrDotPoint([], at: 0.5))
    }

    func testTheDotSitsOnTheChartAndTakesTheZoneUnderIt() throws {
        let layer = try XCTUnwrap(transitionLayers(tile(["1"])).first)
        let chart = try XCTUnwrap(layer.chartRect).offsetBy(dx: layer.rect.minX, dy: layer.rect.minY)
        let start = try XCTUnwrap(StudioRenderPlan.hrDot(layer, at: 0))
        let end = try XCTUnwrap(StudioRenderPlan.hrDot(layer, at: 1))
        XCTAssertEqual(start.center.x, chart.minX, accuracy: 1e-6, "the dot starts at the chart's left edge")
        XCTAssertEqual(end.center.x, chart.maxX, accuracy: 1e-6, "and ends at its right edge")
        for t in stride(from: 0.0, through: 1.0, by: 0.1) {
            let dot = try XCTUnwrap(StudioRenderPlan.hrDot(layer, at: t))
            XCTAssertTrue(chart.insetBy(dx: -0.01, dy: -0.01).contains(dot.center), "t \(t)")
            let point = try XCTUnwrap(StudioRenderPlan.hrDotPoint(layer.dotKeys, at: t))
            XCTAssertEqual(dot.look.hex, HeartRateZone.forBpm(point.bpm, maxHR: 190).colorHex)
            XCTAssertTrue(dot.look.sparkline)
        }
        // The dot is drawn on top of the tile's face, at the tile's opacity.
        let drawn = StudioRenderPlan.hrOverlayLayers([layer], at: 0.5)
        XCTAssertEqual(drawn.count, 2)
        guard case .hrTile = drawn[0].layer.look, case .hrDot = drawn[1].layer.look else {
            return XCTFail("face, then dot")
        }
    }

    // MARK: The feed

    /// The compositor's feed: the tiles on top of the text, hidden by the canvas with the tile's
    /// id, and changed in place when the heart-rate content changes.
    func testTheFeedDrawsTheTileOnTopAndTheCanvasCanHideIt() throws {
        let a = UUID()
        let slots = [StudioRenderPlan.HRSlot(clipID: a, startSec: 0, durationSec: 1, ownedStartSec: 0, ownedEndSec: 1)]
        let text = OverlayItem(kind: .text, content: "REP PR", startSec: 0, endSec: 1)
        let feed = StudioOverlayFeed(overlays: [text], canvas: canvas, totalDuration: 1, isLive: true, hrSlots: slots,
                                     heartRate: .init(clipHRByID: [a: StudioClipHRContent(samples: samples, tile: tile(["1"]))]))
        XCTAssertFalse(feed.isEmpty)
        XCTAssertEqual(feed.hrLayers.count, 1)
        let drawn = feed.visible(at: 0.5)
        XCTAssertEqual(drawn.map(\.layer.kind), [.text, .hrTile, .hrTile])
        let generation = feed.generation
        feed.setHidden([StudioRenderPlan.hrTileOverlayID])
        XCTAssertEqual(feed.visible(at: 0.5).map(\.layer.kind), [.text])
        feed.setHidden([])
        // A new tile: the feed changes (one generation), the slots stay.
        XCTAssertTrue(feed.update(heartRate: .init(clipHRByID: [a: StudioClipHRContent(samples: samples, tile: tile(["2"]))])))
        XCTAssertFalse(feed.update(heartRate: .init(clipHRByID: [a: StudioClipHRContent(samples: samples, tile: tile(["2"]))])),
                       "the same content changes nothing")
        XCTAssertEqual(feed.generation, generation + 3)
        guard case .hrTile(let look) = feed.visible(at: 0.5)[1].layer.look else { return XCTFail() }
        XCTAssertEqual(look.values.first?.value, "2")
        // No heart rate at all: nothing drawn for it.
        XCTAssertTrue(feed.update(heartRate: .init()))
        XCTAssertEqual(feed.visible(at: 0.5).map(\.layer.kind), [.text])
        // An export feed with only a tile is not empty.
        let only = StudioOverlayFeed(overlays: [], canvas: canvas, totalDuration: 1, isLive: false, hrSlots: slots,
                                     heartRate: .init(clipHRByID: [a: StudioClipHRContent(samples: samples, tile: tile(["1"]))]))
        XCTAssertFalse(only.isEmpty)
        XCTAssertEqual(only.placedHR.count, 1)
    }
}
