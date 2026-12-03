import XCTest
@testable import Snappet

/// The compositor's text, stickers and climb tags against the phone's overlay reference
/// (prompt 310). The reference (`GoldenFrames/OverlayReference`, prompts 307 / 319) is what the
/// compositor drew on an iPhone 13 Pro Max (captured in prompt 319's fourth pass; the earlier
/// reference was the Core Animation tool's, and the compositor matched it element by element
/// before it was replaced); the same scenes are rendered here through
/// the compositor on the simulator, on the export and on the preview, and compared **element by
/// element** with `StudioOverlayElementCompare` (present or not, centre, size, turn, colour). The
/// heart-rate scenes are prompt 311's.
///
/// The climb tag is rendered with its raw text, as the capture did (`composesClimbTags: false`):
/// the capture passed the tag's text without the "Attempt 2" line the editor adds, so the
/// reference has one line. The two-line tag is a golden scene (`climb-tags`).
final class StudioOverlayReferenceComparisonTests: StudioFixtureTestCase {

    override class var sources: [StudioGoldenSource] { [.overlayBase] }

    private static let canvas = CGSize(width: 540, height: 960)
    private static let referenceIDs = ["ref-text", "ref-sticker", "ref-climb-tag"]

    /// The tolerances, and why (measured numbers in prompt 310's "Comparison" section).
    static let tolerance = StudioOverlayElementCompare.Tolerance(
        presentCount: 150, countShare: 0.35, centroid: 2.0, boundsSize: 8.0, angle: 4.0, brightness: 16, hue: 10)

    private let compare = StudioOverlayElementCompare()

    private func scene(ref id: String) throws -> StudioGoldenScene {
        try XCTUnwrap(StudioOverlayReference.scenes.first { $0.id == id })
    }

    /// The reference's frame, from the committed capture.
    private func reference(_ name: String) throws -> StudioGoldenImage {
        let url = StudioOverlayReferenceCaptureTests.committedDirectory.appendingPathComponent(name)
        return try XCTUnwrap(StudioGoldenRenderer.image(pngData: Data(contentsOf: url)), name)
    }

    /// Each overlay of `scene` as an element: its region is a square around its centre, big
    /// enough for its picture at any turn plus a margin, laid out by the plan on the reference's
    /// canvas. The regions come from the scene as written, so a mutated render is measured where
    /// the right one should be.
    private func elements(_ scene: StudioGoldenScene) -> [StudioOverlayElementCompare.Element] {
        StudioRenderPlan.overlayLayers(scene.renderedOverlays(false), canvas: Self.canvas,
                                       totalDuration: scene.durationSec).map { layer in
            let size = StudioOverlayRaster.picture(for: layer.look)?.size ?? CGSize(width: 100, height: 100)
            let half = hypot(size.width, size.height) / 2 + 16
            let name = scene.overlays.first { $0.id == layer.overlayID }?.content ?? "?"
            return .init(name: name, region: CGRect(x: layer.center.x - half, y: layer.center.y - half,
                                                    width: 2 * half, height: 2 * half))
        }
    }

    /// Every difference between `images` (the scene's frames, rendered) and the reference.
    private func differences(_ scene: StudioGoldenScene, _ images: [StudioGoldenImage], label: String,
                             elementsOf original: StudioGoldenScene? = nil) throws -> [String] {
        var out: [String] = []
        let elements = elements(original ?? scene)
        for (frame, image) in zip(scene.frames, images) {
            let reference = try reference(scene.fileName(frame: frame))
            XCTAssertEqual(image.width, reference.width)
            XCTAssertEqual(image.height, reference.height)
            let pattern = StudioGoldenPattern.frame(.overlayBase, index: frame)
            let edges = compare.edges(of: pattern)
            for element in elements {
                let a = compare.measure(image, pattern: pattern, edges: edges, region: element.region)
                let r = compare.measure(reference, pattern: pattern, edges: edges, region: element.region)
                print("StudioOverlayReferenceComparisonTests: \(label) \(scene.id) f\(frame) \(element.name)\n"
                      + "    compositor: \(a)\n    reference:  \(r)")
                out += StudioOverlayElementCompare.differences("\(scene.id) f\(String(format: "%03d", frame)) \(element.name)",
                                                               actual: a, reference: r, tolerance: Self.tolerance)
            }
        }
        return out
    }

    private func render(_ scene: StudioGoldenScene, _ path: StudioSelfCheck.RenderPath = .export) async throws
        -> [StudioGoldenImage] {
        try await StudioGoldenRenderer.frames(of: scene, fixture: try fixture(), path: path, composesClimbTags: false)
    }

    // MARK: The comparison

    /// The compositor draws what the phone's export drew: every element present where it was and
    /// absent where it was, at the same place, size, turn and colour, within the tolerances. On
    /// the export and on the preview.
    func testTheCompositorDrawsWhatThePhonesExportDrew() async throws {
        XCTAssertTrue(StudioOverlayReference.knownWrongFrames.isDisjoint(
            with: try Self.referenceIDs.flatMap { id in try scene(ref: id).frames.map { try scene(ref: id).fileName(frame: $0) } }),
            "no frame compared here is known to be wrong")
        for path in StudioSelfCheck.RenderPath.allCases {
            for id in Self.referenceIDs {
                let scene = try scene(ref: id)
                let found = try differences(scene, try await render(scene, path), label: path.rawValue)
                XCTAssertTrue(found.isEmpty, "\(path.rawValue): " + found.joined(separator: "\n"))
            }
        }
    }

    // MARK: The comparison catches the mistakes it is for

    /// A render with one thing wrong, and the element the comparison must then flag.
    private func assertCaught(_ scene: StudioGoldenScene, original: StudioGoldenScene, element: String,
                              _ what: String, images: [StudioGoldenImage]? = nil,
                              file: StaticString = #filePath, line: UInt = #line) async throws {
        let rendered: [StudioGoldenImage]
        if let images { rendered = images } else { rendered = try await render(scene) }
        let found = try differences(scene, rendered, label: "mutant(\(what))", elementsOf: original)
        print("StudioOverlayReferenceComparisonTests: \(what) → \(found.count) difference(s): "
              + found.joined(separator: "; "))
        XCTAssertTrue(found.contains { $0.contains(element) }, "\(what) was not caught: \(found)", file: file, line: line)
    }

    private func mutated(_ scene: StudioGoldenScene, _ content: String,
                         _ change: (inout OverlayItem) -> Void) throws -> StudioGoldenScene {
        var copy = scene
        let index = try XCTUnwrap(copy.overlays.firstIndex { $0.content == content })
        change(&copy.overlays[index])
        return copy
    }

    func testAMissingElementIsCaught() async throws {
        let stickers = try scene(ref: "ref-sticker")
        var missing = stickers
        missing.overlays.removeAll { $0.content == "flame.fill" }
        try await assertCaught(missing, original: stickers, element: "flame.fill", "a missing sticker")
    }

    func testTheWrongTurnIsCaught() async throws {
        let text = try scene(ref: "ref-text")
        try await assertCaught(try mutated(text, "Second go") { $0.rotationDegrees = -10 },
                               original: text, element: "Second go", "text turned the other way")
        let stickers = try scene(ref: "ref-sticker")
        try await assertCaught(try mutated(stickers, "flame.fill") { $0.rotationDegrees = 20 },
                               original: stickers, element: "flame.fill", "a sticker turned the other way")
    }

    /// Prompt 308's bug, painted into the compositor's frame: the flame's box filled with black.
    func testABlackBoxStickerIsCaught() async throws {
        let stickers = try scene(ref: "ref-sticker")
        var images = try await render(stickers)
        let flame = try XCTUnwrap(StudioRenderPlan.overlayLayers(stickers.overlays, canvas: Self.canvas, totalDuration: 1)
            .first { $0.look.isSticker("flame.fill") })
        let size = try XCTUnwrap(StudioOverlayRaster.picture(for: flame.look)).size
        images[0].fillTurnedBox(center: flame.center, size: size, degrees: flame.rotationDegrees)
        try await assertCaught(stickers, original: stickers, element: "flame.fill", "a black-box sticker", images: images)
    }

    func testAFourPixelShiftIsCaught() async throws {
        let text = try scene(ref: "ref-text")
        try await assertCaught(try mutated(text, "REP PR") { $0.normalizedX += 4 / 540 },
                               original: text, element: "REP PR", "text 4 px to the right")
        let tag = try scene(ref: "ref-climb-tag")
        try await assertCaught(try mutated(tag, "Pinch Me · V5 · 40°") { $0.normalizedY += 4 / 960 },
                               original: tag, element: "Pinch Me", "a tag 4 px down")
    }

    func testTheWrongColourIsCaught() async throws {
        let text = try scene(ref: "ref-text")
        try await assertCaught(try mutated(text, "Second go") { $0.highlightHex = "#FF9F0A" },
                               original: text, element: "Second go", "an orange highlight for a yellow one")
        let stickers = try scene(ref: "ref-sticker")
        try await assertCaught(try mutated(stickers, "flame.fill") { $0.colorHex = "#FF3B30" },
                               original: stickers, element: "flame.fill", "a red flame for an orange one")
    }

    func testTheWrongTimeWindowIsCaught() async throws {
        let text = try scene(ref: "ref-text")
        // Shown to the end: it is on frame 27, where the reference has none.
        try await assertCaught(try mutated(text, "Second go") { $0.endSec = 1 },
                               original: text, element: "f027 Second go", "a window that ends late")
        // Starting at 0.6 s: it is not on frame 15.
        try await assertCaught(try mutated(text, "Second go") { $0.startSec = 0.6 },
                               original: text, element: "f015 Second go", "a window that starts late")
    }
}

private extension StudioRenderPlan.OverlayLook {
    func isSticker(_ symbol: String) -> Bool {
        if case .sticker(let look) = self { return look.symbol == symbol }
        return false
    }
}

extension StudioGoldenImage {
    /// Paint a box of `size`, centred on `center` and turned `degrees` clockwise, solid black.
    mutating func fillTurnedBox(center: CGPoint, size: CGSize, degrees: Double) {
        let a = -degrees * .pi / 180, c = cos(a), s = sin(a)
        for y in 0 ..< height {
            for x in 0 ..< width {
                let dx = Double(x) + 0.5 - center.x, dy = Double(y) + 0.5 - center.y
                let u = dx * c - dy * s, v = dx * s + dy * c
                guard abs(u) <= size.width / 2, abs(v) <= size.height / 2 else { continue }
                let i = (y * width + x) * 4
                rgba[i] = 0; rgba[i + 1] = 0; rgba[i + 2] = 0
            }
        }
    }
}
