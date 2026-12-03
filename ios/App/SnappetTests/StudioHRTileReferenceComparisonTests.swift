import XCTest
@testable import Snappet

/// The compositor's heart-rate tile against the phone's overlay reference (prompt 311). The
/// reference's six heart-rate frames (`GoldenFrames/OverlayReference`, `ref-hr-tile` and
/// `ref-hr-tile-transition`, captured on an iPhone 13 Pro Max in prompt 319's fifth pass) were
/// drawn by the compositor on the phone (the fourth pass's, which this test was written against,
/// by the Core Animation tool); the same scenes are rendered here through the compositor on
/// the simulator, on the export and the preview, and compared **element by element**, loosely, as
/// prompt 310 compared text (`StudioOverlayElementCompare`):
///
/// - **card**: every pixel the tile changes against the fixture picture (the glass darkens all of
///   them): where the card is, its size, its colour;
/// - **number**: the near-white pixels in the hero's slot (the glyphs of "152"; the glass keeps the
///   white block under it below the cut);
/// - **curve**: the strongly coloured pixels in the chart's strip (the zone-banded line);
/// - **dot**: the white disc of the chart's playhead dot in the chart's strip.
///
/// The video under the tile is not compared here: `StudioHRTileCompositorTests` checks the base.
final class StudioHRTileReferenceComparisonTests: StudioFixtureTestCase {

    override class var sources: [StudioGoldenSource] { [.overlayBase] }

    private static let canvas = CGSize(width: 540, height: 960)
    private static let referenceIDs = ["ref-hr-tile", "ref-hr-tile-transition"]

    /// The tolerances, and why (measured numbers in prompt 311's "Comparison" section).
    static let tolerance = StudioOverlayElementCompare.Tolerance(
        presentCount: 150, countShare: 0.35, centroid: 2.0, boundsSize: 8.0, angle: 6.0, brightness: 16, hue: 12)
    /// The curve is a line 2.6 px thick: which of its pixels pass the saturation cut depends on the
    /// encoder's 4:2:0 colour (the preview's is greener than any export's), so its centre moves
    /// along the line by up to 5.4 px and its colour balance by up to 29 levels. Its position
    /// across the line and its presence are what it checks.
    static let curveTolerance = StudioOverlayElementCompare.Tolerance(
        presentCount: 150, countShare: 0.35, centroid: 8.0, boundsSize: 8.0, angle: 6.0, brightness: 25, hue: 40)
    /// The dot's white disc is 5–24 pixels: present from 4, its centre within 3 px.
    static let dotTolerance = StudioOverlayElementCompare.Tolerance(
        presentCount: 4, countShare: 0.9, centroid: 3.0, boundsSize: 4.0, angle: 180, brightness: 30, hue: 30)

    private let compare = StudioOverlayElementCompare()

    private func scene(ref id: String) throws -> StudioGoldenScene {
        try XCTUnwrap(StudioOverlayReference.scenes.first { $0.id == id })
    }

    private func reference(_ name: String) throws -> StudioGoldenImage {
        let url = StudioOverlayReferenceCaptureTests.committedDirectory.appendingPathComponent(name)
        return try XCTUnwrap(StudioGoldenRenderer.image(pngData: Data(contentsOf: url)), name)
    }

    private func render(_ scene: StudioGoldenScene, _ path: StudioSelfCheck.RenderPath = .export) async throws
        -> [StudioGoldenImage] {
        try await StudioGoldenRenderer.frames(of: scene, fixture: try fixture(), path: path)
    }

    /// The tile's box and its hero's and chart's boxes on the reference canvas, from the layout.
    private struct Regions { let card: CGRect; let number: CGRect; let chart: CGRect }

    private func regions(_ tile: ResolvedHRTile = StudioOverlayReference.tile) throws -> Regions {
        let w = Self.canvas.width * tile.width, h = Self.canvas.height * tile.height
        let box = CGRect(x: tile.centerX * Self.canvas.width - w / 2, y: tile.centerY * Self.canvas.height - h / 2,
                         width: w, height: h)
        let layout = HRTileLayout.layout(template: tile.template, enabledMetrics: tile.enabledMetrics,
                                         tileRect: CGRect(origin: .zero, size: box.size), hasChart: tile.showChart)
        let hero = try XCTUnwrap(layout.slots.first { $0.role == .hero }).frame
        let chart = try XCTUnwrap(layout.chartRect)
        return Regions(card: box.insetBy(dx: -24, dy: -24),
                       number: hero.offsetBy(dx: box.minX, dy: box.minY).insetBy(dx: -12, dy: -12),
                       chart: chart.offsetBy(dx: box.minX, dy: box.minY).insetBy(dx: -8, dy: -8))
    }

    private typealias Measures = (card: StudioOverlayElementCompare.Measure, number: StudioOverlayElementCompare.Measure,
                                  curve: StudioOverlayElementCompare.Measure, dot: StudioOverlayElementCompare.Measure)

    private func measures(_ image: StudioGoldenImage, frame: Int, regions r: Regions) -> Measures {
        let pattern = StudioGoldenPattern.frame(.overlayBase, index: frame)
        let edges = compare.edges(of: pattern)
        let px = image.rgba
        func channels(_ i: Int) -> (Int, Int, Int) { (Int(px[i]), Int(px[i + 1]), Int(px[i + 2])) }
        let card = compare.measure(image, pattern: pattern, edges: edges, region: r.card)
        let number = compare.measure(image, region: r.number) { _, i in
            let (a, b, c) = channels(i); return min(a, b, c) > 200
        }
        let curve = compare.measure(image, region: r.chart) { _, i in
            let (a, b, c) = channels(i); return max(a, b, c) - min(a, b, c) > 130
        }
        let dot = compare.measure(image, region: r.chart) { _, i in
            let (a, b, c) = channels(i); return min(a, b, c) > 215
        }
        return (card, number, curve, dot)
    }

    private func differences(_ name: String, _ a: Measures, _ r: Measures) -> [String] {
        StudioOverlayElementCompare.differences("\(name) card", actual: a.card, reference: r.card, tolerance: Self.tolerance)
            + StudioOverlayElementCompare.differences("\(name) number", actual: a.number, reference: r.number,
                                                      tolerance: Self.tolerance)
            + StudioOverlayElementCompare.differences("\(name) curve", actual: a.curve, reference: r.curve,
                                                      tolerance: Self.curveTolerance)
            + StudioOverlayElementCompare.differences("\(name) dot", actual: a.dot, reference: r.dot,
                                                      tolerance: Self.dotTolerance)
    }

    /// Every difference between `images` (the scene's frames, rendered) and the reference's frames
    /// `referenceFrames` (the scene's own by default).
    private func differences(_ scene: StudioGoldenScene, _ images: [StudioGoldenImage], label: String,
                             referenceFrames: [Int]? = nil, regions r: Regions? = nil) throws -> [String] {
        let r = try r ?? regions()
        var out: [String] = []
        for (frame, (image, refFrame)) in zip(scene.frames, zip(images, referenceFrames ?? scene.frames)) {
            let reference = try reference(scene.fileName(frame: refFrame))
            XCTAssertEqual(image.width, reference.width)
            XCTAssertEqual(image.height, reference.height)
            let a = measures(image, frame: frame, regions: r)
            let b = measures(reference, frame: refFrame, regions: r)
            print("StudioHRTileReferenceComparisonTests: \(label) \(scene.id) f\(frame)\n"
                  + "    card    compositor: \(a.card)\n            reference:  \(b.card)\n"
                  + "    number  compositor: \(a.number)\n            reference:  \(b.number)\n"
                  + "    curve   compositor: \(a.curve)\n            reference:  \(b.curve)\n"
                  + "    dot     compositor: \(a.dot)\n            reference:  \(b.dot)")
            out += differences("\(scene.id) f\(String(format: "%03d", frame))", a, b)
        }
        return out
    }

    // MARK: The comparison

    /// The compositor's tile is the phone's export's: the card, the number, the curve and the dot
    /// in the same place, at the same size and colour, within the tolerances, on the export and
    /// the preview. On the transition's frame 21 (the handover) one tile, as in the reference.
    func testTheCompositorDrawsTheTileThePhonesExportDrew() async throws {
        XCTAssertTrue(StudioOverlayReference.knownWrongFrames.isEmpty, "no heart-rate frame is known to be wrong")
        for path in StudioSelfCheck.RenderPath.allCases {
            for id in Self.referenceIDs {
                let scene = try scene(ref: id)
                let found = try differences(scene, try await render(scene, path), label: path.rawValue)
                XCTAssertTrue(found.isEmpty, "\(path.rawValue): " + found.joined(separator: "\n"))
            }
        }
    }

    // MARK: The comparison catches the mistakes it is for

    func testATileFourPixelsOffIsCaught() async throws {
        var scene = try scene(ref: "ref-hr-tile")
        scene.heartRateTile?.centerX += 4 / 540
        let found = try differences(scene, try await render(scene), label: "mutant(4 px right)")
        print("StudioHRTileReferenceComparisonTests: 4 px right → \(found)")
        XCTAssertTrue(found.contains { $0.contains("card: centre") }, "\(found)")
    }

    func testAMissingChartIsCaught() async throws {
        var scene = try scene(ref: "ref-hr-tile")
        scene.heartRateTile?.showChart = false
        let found = try differences(scene, try await render(scene), label: "mutant(no chart)")
        print("StudioHRTileReferenceComparisonTests: no chart → \(found)")
        XCTAssertTrue(found.contains { $0.contains("curve: missing here") }, "\(found)")
    }

    func testAWrongNumberIsCaught() async throws {
        var scene = try scene(ref: "ref-hr-tile")
        let wide = HROverlayValues.Reading(text: "88", hex: "#FF9500", value: "88", unit: "BPM")
        scene.heartRateTile?.metrics[0].segments[0].reading = wide
        let found = try differences(scene, try await render(scene), label: "mutant(88 for 152)")
        print("StudioHRTileReferenceComparisonTests: 88 for 152 → \(found)")
        XCTAssertTrue(found.contains { $0.contains("number") }, "\(found)")
    }

    /// The dot of the wrong moment: frame 27's tile against the reference's frame 3.
    func testADotFromTheWrongMomentIsCaught() async throws {
        var scene = try scene(ref: "ref-hr-tile")
        scene.frames = [27]
        let found = try differences(scene, try await render(scene), label: "mutant(dot at 0.9 s for 0.1 s)",
                                    referenceFrames: [3])
        print("StudioHRTileReferenceComparisonTests: wrong moment → \(found)")
        XCTAssertTrue(found.contains { $0.contains("dot: centre") }, "\(found)")
    }
}
