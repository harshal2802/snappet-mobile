import XCTest
import AVFoundation
import SwiftData
import UIKit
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
        XCTAssertEqual(margin, 2 * StudioRenderPlan.textShadowBlur, accuracy: 0.01)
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
        // The margin holds the whole shadow: the picture's outermost rows and columns are clear
        // (a shadow cut off by the picture's edge leaves a straight line of faint pixels there).
        var edge = 0
        for x in 0 ..< p.width { edge = max(edge, Int(p.rgba[x * 4 + 3]), Int(p.rgba[((p.height - 1) * p.width + x) * 4 + 3])) }
        for y in 0 ..< p.height { edge = max(edge, Int(p.rgba[(y * p.width) * 4 + 3]), Int(p.rgba[(y * p.width + p.width - 1) * 4 + 3])) }
        XCTAssertLessThanOrEqual(edge, 1, "nothing of the shadow reaches the picture's edge")
    }

    /// The text sits in the middle of its highlight box: as much highlight above the glyphs as
    /// below (a pixel off was the slack of the Core Text frame put on top).
    func testTextIsCentredInItsBox() throws {
        let tag = try look(OverlayItem(kind: .text, content: "HHHH", colorHex: "#000000", highlightHex: "#FFFFFF"))
        let p = pixels(try XCTUnwrap(StudioOverlayRaster.picture(for: tag)).cgImage)
        // Rows where some pixel is dark: the glyphs (cap letters, no descenders).
        let dark = (0 ..< p.height).filter { y in
            (0 ..< p.width).contains { x in
                let i = (y * p.width + x) * 4
                return p.rgba[i + 3] > 100 && p.rgba[i] < 60
            }
        }
        let top = try XCTUnwrap(dark.first), bottom = p.height - 1 - (try XCTUnwrap(dark.last))
        print("StudioOverlayCompositorTests: highlight above the glyphs \(top) px, below \(bottom) px")
        // The room above cap letters (ascent − cap height) and below them (the descent) are close
        // in the system font; the frame's slack must not add a pixel to either side.
        let fontSize = 1920 * 0.05
        XCTAssertLessThanOrEqual(abs(top - bottom), Int(fontSize * 0.12), "the glyphs are in the middle of the box")
    }

    /// A very long text is cut at the canvas height: its picture is never taller than the frame.
    func testAVeryLongTextIsNoTallerThanTheCanvas() throws {
        let canvas = CGSize(width: 180, height: 320)
        let essay = String(repeating: "a very long caption that wraps many times ", count: 60)
        let look = try look(OverlayItem(kind: .text, content: essay, highlightHex: "#000000"), canvas: canvas)
        let picture = try XCTUnwrap(StudioOverlayRaster.picture(for: look))
        XCTAssertLessThanOrEqual(picture.size.height, canvas.height)
        XCTAssertEqual(StudioOverlayRaster.pictureSize(for: look), picture.size)
    }

    /// A live composition's pictures are never dropped for the budget, even when together they are
    /// bigger than it (two 4K stickers): they would be drawn again on every frame. When the feed
    /// goes, they can be dropped again.
    func testALiveCompositionsPicturesAreKeptOverTheBudget() throws {
        StudioOverlayRaster.removeAll()
        defer { StudioOverlayRaster.removeAll() }
        let canvas = CGSize(width: 2160, height: 3840)
        let big = (0 ..< 6).map {
            OverlayItem(kind: .sticker, content: "square.fill", startSec: 0, endSec: 1, scale: 4 + Double($0) * 0.01)
        }
        var feed: StudioOverlayFeed? = StudioOverlayFeed(overlays: big, canvas: canvas, totalDuration: 1, isLive: true)
        let looks = try XCTUnwrap(feed?.layers.map(\.look))
        for look in looks { _ = StudioOverlayRaster.picture(for: look) }
        XCTAssertGreaterThan(StudioOverlayRaster.keptBytes, StudioOverlayRaster.byteBudget, "the working set is over budget")
        let drawn = StudioOverlayRaster.drawCount
        for look in looks { XCTAssertNotNil(StudioOverlayRaster.picture(for: look)) }
        XCTAssertEqual(StudioOverlayRaster.drawCount, drawn, "a frame draws nothing again")
        feed = nil
        // Released: the next picture drawn brings the cache back under its budget.
        _ = StudioOverlayRaster.picture(for: try look(OverlayItem(kind: .text, content: "after \(UUID())")))
        XCTAssertLessThanOrEqual(StudioOverlayRaster.keptBytes, StudioOverlayRaster.byteBudget)
    }

    /// The canvas's hit boxes are measured without drawing, and match what is drawn.
    func testAPicturesSizeIsKnownWithoutDrawingIt() throws {
        for overlay in [OverlayItem(kind: .text, content: "Measure \(UUID())"),
                        OverlayItem(kind: .climbName, content: "Tag \(UUID())\nAttempt 2"),
                        OverlayItem(kind: .sticker, content: "flame.fill", scale: 1 + Double.random(in: 0 ..< 0.5))] {
            let look = try look(overlay)
            let before = StudioOverlayRaster.drawCount
            let measured = try XCTUnwrap(StudioOverlayRaster.pictureSize(for: look))
            XCTAssertNil(StudioOverlayRaster.cachedPicture(for: look), "measuring draws nothing")
            XCTAssertEqual(StudioOverlayRaster.drawCount, before)
            let drawn = try XCTUnwrap(StudioOverlayRaster.picture(for: look))
            XCTAssertEqual(drawn.size, measured, overlay.content)
            XCTAssertTrue(StudioOverlayRaster.cachedPicture(for: look)?.cgImage === drawn.cgImage)
        }
    }

    /// The cache keeps at most its byte budget, dropping the least recently used picture, and is
    /// emptied by `removeAll` (the Studio closing, a memory warning).
    func testTheCacheKeepsToItsByteBudget() throws {
        StudioOverlayRaster.removeAll()
        defer { StudioOverlayRaster.removeAll() }
        // Big stickers on a 4K canvas: each about 2000 × 2000 px, 16 MB.
        let canvas = CGSize(width: 2160, height: 3840)
        var looks: [StudioRenderPlan.OverlayLook] = []
        for i in 0 ..< 9 {
            looks.append(try look(OverlayItem(kind: .sticker, content: "square.fill", scale: 4 + Double(i) * 0.01), canvas: canvas))
        }
        let first = looks[0]
        _ = try XCTUnwrap(StudioOverlayRaster.picture(for: first))
        let one = StudioOverlayRaster.keptBytes
        XCTAssertGreaterThan(one, 10 * 1_048_576)
        for look in looks.dropFirst() {
            _ = StudioOverlayRaster.picture(for: look)
            _ = StudioOverlayRaster.cachedPicture(for: first)      // used again: the newest
        }
        XCTAssertLessThanOrEqual(StudioOverlayRaster.keptBytes, StudioOverlayRaster.byteBudget)
        XCTAssertNotNil(StudioOverlayRaster.cachedPicture(for: first), "the one in use is kept")
        XCTAssertNil(StudioOverlayRaster.cachedPicture(for: looks[1]), "the least recently used is dropped")
        StudioOverlayRaster.removeAll()
        XCTAssertEqual(StudioOverlayRaster.keptBytes, 0)
        XCTAssertNil(StudioOverlayRaster.cachedPicture(for: first))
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

    // MARK: A real player (review of #512, item 4)

    /// A player as the editor has it: the preview composition of four clips with an orange square
    /// at the top left, an `AVPlayerItemVideoOutput` to read what it shows, opened and paused at
    /// 0.5 s.
    @MainActor
    private func openPlayer() async throws
        -> (player: AVPlayer, item: AVPlayerItem, output: AVPlayerItemVideoOutput, feed: StudioOverlayFeed,
            composition: AVVideoComposition, sticker: OverlayItem) {
        let sticker = OverlayItem(kind: .sticker, content: "square.fill", startSec: 0, endSec: 4,
                                  position: CGPoint(x: 0.25, y: 0.25), colorHex: "#FF9500")
        let s = StudioGoldenScene(id: "player", title: "Player",
                                  clips: (0 ..< 4).map { StudioGoldenScene.clip(.portraitA, $0) }, overlays: [sticker])
        let (asset, videoComposition, mix) = try await StudioGoldenRenderer.assemble(
            s, fixture: try fixture(), composer: StudioComposer(), forPlayback: true)
        let vc = try XCTUnwrap(videoComposition)
        let feed = try XCTUnwrap(StudioComposer.overlayFeed(of: vc))
        let item = AVPlayerItem(asset: asset)
        item.videoComposition = vc
        item.audioMix = mix
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        item.add(output)
        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        // Ready first (a seek on an item that is still opening does nothing). A loaded simulator
        // took about 16 s to open the first item of a test run.
        let opening = ContinuousClock.now
        while item.status == .unknown, ContinuousClock.now - opening < .seconds(40) {
            try await Task.sleep(for: .milliseconds(20))
        }
        print("StudioOverlayCompositorTests: the item opened in \(ContinuousClock.now - opening), status \(item.status.rawValue)")
        XCTAssertEqual(item.status, .readyToPlay, "the item opened")
        await player.seek(to: CMTime(value: 1, timescale: 2), toleranceBefore: .zero, toleranceAfter: .zero)
        return (player, item, output, feed, vc, sticker)
    }

    /// Whether the output's pixel at (x, y) is the orange square. The output holds BT.709 video
    /// values: #FF9500 is about (255, 138, 0) there; the fixture's yellow quarter (215, 185, 60 in
    /// sRGB) about (208, 176, 52), which this must not take for it.
    private static func orange(_ buffer: CVPixelBuffer, _ x: Double, _ y: Double) -> Bool {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return false }
        let row = CVPixelBufferGetBytesPerRow(buffer)
        let px = Int(x * Double(CVPixelBufferGetWidth(buffer))), py = Int(y * Double(CVPixelBufferGetHeight(buffer)))
        let p = base.advanced(by: py * row + px * 4).assumingMemoryBound(to: UInt8.self)
        let b = Int(p[0]), g = Int(p[1]), r = Int(p[2])
        return r > 230 && g > 110 && g < 165 && b < 35
    }

    /// Wait (at most `seconds`) for a frame from the output that satisfies `accept`, for the item's
    /// time (paused) or for now (playing). Returns how long it took, or `nil`.
    @MainActor
    private func waitForFrame(_ output: AVPlayerItemVideoOutput, item: AVPlayerItem, playing: Bool,
                              within seconds: Double, _ accept: (CVPixelBuffer) -> Bool) async throws -> Duration? {
        let clock = ContinuousClock(), started = clock.now
        while clock.now - started < .seconds(seconds) {
            let t = playing ? output.itemTime(forHostTime: CACurrentMediaTime()) : item.currentTime()
            if output.hasNewPixelBuffer(forItemTime: t),
               let buffer = output.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: nil), accept(buffer) {
                return clock.now - started
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        return nil
    }

    /// Paused: an overlay moved in the live feed is on a frame the player shows within a second,
    /// after `StudioComposer.redrawPaused` (what the editor does).
    @MainActor
    func testAPausedPlayerShowsAnOverlayEditAfterTheRedraw() async throws {
        let p = try await openPlayer()
        let shown = try await waitForFrame(p.output, item: p.item, playing: false, within: 10) {
            Self.orange($0, 0.25, 0.25) && !Self.orange($0, 0.75, 0.75)
        }
        XCTAssertNotNil(shown, "the paused player shows the square at the top left")

        var moved = p.sticker
        moved.position = CGPoint(x: 0.75, y: 0.75)
        XCTAssertTrue(p.feed.update(overlays: [moved]))
        XCTAssertNotNil(StudioComposer.redrawPaused(p.player, composition: p.composition,
                                                    at: CMTime(value: 1, timescale: 2)), "the item took the composition")
        let redrawn = try await waitForFrame(p.output, item: p.item, playing: false, within: 1) {
            Self.orange($0, 0.75, 0.75) && !Self.orange($0, 0.25, 0.25)
        }
        print("StudioOverlayCompositorTests: paused, the edit was on a shown frame after \(String(describing: redrawn))")
        XCTAssertNotNil(redrawn, "the moved square is on a frame within 1 s of the edit")
        XCTAssertGreaterThanOrEqual(p.feed.renderedGeneration, p.feed.generation, "the compositor reported the frame")
    }

    /// Whether the fixture's moving white block is where it is in source frame `frame` (its middle).
    private static func block(at frame: Int, in buffer: CVPixelBuffer) -> Bool {
        let w = StudioGoldenSource.portraitA.bufferWidth, h = StudioGoldenSource.portraitA.bufferHeight
        let side = StudioGoldenPattern.blockSide(width: w, height: h)
        let origin = StudioGoldenPattern.blockOrigin(frame: frame, width: w, height: h)
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer), CVPixelBufferGetWidth(buffer) == w else { return false }
        let p = base.advanced(by: (origin.y + side / 2) * CVPixelBufferGetBytesPerRow(buffer) + (origin.x + side / 2) * 4)
            .assumingMemoryBound(to: UInt8.self)
        return p[0] > 240 && p[1] > 240 && p[2] > 240
    }

    /// The review of #512's case: a redraw right after a seek (a rebuild's resume, a scrub) lands
    /// on the seek's target, not on the time the player had before it. (Seeking to
    /// `item.currentTime()` replaced the seek in flight with one back to the old time.)
    @MainActor
    func testARedrawRightAfterASeekLandsOnTheSeeksTarget() async throws {
        let p = try await openPlayer()
        let first = try await waitForFrame(p.output, item: p.item, playing: false, within: 10) {
            Self.orange($0, 0.25, 0.25) && Self.block(at: 15, in: $0)
        }
        XCTAssertNotNil(first, "paused at 0.5 s (source frame 15)")

        // A seek to 0.2 s (source frame 6) is on its way when the overlay changes and the redraw goes.
        let target = CMTime(value: 1, timescale: 5)
        p.player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { _ in }   // not awaited: in flight
        var moved = p.sticker
        moved.position = CGPoint(x: 0.75, y: 0.75)
        XCTAssertTrue(p.feed.update(overlays: [moved]))
        XCTAssertNotNil(StudioComposer.redrawPaused(p.player, composition: p.composition, at: target))
        let landed = try await waitForFrame(p.output, item: p.item, playing: false, within: 2) {
            Self.orange($0, 0.75, 0.75) && Self.block(at: 6, in: $0)
        }
        XCTAssertNotNil(landed, "the frame shown is the seek's target, with the edit")
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(p.item.currentTime().seconds, 0.2, accuracy: 0.02, "the player rests on the target")
    }

    /// Playing: an edit is there within a few frames with nothing asked of the player (the
    /// compositor reads the feed on every frame). Skipped where the player's clock does not run
    /// (the simulator's test host: the time stayed at 0.5 s while "playing" in every try); a phone
    /// check then (prompt 310, "Owed on device").
    @MainActor
    func testAPlayingPlayerShowsAnOverlayEditWithinAFewFrames() async throws {
        let p = try await openPlayer()
        p.player.automaticallyWaitsToMinimizeStalling = false
        p.player.play()
        try await Task.sleep(for: .milliseconds(500))
        let from = p.item.currentTime().seconds
        try await Task.sleep(for: .milliseconds(500))
        let moving = p.item.currentTime().seconds - from
        guard moving > 0.1 else {
            print("StudioOverlayCompositorTests: not playing — status \(p.player.timeControlStatus.rawValue), "
                  + "waiting for \(p.player.reasonForWaitingToPlay?.rawValue ?? "nothing"), rate \(p.player.rate), "
                  + "at \(p.item.currentTime().seconds) s of \(p.item.duration.seconds) s, "
                  + "likely to keep up \(p.item.isPlaybackLikelyToKeepUp), app state \(UIApplication.shared.applicationState.rawValue)")
            p.player.pause()
            #if targetEnvironment(simulator)
            throw XCTSkip("simulator only: the test host's player clock does not run (\(moving) s in 0.5 s)")
            #else
            XCTFail("the player did not play (\(moving) s in 0.5 s)")
            return
            #endif
        }
        var moved = p.sticker
        moved.position = CGPoint(x: 0.75, y: 0.75)
        XCTAssertTrue(p.feed.update(overlays: [moved]))
        let seen = try await waitForFrame(p.output, item: p.item, playing: true, within: 2) {
            Self.orange($0, 0.75, 0.75) && !Self.orange($0, 0.25, 0.25)
        }
        p.player.pause()
        print("StudioOverlayCompositorTests: playing, the edit was on a frame after \(String(describing: seen))")
        let delay = try XCTUnwrap(seen, "the playing player showed the edit")
        XCTAssertLessThan(delay, .milliseconds(500), "within a few frames")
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
        // The tool needs post-processing, which Studio instructions no longer ask for (prompt 311).
        mvc.instructions = mvc.instructions.map {
            ($0 as? StudioCompositionInstruction)?.copied(postProcessing: true) ?? $0
        }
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

        // The hand-over follows rendered frames (here the test plays the compositor and marks
        // them), not delays.
        func waitUntil(_ condition: () -> Bool) async throws {
            for _ in 0 ..< 100 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        }
        vm.overlayGestureChanged(id)
        XCTAssertEqual(feed.hidden, [id], "the compositor leaves it out during the drag")
        XCTAssertEqual(vm.liveOverlayID, id)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertNil(vm.canvasDrawnOverlayID, "no frame without it rendered yet: the compositor's copy is still up")
        feed.markRendered(feed.generation)
        try await waitUntil { vm.canvasDrawnOverlayID == id }
        XCTAssertEqual(vm.canvasDrawnOverlayID, id, "from the first frame without it, the canvas draws it")

        vm.setOverlayPosition(id, normalized: CGPoint(x: 0.5, y: 0.5))   // the drop, committed first
        vm.overlayGestureChanged(nil)
        XCTAssertNil(vm.liveOverlayID)
        XCTAssertEqual(feed.hidden, [], "the compositor draws it again")
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(vm.canvasDrawnOverlayID, id, "the canvas keeps it until a frame with it is rendered")
        feed.markRendered(feed.generation)
        try await waitUntil { vm.canvasDrawnOverlayID == nil }
        XCTAssertNil(vm.canvasDrawnOverlayID)

        // With no frame rendered at all, the hand-over happens after the timeout, not never.
        vm.overlayGestureChanged(id)
        vm.overlayGestureChanged(nil)
        XCTAssertEqual(vm.canvasDrawnOverlayID, id)
        try await Task.sleep(for: StudioEditorViewModel.overlayHandoverTimeout + .milliseconds(200))
        XCTAssertNil(vm.canvasDrawnOverlayID)

        // Undo moves the feed with the hit boxes, at once (the rebuild comes after).
        vm.undoEdit()
        XCTAssertEqual(feed.layers.first?.center, CGPoint(x: 270, y: 1440), "undo puts it back in the feed")
        vm.redoEdit()
        XCTAssertEqual(feed.layers.first?.center, CGPoint(x: 540, y: 960))
        await vm.previewBuildsFinished()
        let afterUndo = vm.previewBuildCount

        XCTAssertEqual(afterUndo, builds + 2, "only Undo and Redo rebuilt the preview")
        // (The rebuild found no video here and dropped the player and its feed; give it one again.)
        vm.useOverlayFeedForTests(feed)
        // Deleted in the middle of a drag (the review's case: Undo of its add, a delete): it stops
        // being live and hidden, and the canvas stops drawing it.
        vm.overlayGestureChanged(id)
        feed.markRendered(feed.generation)
        try await waitUntil { vm.canvasDrawnOverlayID == id }
        vm.deleteOverlay(id)
        XCTAssertTrue(feed.layers.isEmpty)
        XCTAssertNil(vm.liveOverlayID)
        XCTAssertNil(vm.canvasDrawnOverlayID)
        XCTAssertEqual(feed.hidden, [])

        // Two quick drags: B is grabbed while A's drop is still being handed over. At the next
        // rendered frame (A back in it, B out of it) the canvas draws B and no longer A.
        vm.addText("A")
        let a = try XCTUnwrap(vm.overlays.last?.id)
        vm.addText("B")
        let b = try XCTUnwrap(vm.overlays.last?.id)
        vm.overlayGestureChanged(a)
        feed.markRendered(feed.generation)
        try await waitUntil { vm.canvasDrawnOverlayID == a }
        vm.overlayGestureChanged(nil)
        XCTAssertEqual(vm.canvasDrawnOverlayID, a, "A is drawn by the canvas until a frame has it back")
        vm.overlayGestureChanged(b)
        XCTAssertEqual(feed.hidden, [b], "the feed shows A again and hides B")
        feed.markRendered(feed.generation)
        try await waitUntil { vm.canvasDrawnOverlayID == b }
        XCTAssertEqual(vm.canvasDrawnOverlayID, b, "A handed back at the same frame B was taken out")
        vm.overlayGestureChanged(nil)
        feed.markRendered(feed.generation)
        try await waitUntil { vm.canvasDrawnOverlayID == nil }
        XCTAssertNil(vm.canvasDrawnOverlayID)
        await vm.previewBuildsFinished()
        XCTAssertEqual(vm.previewBuildCount, afterUndo, "no overlay edit rebuilt the preview")
    }
}
