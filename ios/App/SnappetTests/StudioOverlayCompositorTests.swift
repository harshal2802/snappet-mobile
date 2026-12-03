import XCTest
import AVFoundation
import SwiftData
@testable import Snappet

/// Text, stickers and climb tags drawn by the Studio compositor (prompt 310): the pictures
/// (`StudioOverlayRaster`), the compositor's drawing on the simulator (glyphs included, which the
/// Core Animation tool never drew there), the preview's live feed, colour on wide-colour and HDR
/// sources, and the editor's side of the live feed.
final class StudioOverlayCompositorTests: StudioFixtureTestCase {

    override class var sources: [StudioGoldenSource] { [.portraitA, .wideColour, .hdr] }

    // MARK: Pictures

    /// A picture's pixels as premultiplied 8-bit sRGB, row 0 at the top.
    private func pixels(_ image: CGImage) -> (width: Int, height: Int, rgba: [UInt8]) {
        let w = image.width, h = image.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        bytes.withUnsafeMutableBytes { raw in
            let context = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return (w, h, bytes)
    }

    private func look(_ overlay: OverlayItem, canvas: CGSize = CGSize(width: 1080, height: 1920))
        throws -> StudioRenderPlan.OverlayLook {
        try XCTUnwrap(StudioRenderPlan.overlayLayer(overlay, canvas: canvas, totalDuration: 10)).look
    }

    func testATextPictureIsItsHighlightBoxWithRoundCorners() throws {
        let highlighted = try look(OverlayItem(kind: .text, content: "Second go", highlightHex: "#FFD60A"))
        let picture = try XCTUnwrap(StudioOverlayRaster.picture(for: highlighted))
        guard case .text(let text) = highlighted else { return XCTFail() }
        XCTAssertEqual(picture.size, StudioOverlayRaster.textBoxSize(text), "no margin: no shadow")
        let p = pixels(picture.cgImage)
        XCTAssertEqual(p.rgba[3], 0, "the corner is cut round")
        // Just inside the left edge, half-way down: the highlight at 55 %, premultiplied.
        let i = ((p.height / 2) * p.width + 4) * 4
        XCTAssertEqual(Double(p.rgba[i + 3]), 0.55 * 255, accuracy: 2)
        XCTAssertEqual(Double(p.rgba[i]), 255 * 0.55, accuracy: 3, "red")
        XCTAssertEqual(Double(p.rgba[i + 1]), 214 * 0.55, accuracy: 3, "green")
        XCTAssertEqual(Double(p.rgba[i + 2]), 10 * 0.55, accuracy: 3, "blue")
        // The text sits on it: somewhere in the middle row the white letters are opaque.
        let row = (p.height / 2) * p.width
        let opaque = (0 ..< p.width).filter { p.rgba[(row + $0) * 4 + 3] > 250 }
        XCTAssertFalse(opaque.isEmpty, "the glyphs are drawn")
    }

    func testPlainTextHasAShadowAndAMarginForIt() throws {
        let plain = try look(OverlayItem(kind: .text, content: "REP PR"))
        guard case .text(let text) = plain else { return XCTFail() }
        let picture = try XCTUnwrap(StudioOverlayRaster.picture(for: plain))
        let box = StudioOverlayRaster.textBoxSize(text)
        let margin = (picture.size.width - box.width) / 2
        XCTAssertEqual(margin, StudioRenderPlan.textShadowBlur + 2, accuracy: 0.01)
        XCTAssertEqual(picture.size.height - box.height, 2 * margin, accuracy: 0.01)
        // Dark, half-transparent pixels around the white letters: the shadow.
        let p = pixels(picture.cgImage)
        var white = 0, shadow = 0
        for i in stride(from: 0, to: p.rgba.count, by: 4) {
            let a = p.rgba[i + 3]
            if a > 250, p.rgba[i] > 245 { white += 1 }
            if a > 20, a < 200, p.rgba[i] < 40 { shadow += 1 }
        }
        XCTAssertGreaterThan(white, 500)
        XCTAssertGreaterThan(shadow, 200)
    }

    func testALongLineWrapsAtTheWrapWidth() throws {
        let one = try look(OverlayItem(kind: .text, content: "Wrap"))
        let long = try look(OverlayItem(kind: .text, content: String(repeating: "a long line that wraps ", count: 6)))
        guard case .text(let a) = one, case .text(let b) = long else { return XCTFail() }
        let short = StudioOverlayRaster.textBoxSize(a), wrapped = StudioOverlayRaster.textBoxSize(b)
        XCTAssertLessThanOrEqual(wrapped.width, 1080 * 0.9 + 0.5, "never wider than 0.9 of the canvas")
        XCTAssertGreaterThan(wrapped.height, 3 * (short.height - 12), "several lines")
    }

    func testAPictureIsDrawnOnceAndKept() throws {
        let look = try look(OverlayItem(kind: .text, content: "Once \(UUID())"))
        let before = StudioOverlayRaster.drawCount
        let first = try XCTUnwrap(StudioOverlayRaster.picture(for: look))
        let second = try XCTUnwrap(StudioOverlayRaster.picture(for: look))
        XCTAssertTrue(first.cgImage === second.cgImage, "the same picture")
        XCTAssertEqual(StudioOverlayRaster.drawCount, before + 1)
        // An unknown symbol draws nothing, and is not tried again.
        let unknown = try self.look(OverlayItem(kind: .sticker, content: "no.such.symbol.\(UUID())"))
        XCTAssertNil(StudioOverlayRaster.picture(for: unknown))
        let afterUnknown = StudioOverlayRaster.drawCount
        XCTAssertNil(StudioOverlayRaster.picture(for: unknown))
        XCTAssertEqual(StudioOverlayRaster.drawCount, afterUnknown)
    }

    func testAStickerPictureIsTheTintedSymbol() throws {
        let flame = try look(OverlayItem(kind: .sticker, content: "flame.fill", colorHex: "#FF9500"))
        let p = pixels(try XCTUnwrap(StudioOverlayRaster.picture(for: flame)).cgImage)
        var opaque = 0
        for i in stride(from: 0, to: p.rgba.count, by: 4) where p.rgba[i + 3] > 250 {
            opaque += 1
            XCTAssertEqual(Double(p.rgba[i]), 255, accuracy: 6)
            XCTAssertEqual(Double(p.rgba[i + 1]), 149, accuracy: 6)
            XCTAssertEqual(Double(p.rgba[i + 2]), 0, accuracy: 6)
            if opaque > 2000 { break }
        }
        XCTAssertGreaterThan(opaque, 1000)
        XCTAssertEqual(p.rgba[3], 0, "a transparent corner")
    }

    // MARK: The compositor's drawing

    private func overlayScene(_ overlays: [OverlayItem], source: StudioGoldenSource = .portraitA) -> StudioGoldenScene {
        StudioGoldenScene(id: "overlay-\(source.rawValue)", title: "Overlay", clips: [StudioGoldenScene.clip(source, 0)],
                          overlays: overlays, frames: [10])
    }

    /// The simulator's Core Animation tool drew 66 pixels of a whole line of text (prompt 304):
    /// no glyphs. The compositor draws them: white letters over the clip, in the export and the
    /// preview.
    func testTheCompositorDrawsLettersOnTheSimulator() async throws {
        let text = OverlayItem(kind: .text, content: "REP PR", startSec: 0, endSec: 1,
                               position: CGPoint(x: 0.5, y: 0.5), scale: 2)
        var bare = overlayScene([])
        bare.frames = [10]
        for path in StudioSelfCheck.RenderPath.allCases {
            let with = try await StudioGoldenRenderer.frames(of: overlayScene([text]), fixture: try fixture(), path: path)[0]
            let without = try await StudioGoldenRenderer.frames(of: bare, fixture: try fixture(), path: path)[0]
            var changed = 0, white = 0
            for i in stride(from: 0, to: with.rgba.count, by: 4) {
                let dr: Int = abs(Int(with.rgba[i]) - Int(without.rgba[i]))
                let dg: Int = abs(Int(with.rgba[i + 1]) - Int(without.rgba[i + 1]))
                if dr + dg > 60 { changed += 1 }
                if with.rgba[i] > 240, with.rgba[i + 1] > 240, with.rgba[i + 2] > 240 { white += 1 }
            }
            XCTAssertGreaterThan(changed, 800, "\(path.rawValue): the letters and their shadow")
            XCTAssertGreaterThan(white, 300, "\(path.rawValue): white letters")
        }
    }

    /// The preview's feed is live: an overlay moved, hidden or changed in it is drawn so by the
    /// same video composition, with no new composition (what the editor does instead of a rebuild).
    func testThePreviewsLiveFeedChangesWhatIsDrawn() async throws {
        let sticker = OverlayItem(kind: .sticker, content: "square.fill", startSec: 0, endSec: 1,
                                  position: CGPoint(x: 0.25, y: 0.25), colorHex: "#FF9500")
        let composer = StudioComposer()
        let s = overlayScene([sticker])
        let (composition, videoComposition, mix) = try await StudioGoldenRenderer.assemble(
            s, fixture: try fixture(), composer: composer, forPlayback: true)
        let feed = try XCTUnwrap(StudioComposer.overlayFeed(of: videoComposition))
        XCTAssertTrue(feed.isLive)
        func frame() async throws -> StudioGoldenImage {
            try await StudioGoldenRenderer.frames([10], composition: composition, videoComposition: videoComposition,
                                                  audioMix: mix, path: .preview, composer: composer)[0]
        }
        func isOrange(_ image: StudioGoldenImage, _ x: Double, _ y: Double) -> Bool {
            let i = (Int(y * Double(image.height)) * image.width + Int(x * Double(image.width))) * 4
            return image.rgba[i] > 235 && abs(Int(image.rgba[i + 1]) - 149) < 20 && image.rgba[i + 2] < 30
        }
        var image = try await frame()
        XCTAssertTrue(isOrange(image, 0.25, 0.25))
        XCTAssertFalse(isOrange(image, 0.75, 0.75))

        var moved = sticker
        moved.position = CGPoint(x: 0.75, y: 0.75)
        XCTAssertTrue(feed.update(overlays: [moved]))
        XCTAssertFalse(feed.update(overlays: [moved]), "nothing changed the second time")
        image = try await frame()
        XCTAssertFalse(isOrange(image, 0.25, 0.25))
        XCTAssertTrue(isOrange(image, 0.75, 0.75), "moved, with the same composition")

        XCTAssertTrue(feed.setHidden([sticker.id]))
        image = try await frame()
        XCTAssertFalse(isOrange(image, 0.75, 0.75), "hidden while the canvas draws it")
    }

    /// Overlays are drawn after the source is converted to the output (SDR BT.709), so they are
    /// the same on a Display P3 and an HLG clip as on a BT.709 one, and their colour is their
    /// `#RRGGBB` (not washed out, not brighter than white).
    func testOverlaysHaveTheirColourOnWideColourAndHDRClips() async throws {
        let orange = OverlayItem(kind: .sticker, content: "square.fill", startSec: 0, endSec: 1,
                                 position: CGPoint(x: 0.3, y: 0.3), scale: 1.2, colorHex: "#FF9500")
        let white = OverlayItem(kind: .sticker, content: "square.fill", startSec: 0, endSec: 1,
                                position: CGPoint(x: 0.7, y: 0.7), scale: 1.2)
        let grey = OverlayItem(kind: .sticker, content: "square.fill", startSec: 0, endSec: 1,
                               position: CGPoint(x: 0.3, y: 0.75), scale: 1.2, colorHex: "#808080")
        func mean(_ image: StudioGoldenImage, _ x: Double, _ y: Double) -> (Double, Double, Double) {
            var r = 0.0, g = 0.0, b = 0.0, n = 0.0
            let cx = Int(x * Double(image.width)), cy = Int(y * Double(image.height))
            for yy in cy - 3 ... cy + 3 {
                for xx in cx - 3 ... cx + 3 {
                    let i = (yy * image.width + xx) * 4
                    r += Double(image.rgba[i]); g += Double(image.rgba[i + 1]); b += Double(image.rgba[i + 2]); n += 1
                }
            }
            return (r / n, g / n, b / n)
        }
        for source in [StudioGoldenSource.portraitA, .wideColour, .hdr] {
            for path in StudioSelfCheck.RenderPath.allCases {
                let image = try await StudioGoldenRenderer.frames(of: overlayScene([orange, white, grey], source: source),
                                                                  fixture: try fixture(), path: path)[0]
                let o = mean(image, 0.3, 0.3), w = mean(image, 0.7, 0.7), g = mean(image, 0.3, 0.75)
                print("StudioOverlayCompositorTests: \(source.rawValue) \(path.rawValue): orange \(o), white \(w), grey \(g)")
                let label = "\(source.rawValue) \(path.rawValue)"
                XCTAssertEqual(o.0, 255, accuracy: 4, label); XCTAssertEqual(o.1, 149, accuracy: 5, label)
                XCTAssertEqual(o.2, 0, accuracy: 5, label)
                for c in [w.0, w.1, w.2] { XCTAssertEqual(c, 255, accuracy: 3, "white \(label)") }
                for c in [g.0, g.1, g.2] { XCTAssertEqual(c, 128, accuracy: 4, "mid grey \(label)") }
            }
        }
    }

    /// The compositor blends a highlight the way the Core Animation tool did: in the output's
    /// encoded values. On the simulator the tool draws the highlight box (not the letters), so
    /// the two can be compared there: the mean colour inside the yellow box, away from the text.
    func testAHighlightIsBlendedAsTheCoreAnimationToolBlendedIt() async throws {
        let line = OverlayItem(kind: .text, content: "go", startSec: 0, endSec: 1,
                               position: CGPoint(x: 0.25, y: 0.25), scale: 1.5,
                               colorHex: "#000000", highlightHex: "#FFD60A")
        let s = overlayScene([line])
        let compositor = try await StudioGoldenRenderer.frames(of: s, fixture: try fixture(), path: .export)[0]

        // The same frame with the tool drawing the overlay over a compositor frame with none.
        let composer = StudioComposer()
        var bare = s
        bare.overlays = []
        let (composition, videoComposition, mix) = try await StudioGoldenRenderer.assemble(
            bare, fixture: try fixture(), composer: composer, forPlayback: false)
        let mvc = try XCTUnwrap(videoComposition?.mutableCopy() as? AVMutableVideoComposition)
        mvc.animationTool = try XCTUnwrap(StudioOverlays.makeAnimationTool(
            overlays: [line], canvas: mvc.renderSize, totalDuration: composition.duration.seconds))
        let tool = try await StudioGoldenRenderer.frames([10], composition: composition, videoComposition: mvc,
                                                         audioMix: mix, path: .export, composer: composer)[0]
        // Inside the box, left of the letters (the box is 12 px of padding wider than the text).
        let canvas = CGSize(width: compositor.width, height: compositor.height)
        let layer = try XCTUnwrap(StudioRenderPlan.overlayLayer(line, canvas: canvas, totalDuration: 1))
        guard case .text(let look) = layer.look else { return XCTFail() }
        let box = StudioOverlayRaster.textBoxSize(look)
        let x = Int(layer.center.x - box.width / 2 + 5), y = Int(layer.center.y)
        func at(_ image: StudioGoldenImage) -> (Int, Int, Int) {
            let i = (y * image.width + x) * 4
            return (Int(image.rgba[i]), Int(image.rgba[i + 1]), Int(image.rgba[i + 2]))
        }
        let a = at(compositor), b = at(tool)
        print("StudioOverlayCompositorTests: highlight inside the box: compositor \(a), Core Animation tool \(b)")
        XCTAssertEqual(Double(a.0), Double(b.0), accuracy: 8)
        XCTAssertEqual(Double(a.1), Double(b.1), accuracy: 8)
        XCTAssertEqual(Double(a.2), Double(b.2), accuracy: 8)
    }

    // MARK: The editor

    /// An overlay edit updates the preview's feed in place, with no rebuild; a drag hides the
    /// overlay from the compositor while the canvas draws it, and shows it again after.
    @MainActor
    func testTheEditorUpdatesTheLiveFeedWithoutARebuild() async throws {
        let container = try ModelContainer(
            for: Schema(SnappetSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let project = StudioProject(sessionID: UUID(), title: "Overlays")
        project.clips = [TimelineClip(sessionMediaID: UUID(), localIdentifier: "A", isPhoto: false,
                                      order: 0, trimStart: 0, trimEnd: 3)]
        container.mainContext.insert(project)
        let vm = StudioEditorViewModel(project: project, context: container.mainContext)
        await vm.onAppear()
        await vm.previewBuildsFinished()
        XCTAssertFalse(vm.compositorDrawsOverlays, "no preview here: the canvas draws them")
        let feed = StudioOverlayFeed(overlays: [], canvas: CGSize(width: 1080, height: 1920),
                                     totalDuration: 3, isLive: true)
        vm.useOverlayFeedForTests(feed)
        XCTAssertTrue(vm.compositorDrawsOverlays)
        XCTAssertEqual(vm.previewCanvasSize, CGSize(width: 1080, height: 1920))
        let builds = vm.previewBuildCount

        vm.addText("Hello")
        let id = try XCTUnwrap(vm.overlays.first?.id)
        XCTAssertEqual(feed.layers.map(\.overlayID), [id], "the new text is in the feed")
        vm.setOverlayPosition(id, normalized: CGPoint(x: 0.25, y: 0.75))
        XCTAssertEqual(feed.layers.first?.center, CGPoint(x: 270, y: 1440))
        vm.editOverlayText(id, "Hello again")
        guard case .text(let look) = feed.layers.first?.look else { return XCTFail() }
        XCTAssertEqual(look.text, "Hello again")

        vm.overlayGestureChanged(id)
        XCTAssertEqual(feed.hidden, [id], "the canvas draws it during the drag")
        XCTAssertEqual(vm.liveOverlayID, id)
        vm.overlayGestureChanged(nil)
        XCTAssertEqual(feed.hidden, [], "the compositor draws it again")
        XCTAssertEqual(vm.liveOverlayID, id, "the canvas keeps it until the compositor's frame is up")
        try await Task.sleep(for: StudioEditorViewModel.overlayHandoverDelay + .milliseconds(150))
        XCTAssertNil(vm.liveOverlayID)

        vm.deleteOverlay(id)
        XCTAssertTrue(feed.layers.isEmpty)
        await vm.previewBuildsFinished()
        XCTAssertEqual(vm.previewBuildCount, builds, "no overlay edit rebuilt the preview")
    }
}
