import XCTest
import AVFoundation
import QuartzCore
import HighlightEngine
@testable import Snappet

/// In an exported reel the scorebug changes AT a cut between two clips (prompt 325).
///
/// On the phone (prompt 319, Found 6) the session reel of "Reel Efforts" put the +60 s clip
/// (90 → 110 bpm) at 0–40.5 s and the +200 s clip (160 → 180) at 40.5–80 s. Both are clips of one
/// session, so they are one run of the scorebug. The burned number is a step function: 60 readings
/// over the run, each held until the next one (`HROverlayValues.segments`), 1.36 s apart over 80 s.
/// The cut fell between two of them (39.32 s and 40.68 s), so the file read 109 at 40.5 s, where
/// the reading is 160. The preview reads every frame and was right; the chart's dot is keyed from
/// the series itself and was right.
///
/// Covered here:
/// - the plan of the burned number (the segments the export gates its text layers with) at the
///   cut of that reel: one frame before, at, and just after;
/// - the preview reads the same number at those moments;
/// - inside a clip the steps are what they were;
/// - the opacity gates are half open, so at a boundary one reading is drawn, not both;
/// - the gauge snaps at a cut;
/// - a real export on the simulator, through the Core Animation tool: the zone bar's lit cell
///   (a filled layer, which the simulator draws; it does not draw the digits) at the frame
///   before the cut, at it and after it;
/// - the Studio's tiles at a transition: one tile is shown at the handover.
final class ReelNumberAtCutTests: StudioFixtureTestCase {

    override class var sources: [StudioGoldenSource] { [.large] }

    /// The device seed's ramp (`StudioDevicePhotosSeed`): 60 + seconds / 2.
    private static let ramp: [HRPoint] = stride(from: 0.0, through: 300, by: 1).map { HRPoint(t: $0, bpm: 60 + $0 / 2) }

    /// A one-session reel of clips at +60 s and +200 s, `first` and `second` seconds long, end to end.
    private func reel(first: Double, second: Double, tile: HRTile? = nil)
        -> (plan: ReelPlan, placed: [PlacedClipHR], track: ReelHeartRate.Track) {
        let media = [MediaItem(id: "EASY", kind: .video, startOffset: 60, duration: first),
                     MediaItem(id: "HARD", kind: .video, startOffset: 200, duration: second)]
        let workout = Workout(activity: .strength, duration: 300,
                              hr: Self.ramp.map { HRSample(t: $0.t, bpm: $0.bpm) }, restBpm: 60, maxBpm: 190,
                              media: media)
        let plan = ClipHRCrossSurfaceTests.fullLengthPlan(media)
        let placements = ClipHRCrossSurfaceTests.placements(plan)
        let input = ReelHeartRate.Input.oneSession(workout)
        let placed = ReelExporter.placedScorebugs(plan: plan, placements: placements,
                                                  totalDuration: first + second,
                                                  overlay: ReelExporter.HROverlay(heartRate: input, tile: tile))
        let track = ReelHeartRate.track(plan: plan, placements: placements, totalDuration: first + second, input: input)
        return (plan, placed, track)
    }

    /// The burned live number at `time` seconds of the reel.
    private func burned(_ placed: PlacedClipHR, at time: Double) throws -> String {
        let segments = try XCTUnwrap(placed.tile?.metrics.first { $0.metric == .bpm }?.segments)
        let f = (time - placed.startSec) / placed.durationSec
        return try XCTUnwrap(HROverlayValues.segment(in: segments, atFraction: f), "a segment at \(time) s").reading.value
    }

    private let bpm: HROverlayElement = {
        var el = HROverlayElement(metric: .bpm)
        el.live = true; el.animated = true
        return el
    }()

    // MARK: The plan

    /// The reel of the phone: the cut at 40.5 s.
    func testTheBurnedNumberChangesAtTheCut() throws {
        let (plan, placed, track) = reel(first: 40.5, second: 39.5)
        XCTAssertEqual(plan.totalDuration, 80, accuracy: 1e-6)
        XCTAssertEqual(placed.count, 1, "one session: one run, one scorebug")
        let run = try XCTUnwrap(track.runs.first)
        XCTAssertEqual(run.values.cutFractions.count, 1)
        XCTAssertEqual(run.values.cutFractions[0] * run.duration, 40.5, accuracy: 1e-6)
        // The hard clip's chart starts on its first frame (`ClipHR.renditionChartSamples` puts a
        // point at the footage's start; `ReelHeartRate` moves it 1 ms after the cut): the number
        // read from there is that clip's first reading, and the preview's dot, which is drawn at
        // the same fraction, moves at most 3 ms early and is never held.
        let firstAfter = try XCTUnwrap(run.values.chartSamples.first { $0.t > 40.5 + 1e-9 })
        XCTAssertLessThanOrEqual(firstAfter.t - 40.5, 0.0011)
        XCTAssertEqual(firstAfter.bpm, 160, accuracy: 0.5, "the hard clip's first reading (160.25 on the smoothed display series)")

        let frame = 1.0 / 30
        let before = try burned(placed[0], at: 40.5 - frame)
        let atCut = try burned(placed[0], at: 40.5)
        let after = try burned(placed[0], at: 40.5 + 0.01)
        print("ReelNumberAtCutTests burned: \(before) one frame before the cut, \(atCut) at it, \(after) after it")
        // The step before the cut is up to 1.36 s old: a reading of the easy clip, 109–110.
        XCTAssertTrue((105 ... 111).contains(Int(before) ?? 0), "the easy clip's number before the cut: \(before)")
        XCTAssertEqual(atCut, "160", "the hard clip's first reading on its first frame (was 110)")
        XCTAssertEqual(after, "160")
        // The step at the cut starts a hair before it, never more than the lead.
        let segments = try XCTUnwrap(placed[0].tile?.metrics.first { $0.metric == .bpm }?.segments)
        let cutSegment = try XCTUnwrap(segments.first { $0.atCut })
        XCTAssertEqual(cutSegment.start * 80, 40.5 - HROverlayValues.cutLeadSec, accuracy: 1e-6)
        XCTAssertEqual(cutSegment.reading.value, "160")
    }

    /// What the export burned before the fix: the same run's values without the cut. Keeps the
    /// cause on record: the cut is between two of the 60 steps.
    func testWithoutTheCutTheNumberHeldTheClipBefore() throws {
        let run = try XCTUnwrap(reel(first: 40.5, second: 39.5).track.runs.first)
        let old = HROverlayValues(samples: run.samples, durationSec: run.duration, maxHR: 190, restHR: 60,
                                  chartSamples: run.values.chartSamples)
        let segments = old.segments(for: bpm)
        let at = try XCTUnwrap(HROverlayValues.segment(in: segments, atFraction: 40.5 / 80)).reading.value
        XCTAssertEqual(at, "110", "the step from 39.32 s held over the cut")
        let late = try XCTUnwrap(segments.first { $0.reading.value == "160" })
        XCTAssertEqual(late.start * 80, 30.0 / 59 * 80, accuracy: 1e-6, "160 from the next step, 40.68 s")
    }

    /// The preview reads the number the export burns at the cut, and the one before it.
    func testThePreviewReadsTheSameNumberAtTheCut() throws {
        let (_, placed, track) = reel(first: 40.5, second: 39.5)
        func preview(_ time: Double) throws -> String {
            let at = try XCTUnwrap(track.run(at: time))
            let f = at.run.values.readingFraction(atVideoFraction: at.fraction)
            return try XCTUnwrap(at.run.values.reading(for: bpm, atFraction: f)).value
        }
        XCTAssertEqual(try preview(40.5), "160", "the preview on the hard clip's first frame (was 110: its last reading)")
        XCTAssertEqual(try preview(40.5), try burned(placed[0], at: 40.5))
        XCTAssertEqual(try preview(40.51), "160")
        XCTAssertEqual(try preview(40.5 - 1.0 / 30), "110", "the easy clip's last frame")
        // A grid step of the export reads what the preview reads there.
        for i in [0, 10, 29, 31, 45, 59] {
            let time = Double(i) / 59 * 80
            XCTAssertEqual(try burned(placed[0], at: min(80, time + 1e-6)), try preview(time), "step \(i)")
        }
    }

    /// Inside each clip the steps are the ones the export burned before: only the stretch from the
    /// cut to the next step changed.
    func testInsideAClipTheStepsAreUnchanged() throws {
        let run = try XCTUnwrap(reel(first: 40.5, second: 39.5).track.runs.first)
        let old = HROverlayValues(samples: run.samples, durationSec: run.duration, maxHR: 190, restHR: 60,
                                  chartSamples: run.values.chartSamples).segments(for: bpm)
        let new = run.values.segments(for: bpm)
        for t in stride(from: 0.0, through: 80, by: 0.25) where !(40.4 ... 40.7).contains(t) {
            let f = t / 80
            XCTAssertEqual(HROverlayValues.segment(in: new, atFraction: f)?.reading,
                           HROverlayValues.segment(in: old, atFraction: f)?.reading, "at \(t) s")
        }
    }

    /// A reel whose cut sits right on a step still changes at the cut, once.
    func testACutOnAStepChangesOnce() throws {
        // 59 s of reel: a step every second, the cut at 30 s on step 30.
        let (_, placed, _) = reel(first: 30, second: 29)
        XCTAssertEqual(try burned(placed[0], at: 30), "160")
        // Step 29 (29 s): 104.5 bpm.
        XCTAssertTrue(["104", "105"].contains(try burned(placed[0], at: 30 - 1.0 / 30)))
        let segments = try XCTUnwrap(placed[0].tile?.metrics.first { $0.metric == .bpm }?.segments)
        XCTAssertEqual(segments.filter { $0.reading.value == "160" }.count, 1)
        for (a, b) in zip(segments, segments.dropFirst()) { XCTAssertLessThan(a.start, b.start) }
    }

    /// Clips of different sessions are separate runs (prompt 309): each scorebug is shown over its
    /// own run only, and nothing changes there.
    func testOneClipHasNoCut() throws {
        let values = HROverlayValues(samples: Self.ramp, durationSec: 300, maxHR: 190, restHR: 60)
        XCTAssertTrue(values.cutFractions.isEmpty)
        XCTAssertEqual(values.readingFraction(atVideoFraction: 0.4), 0.4)
    }

    // MARK: The gates

    private func opacity(_ plan: (values: [Float], keyTimes: [Double]), at f: Double) -> Float {
        let (v, k) = plan
        if f <= k[0] { return v[0] }
        for i in 1 ..< k.count where f <= k[i] {
            let p = (f - k[i - 1]) / (k[i] - k[i - 1])
            return v[i - 1] + (v[i] - v[i - 1]) * Float(p)
        }
        return v[v.count - 1]
    }

    /// Two neighbouring readings: at the boundary the new one is drawn and the old one is not.
    func testAtABoundaryOneReadingIsDrawn() {
        let total = 80.0
        let old = StudioOverlays.gateKeyframes(start: 0.25, end: 0.5, totalDuration: total)
        let new = StudioOverlays.gateKeyframes(start: 0.5, end: 0.75, totalDuration: total)
        XCTAssertEqual(opacity(old, at: 0.5), 0, "the old reading is gone at its end (it was still fully drawn)")
        XCTAssertEqual(opacity(new, at: 0.5), 1)
        let frame = (1.0 / 30) / total
        XCTAssertEqual(opacity(old, at: 0.5 - frame), 1, "the frame before the boundary")
        XCTAssertEqual(opacity(new, at: 0.5 - frame), 0)
        for plan in [old, new] {
            for (a, b) in zip(plan.keyTimes, plan.keyTimes.dropFirst()) { XCTAssertLessThan(a, b) }
            XCTAssertEqual(plan.keyTimes.first, 0); XCTAssertEqual(plan.keyTimes.last, 1)
            XCTAssertEqual(plan.values.count, plan.keyTimes.count)
        }
        // A window to the end of the timeline stays shown to the end; one from the start is shown at 0.
        let last = StudioOverlays.gateKeyframes(start: 0.5, end: 1, totalDuration: total)
        XCTAssertEqual(opacity(last, at: 1), 1)
        let first = StudioOverlays.gateKeyframes(start: 0, end: 0.5, totalDuration: total, level: 0.8)
        XCTAssertEqual(opacity(first, at: 0), 0.8)
        XCTAssertEqual(opacity(first, at: 0.5), 0)
    }

    /// The Studio's tiles at a transition (prompt 303): each is shown over the stretch its clip
    /// owns, so at the handover, the transition's midpoint, one tile is drawn.
    func testAtATransitionOneStudioTileIsDrawn() {
        let total = 19.5
        // Clip one 0–10 s, clip two 9.5–19.5 s, a 0.5 s transition: the handover at 9.75 s.
        let one = StudioOverlays.tileGate(slotStartSec: 0, slotDurationSec: 10, visibleStartSec: nil, visibleEndSec: 9.75)
        let two = StudioOverlays.tileGate(slotStartSec: 9.5, slotDurationSec: 10, visibleStartSec: 9.75, visibleEndSec: nil)
        let a = StudioOverlays.gateKeyframes(start: one.start / total, end: one.end / total, totalDuration: total)
        let b = StudioOverlays.gateKeyframes(start: two.start / total, end: two.end / total, totalDuration: total)
        let handover = 9.75 / total, frame = (1.0 / 30) / total
        XCTAssertEqual(opacity(a, at: handover) + opacity(b, at: handover), 1, "one tile at the handover")
        XCTAssertEqual(opacity(b, at: handover), 1)
        XCTAssertEqual(opacity(a, at: handover - frame), 1)
        XCTAssertEqual(opacity(b, at: handover - frame), 0)
    }

    /// The gauge's arc snaps to the new clip's reading at a cut instead of gliding into it.
    func testTheGaugeSnapsAtACut() throws {
        let easy = HROverlayValues.Reading(text: "20%", hex: "#007AFF", value: "20", unit: "%", fraction: 0.2)
        let hard = HROverlayValues.Reading(text: "80%", hex: "#FF9500", value: "80", unit: "%", fraction: 0.8)
        let segs = [HROverlayValues.Segment(reading: easy, start: 0, end: 0.5),
                    HROverlayValues.Segment(reading: hard, start: 0.5, end: 1, atCut: true)]
        let keys = StudioOverlays.gaugeKeyframes(segs, slotStartSec: 0, slotDur: 80, total: 80)
        func arc(_ f: Double) -> Double {
            guard let i = keys.firstIndex(where: { $0.t >= f }) else { return keys.last!.fraction }
            guard i > 0 else { return keys[0].fraction }
            let a = keys[i - 1], b = keys[i]
            return a.fraction + (b.fraction - a.fraction) * (f - a.t) / (b.t - a.t)
        }
        XCTAssertEqual(arc(0.4), 0.2, accuracy: 1e-6, "the easy clip's arc up to the cut (it glided towards 0.8)")
        XCTAssertEqual(arc(0.5), 0.8, accuracy: 1e-6)
        XCTAssertEqual(arc(0.9), 0.8, accuracy: 1e-6)
        XCTAssertEqual(keys.first?.t, 0); XCTAssertEqual(keys.last?.t, 1)
        // Without a cut the arc glides as it always did.
        var glide = segs; glide[1].atCut = false
        let old = StudioOverlays.gaugeKeyframes(glide, slotStartSec: 0, slotDur: 80, total: 80)
        XCTAssertEqual(old.map(\.t), [0, 1])
    }

    // MARK: Through the export

    /// A real export on the simulator through the Core Animation tool, the way `ReelExporter`
    /// burns the scorebug on the phone: a 5 s reel of two clips of one session, cut at 2.5 s
    /// (frame 75), the Broadcast scorebug with its zone bar. The easy clip (90 bpm) is zone 1,
    /// the hard one (160) zone 4. The lit cell is read from the file's frames. Before the fix the
    /// cut was between two steps (2.458 s and 2.542 s): frames 75 and 76 still lit zone 1.
    func testTheExportedZoneBarChangesAtTheCut() async throws {
        var tile = HRTile.make(template: .scorebug)
        tile.showChart = false
        tile.entries = tile.entries.map { entry in
            var entry = entry
            entry.on = [.bpm, .zone].contains(entry.metric)
            if entry.on { entry.live = true; entry.animated = true }
            return entry
        }
        let (_, placed, _) = reel(first: 2.5, second: 2.5, tile: tile)
        XCTAssertEqual(placed.count, 1)
        let resolved = try XCTUnwrap(placed[0].tile)
        XCTAssertEqual(resolved.template, .scorebug)
        XCTAssertNotNil(resolved.metrics.first { $0.metric == .zone })

        // The test clip is 5 s long: the reel's composition.
        var scene = StudioGoldenScene(id: "reel-cut", title: "Reel cut", clips: [StudioGoldenScene.clip(.large, 0)])
        let frames = [72, 74, 75, 76, 78]
        scene.frames = frames
        let composer = StudioComposer()
        let (composition, videoComposition, audioMix) = try await StudioGoldenRenderer.assemble(
            scene, fixture: try fixture(), composer: composer, forPlayback: false)
        let mvc = try XCTUnwrap(videoComposition as? AVMutableVideoComposition)
        let canvas = mvc.renderSize
        XCTAssertEqual(composition.duration.seconds, 5, accuracy: 0.01)
        // A Studio instruction asks for no post-processing since prompt 311 (the compositor draws
        // the Studio's tile); the reel's Core Animation tool needs it, as `ReelExporter`'s own
        // instructions have it.
        mvc.instructions = mvc.instructions.map {
            ($0 as? StudioCompositionInstruction)?.copied(postProcessing: true) ?? $0
        }
        mvc.animationTool = try XCTUnwrap(StudioOverlays.makeAnimationTool(
            overlays: [], canvas: canvas, totalDuration: composition.duration.seconds, clipHR: placed))
        let images = try await StudioGoldenRenderer.frames(frames, composition: composition, videoComposition: mvc,
                                                           audioMix: audioMix, path: .export, composer: composer)

        // Where the zone bar's cells are on the canvas (top-left), from the layout the export ran.
        let w = canvas.width * resolved.width, h = canvas.height * resolved.height
        let origin = CGPoint(x: resolved.centerX * canvas.width - w / 2, y: resolved.centerY * canvas.height - h / 2)
        let layout = HRTileLayout.layout(template: resolved.template, enabledMetrics: resolved.enabledMetrics,
                                         tileRect: CGRect(x: 0, y: 0, width: w, height: h), hasChart: false)
        let bar = try XCTUnwrap(layout.slots.first { $0.role == .zoneBar }).frame
        let cellW = (bar.width - 3 * 4) / 5
        func cell(_ k: Int) -> CGRect {
            CGRect(x: origin.x + bar.minX + CGFloat(k) * (cellW + 3), y: origin.y + bar.minY, width: cellW, height: bar.height)
        }
        func lit(_ image: StudioGoldenImage) -> Int {
            // The cell whose middle is nearest its own zone's colour at full strength (the others
            // are that colour at 22 % over the panel).
            (0 ..< 5).min { distance(image, cell($0), zone: $0 + 1) < distance(image, cell($1), zone: $1 + 1) }! + 1
        }
        let zones = images.map(lit)
        print("ReelNumberAtCutTests lit zone by frame: \(Dictionary(uniqueKeysWithValues: zip(frames, zones)))")
        let easy = HeartRateZone.forBpm(91, maxHR: 190).rawValue, hard = HeartRateZone.forBpm(161, maxHR: 190).rawValue
        XCTAssertEqual([easy, hard], [1, 4])
        XCTAssertEqual(zones, [easy, easy, hard, hard, hard], "frames \(frames): the cut is at frame 75")
        if zones != [easy, easy, hard, hard, hard] {
            for (i, image) in images.enumerated() { attach(image, "reel-cut-f\(frames[i])") }
        }
    }

    private func distance(_ image: StudioGoldenImage, _ rect: CGRect, zone: Int) -> Double {
        let hex = (HeartRateZone(rawValue: zone) ?? .none).colorHex.dropFirst()
        let value = Int(hex, radix: 16) ?? 0
        let want = [Double((value >> 16) & 0xFF), Double((value >> 8) & 0xFF), Double(value & 0xFF)]
        let inner = rect.insetBy(dx: rect.width * 0.3, dy: rect.height * 0.3)
        var sum = [0.0, 0.0, 0.0], n = 0.0
        for y in Int(inner.minY) ..< Int(inner.maxY) where y >= 0 && y < image.height {
            for x in Int(inner.minX) ..< Int(inner.maxX) where x >= 0 && x < image.width {
                let i = (y * image.width + x) * 4
                for c in 0 ..< 3 { sum[c] += Double(image.rgba[i + c]) }
                n += 1
            }
        }
        guard n > 0 else { return .infinity }
        return (0 ..< 3).map { abs(sum[$0] / n - want[$0]) }.reduce(0, +)
    }
}
