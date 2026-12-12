import XCTest
@testable import Snappet

/// The pure part of text, stickers and climb tags in the render plan (prompt 310): which are drawn
/// at a time and with what opacity, their sizes and places on the canvas, and a climb tag's text.
final class StudioOverlayPlanTests: XCTestCase {

    private let canvas = CGSize(width: 1080, height: 1920)

    private func layer(_ overlay: OverlayItem, total: Double = 10) throws -> StudioRenderPlan.OverlayLayer {
        try XCTUnwrap(StudioRenderPlan.overlayLayer(overlay, canvas: canvas, totalDuration: total))
    }

    private func textLook(_ layer: StudioRenderPlan.OverlayLayer) throws -> StudioRenderPlan.TextLook {
        guard case .text(let look) = layer.look else { throw XCTSkip("not text") }
        return look
    }

    // MARK: Sizes and places

    func testTextUsesTheExportsSizes() throws {
        let plain = try layer(OverlayItem(kind: .text, content: "REP PR", position: CGPoint(x: 0.25, y: 0.75), scale: 1.5))
        XCTAssertEqual(plain.kind, .text)
        let look = try textLook(plain)
        XCTAssertEqual(look.fontSize, 1920 * 0.05 * 1.5, accuracy: 1e-9)
        XCTAssertEqual(look.wrapWidth, 1080 * 0.9 - 24, accuracy: 1e-9)
        XCTAssertNil(look.highlightHex, "plain text has no highlight (it gets a shadow)")
        XCTAssertEqual(plain.center, CGPoint(x: 270, y: 1440), "top-left canvas pixels")
        // A font is never smaller than 8 px.
        let tiny = try textLook(layer(OverlayItem(kind: .text, content: "x", scale: 0.01)))
        XCTAssertEqual(tiny.fontSize, 8)
    }

    func testAClimbTagIsSmallerAndDarkByDefault() throws {
        let tag = try layer(OverlayItem(kind: .climbName, content: "Pinch Me"))
        XCTAssertEqual(tag.kind, .climbTag)
        let look = try textLook(tag)
        XCTAssertEqual(look.fontSize, 1920 * 0.04, accuracy: 1e-9)
        XCTAssertEqual(look.highlightHex, "#000000")
        let own = try textLook(layer(OverlayItem(kind: .climbName, content: "Pinch Me", highlightHex: "#0A84FF")))
        XCTAssertEqual(own.highlightHex, "#0A84FF")
    }

    func testAStickersLook() throws {
        let sticker = try layer(OverlayItem(kind: .sticker, content: "flame.fill", scale: 2, rotationDegrees: -20,
                                            colorHex: "#FF9500"))
        XCTAssertEqual(sticker.look, .sticker(.init(symbol: "flame.fill", colorHex: "#FF9500",
                                                     pointSize: 1920 * 0.12 * 2, maxSide: 1920)))
        XCTAssertEqual(sticker.rotationDegrees, -20)
        let small = try layer(OverlayItem(kind: .sticker, content: "star.fill", scale: 0.01))
        guard case .sticker(let look) = small.look else { return XCTFail() }
        XCTAssertEqual(look.pointSize, 24, "never under 24")
    }

    func testNothingIsDrawnForAVideoAnEmptyTextOrAnEmptyWindow() {
        XCTAssertNil(StudioRenderPlan.overlayLayer(OverlayItem(kind: .video, content: "x"), canvas: canvas, totalDuration: 5))
        XCTAssertNil(StudioRenderPlan.overlayLayer(OverlayItem(kind: .text, content: ""), canvas: canvas, totalDuration: 5))
        XCTAssertNil(StudioRenderPlan.overlayLayer(OverlayItem(kind: .text, content: "a", startSec: 2, endSec: 2),
                                                   canvas: canvas, totalDuration: 5))
        XCTAssertNil(StudioRenderPlan.overlayLayer(OverlayItem(kind: .text, content: "a", startSec: 6, endSec: 8),
                                                   canvas: canvas, totalDuration: 5), "after the end of the timeline")
        XCTAssertNil(StudioRenderPlan.overlayLayer(OverlayItem(kind: .text, content: "a"), canvas: .zero, totalDuration: 5))
    }

    func testLayersKeepOverlayOrderAndLeaveOutPictureInPicture() {
        let a = OverlayItem(kind: .text, content: "a"), pip = OverlayItem(kind: .video, content: "v")
        let b = OverlayItem(kind: .sticker, content: "star.fill"), c = OverlayItem(kind: .climbName, content: "c")
        let layers = StudioRenderPlan.overlayLayers([a, pip, b, c], canvas: canvas, totalDuration: 3)
        XCTAssertEqual(layers.map(\.overlayID), [a.id, b.id, c.id], "bottom first: the later one is on top")
    }

    func testTheTextBoxIsTheMeasuredTextPlusPadding() {
        let box = StudioRenderPlan.textBox(textSize: CGSize(width: 100.2, height: 40.1), wrapWidth: 500)
        XCTAssertEqual(box.text, CGSize(width: 101, height: 41))
        XCTAssertEqual(box.box, CGSize(width: 125, height: 53))
        XCTAssertEqual(box.textOrigin, CGPoint(x: 12, y: 6))
        let wide = StudioRenderPlan.textBox(textSize: CGSize(width: 800, height: 40), wrapWidth: 500)
        XCTAssertEqual(wide.text.width, 500, "never wider than the wrap width")
    }

    func testPlacementCentresOnWholePixelsAndTurnsClockwise() {
        // Not turned: the corner is on a whole pixel.
        let still = StudioRenderPlan.overlayPlacement(size: CGSize(width: 101, height: 50),
                                                      center: CGPoint(x: 540, y: 960), rotationDegrees: 0)
        let corner = CGPoint.zero.applying(still)
        XCTAssertEqual(corner.x, corner.x.rounded())
        XCTAssertEqual(corner.y, corner.y.rounded())
        XCTAssertEqual(CGPoint(x: 50.5, y: 25).applying(still).x, 540, accuracy: 0.51)
        // Turned 90°: the picture's right-hand middle goes below the centre (y grows downwards),
        // which is clockwise on screen, the editor's direction (prompt 321).
        let turned = StudioRenderPlan.overlayPlacement(size: CGSize(width: 100, height: 50),
                                                       center: CGPoint(x: 540, y: 960), rotationDegrees: 90)
        let right = CGPoint(x: 100, y: 25).applying(turned)
        XCTAssertEqual(right.x, 540, accuracy: 1e-6)
        XCTAssertEqual(right.y, 1010, accuracy: 1e-6)
        XCTAssertEqual(CGPoint(x: 50, y: 25).applying(turned).x, 540, accuracy: 1e-6, "turned about its centre")
    }

    // MARK: Time

    func testTheWindowIsHalfOpenExceptAtTheEnd() throws {
        let mid = try layer(OverlayItem(kind: .text, content: "a", startSec: 0.3, endSec: 0.8, opacity: 0.8), total: 2)
        XCTAssertEqual(StudioRenderPlan.overlayOpacity(mid, at: 0.29), 0)
        XCTAssertEqual(StudioRenderPlan.overlayOpacity(mid, at: 0.3), 0.8, accuracy: 1e-9, "shown on its first frame")
        XCTAssertEqual(StudioRenderPlan.overlayOpacity(mid, at: 0.79), 0.8, accuracy: 1e-9)
        XCTAssertEqual(StudioRenderPlan.overlayOpacity(mid, at: 0.8), 0, "gone at its end (prompt 325's rule)")
        // A window that reaches the end of the timeline is shown on the last frame.
        let toEnd = try layer(OverlayItem(kind: .text, content: "a", startSec: 1, endSec: 5), total: 2)
        XCTAssertTrue(toEnd.reachesEnd)
        XCTAssertEqual(toEnd.endSec, 2, "cut to the timeline")
        XCTAssertEqual(StudioRenderPlan.overlayOpacity(toEnd, at: 2), 1)
    }

    func testTwoTagsMeetingAtACutDrawOneTagOnEachFrame() throws {
        let a = OverlayItem(kind: .climbName, content: "A", startSec: 0, endSec: 1)
        let b = OverlayItem(kind: .climbName, content: "B", startSec: 1, endSec: 2)
        let layers = StudioRenderPlan.overlayLayers([a, b], canvas: canvas, totalDuration: 2)
        for t in [0.0, 29.0 / 30, 1.0, 1.5, 2.0] {
            XCTAssertEqual(StudioRenderPlan.visibleOverlays(layers, at: t).count, 1, "at \(t)")
        }
        XCTAssertEqual(StudioRenderPlan.visibleOverlays(layers, at: 1).first?.layer.overlayID, b.id)
    }

    func testKeyframesAreReadTheEditorsWay() throws {
        let keys = [StudioKeyframe(timeSec: 0.2, value: 0, easing: .linear),
                    StudioKeyframe(timeSec: 0.6, value: 1, easing: .linear)]
        let fade = try layer(OverlayItem(kind: .text, content: "a", startSec: 0, endSec: 1, opacityKeyframes: keys), total: 1)
        XCTAssertEqual(StudioRenderPlan.overlayOpacity(fade, at: 0.1), 0, "held at the first keyframe before it")
        XCTAssertEqual(StudioRenderPlan.overlayOpacity(fade, at: 0.4), 0.5, accuracy: 1e-9)
        XCTAssertEqual(StudioRenderPlan.overlayOpacity(fade, at: 0.9), 1)
        // Whatever the editor's rule says, including easing.
        let eased = [StudioKeyframe(timeSec: 0, value: 0, easing: .linear),
                     StudioKeyframe(timeSec: 1, value: 1, easing: .easeInOut)]
        let easedLayer = try layer(OverlayItem(kind: .text, content: "a", startSec: 0, endSec: 1, opacityKeyframes: eased), total: 1)
        XCTAssertEqual(StudioRenderPlan.overlayOpacity(easedLayer, at: 0.25),
                       StudioGeometry.value(of: eased, at: 0.25, default: 1), accuracy: 1e-12)
    }

    func testHiddenAndInvisibleLayersAreLeftOut() throws {
        let a = OverlayItem(kind: .text, content: "a", startSec: 0, endSec: 2)
        let b = OverlayItem(kind: .sticker, content: "star.fill", startSec: 0, endSec: 2, opacity: 0)
        let c = OverlayItem(kind: .text, content: "c", startSec: 0, endSec: 2)
        let layers = StudioRenderPlan.overlayLayers([a, b, c], canvas: canvas, totalDuration: 2)
        XCTAssertEqual(StudioRenderPlan.visibleOverlays(layers, at: 1).map(\.layer.overlayID), [a.id, c.id])
        XCTAssertEqual(StudioRenderPlan.visibleOverlays(layers, at: 1, hidden: [a.id]).map(\.layer.overlayID), [c.id])
    }

    // MARK: The editing canvas

    /// The picture is drawn at its own size; only the hit box grows to 24 pt.
    func testTheCanvasDrawsAPictureAtItsSizeAndOnlyGrowsTheHitBox() {
        // A landscape climb tag: 1000 × 50 px on a 1920-wide canvas shown 500 pt wide.
        let k = 500.0 / 1920
        let tag = StudioRenderPlan.chipSizes(picture: CGSize(width: 1000, height: 50), displayScale: k)
        XCTAssertEqual(tag.draw.width, 260.4, accuracy: 0.1)
        XCTAssertEqual(tag.draw.height, 13.0, accuracy: 0.1, "drawn 13 pt tall, as the compositor draws it")
        XCTAssertEqual(tag.hit.height, 24, "the finger gets 24 pt")
        XCTAssertEqual(tag.hit.width, tag.draw.width)
        let big = StudioRenderPlan.chipSizes(picture: CGSize(width: 400, height: 300), displayScale: 0.5)
        XCTAssertEqual(big.draw, CGSize(width: 200, height: 150))
        XCTAssertEqual(big.hit, big.draw)
        XCTAssertEqual(StudioRenderPlan.chipSizes(picture: .zero, displayScale: 1).hit, CGSize(width: 24, height: 24))
    }

    /// A selected overlay is topped up to 15 % with the compositor's drawing, never doubled.
    func testASelectedFaintOverlayIsToppedUpToFifteenPercent() {
        func together(_ o: Double) -> Double {
            1 - (1 - o) * (1 - StudioRenderPlan.canvasTopUpOpacity(compositorOpacity: o))
        }
        XCTAssertEqual(StudioRenderPlan.canvasTopUpOpacity(compositorOpacity: 0), 0.15, accuracy: 1e-12,
                       "outside its window the canvas draws it at 15 %")
        XCTAssertEqual(together(0.05), 0.15, accuracy: 1e-12)
        XCTAssertEqual(together(0.1), 0.15, accuracy: 1e-12)
        XCTAssertEqual(StudioRenderPlan.canvasTopUpOpacity(compositorOpacity: 0.15), 0)
        XCTAssertEqual(StudioRenderPlan.canvasTopUpOpacity(compositorOpacity: 0.8), 0, "drawn enough: nothing on top")
    }

    /// At the last frame a window reaching the end is the compositor's (the canvas must read it
    /// with the real length: with none it thought the overlay gone and drew it too).
    func testTheLastFrameIsReadWithTheTimelinesLength() throws {
        let overlay = OverlayItem(kind: .text, content: "a", startSec: 0, endSec: 3)
        let real = try layer(overlay, total: 3)
        XCTAssertEqual(StudioRenderPlan.overlayOpacity(real, at: 3), 1)
        let unknown = try XCTUnwrap(StudioRenderPlan.overlayLayer(overlay, canvas: canvas, totalDuration: 0))
        XCTAssertEqual(StudioRenderPlan.overlayOpacity(unknown, at: 3), 0, "why the canvas needs the length")
    }

    func testAVeryLongTextIsCutAtTheCanvasHeight() throws {
        let look = try textLook(layer(OverlayItem(kind: .text, content: "long")))
        XCTAssertEqual(look.maxHeight, 1920 - 12, accuracy: 1e-9)
        let box = StudioRenderPlan.textBox(textSize: CGSize(width: 900, height: 5000), wrapWidth: 948, maxHeight: look.maxHeight)
        XCTAssertEqual(box.box.height, 1920, "never taller than the canvas")
    }

    // MARK: When the preview is redrawn (review of #512)

    func testARedrawWaitsForASeekAndForAPlayerAboutToPlay() {
        XCTAssertEqual(StudioOverlayRedraw.decide(player: .paused, seekInFlight: false), .now)
        XCTAssertEqual(StudioOverlayRedraw.decide(player: .paused, seekInFlight: true), .later,
                       "a rebuild's resume or a scrub is on its way: the redraw's seek would replace it")
        XCTAssertEqual(StudioOverlayRedraw.decide(player: .waiting, seekInFlight: false), .later,
                       "right after play(): it will draw new frames, or stop and be redrawn")
        XCTAssertEqual(StudioOverlayRedraw.decide(player: .playing, seekInFlight: false), .notNeeded)
        XCTAssertEqual(StudioOverlayRedraw.decide(player: .playing, seekInFlight: true), .notNeeded)
    }

    func testWhilePlayingTheHandOverWaitsForTheFramesRenderedAhead() {
        XCTAssertEqual(StudioOverlayRedraw.handOverDelay(player: .paused), 0, "a paused player shows what it rendered")
        XCTAssertEqual(StudioOverlayRedraw.handOverDelay(player: .playing), 4.0 / 30, accuracy: 1e-12)
        XCTAssertEqual(StudioOverlayRedraw.handOverDelay(player: .waiting), 4.0 / 30, accuracy: 1e-12)
        XCTAssertGreaterThanOrEqual(StudioOverlayRedraw.handOverDelay(player: .playing), 2.0 / 30,
                                    "at least two frame durations")
    }

    // MARK: The render check on a phone

    /// Every Studio scene is gated on a phone: text, stickers and climb tags since prompt 319's fourth
    /// pass, the heart-rate tile's two scenes since the fifth (0 frames over the device limits in two
    /// runs each). A scene whose phone limits are not set yet is measured, not gated: the two "Share
    /// with heart rate" scenes of prompt 334, until a phone pass has rendered them.
    func testEveryRenderCheckSceneIsGatedOnAPhone() {
        let ungated = StudioGoldenScene.all.filter { !$0.gatedOnDevice }.map(\.id)
        XCTAssertEqual(ungated, ["share-hr", "share-hr-top"], "scenes measured but not gated on a phone")
        XCTAssertTrue(StudioGoldenScene.all.contains { $0.id == "hr-tile-transition" })
        XCTAssertTrue(StudioGoldenScene.all.contains { $0.id == "text" })
        let failing = StudioSelfCheck.FrameCheck(
            frame: 3, path: .export, goldenName: "text-f003.png", outcome: .missingGolden, actualPNG: nil, diffPNG: nil)
        XCTAssertEqual(StudioSelfCheck.status(frames: [failing], expectedFrames: 1, gated: true).word, "fail")
        var both = [failing, failing]
        both[1] = StudioSelfCheck.FrameCheck(frame: 3, path: .preview, goldenName: "text-f003.png",
                                             outcome: .missingGolden, actualPNG: nil, diffPNG: nil)
        let measured = StudioSelfCheck.status(frames: both, expectedFrames: 1, gated: false)
        XCTAssertEqual(measured, .measured("not gated on this machine yet; 2 of 2 frames over its limits"))
        XCTAssertEqual(StudioSelfCheck.status(frames: [failing], expectedFrames: 1, gated: false).word, "fail",
                       "a missing frame still fails")
        XCTAssertEqual(StudioSelfCheck.status(frames: [], expectedFrames: 1, error: "boom", gated: false), .failed("boom"))
        let results = [StudioSelfCheck.SceneResult(id: "cut", title: "Cut", status: .passed),
                       StudioSelfCheck.SceneResult(id: "text", title: "Text", status: measured)]
        let summary = StudioSelfCheck.summary(results)
        XCTAssertTrue(summary.allPassed, "a measured scene does not fail the check")
        XCTAssertEqual(summary.line, "1 passed, 0 failed, 1 measured, not gated")
        let report = StudioSelfCheck.report(header: [], machine: .device, results: results, timing: nil)
        XCTAssertTrue(report.contains("measured text — not gated on this machine yet; 2 of 2 frames over its limits"), report)
    }

    // MARK: Climb tags

    func testAClimbTagsTextIsComposedLikeTheEditor() {
        var tag = OverlayItem(kind: .climbName, content: "Pinch Me · V5 · 40°", showsAttempt: true, attemptNumber: 2)
        XCTAssertEqual(StudioRenderPlan.renderedContent(tag), "Pinch Me · V5 · 40°\nAttempt 2")
        tag.showsSetter = true
        XCTAssertEqual(StudioRenderPlan.renderedContent(tag, setter: "jdoe"), "Pinch Me · V5 · 40° · by jdoe\nAttempt 2")
        tag.showsSetter = false
        XCTAssertEqual(StudioRenderPlan.renderedContent(tag, setter: "jdoe"), "Pinch Me · V5 · 40°\nAttempt 2",
                       "the setter only when it is switched on")
        let text = OverlayItem(kind: .text, content: "Attempt", showsAttempt: true, attemptNumber: 2)
        XCTAssertEqual(StudioRenderPlan.renderedContent(text), "Attempt", "other overlays are unchanged")
    }

    func testTheGoldenAndReferenceScenesComposeTheTagLikeTheEditor() throws {
        let tags = try XCTUnwrap(StudioGoldenScene.all.first { $0.id == "climb-tags" })
        XCTAssertEqual(tags.renderedOverlays().map(\.content),
                       ["Pinch Me · V5 · 40°\nAttempt 2", "Blue Crux\n6c · 40°\nAttempt 3"])
        let reference = try XCTUnwrap(StudioOverlayReference.scenes.first { $0.id == "ref-climb-tag" })
        XCTAssertEqual(reference.renderedOverlays(false).map(\.content), ["Pinch Me · V5 · 40°"],
                       "the committed capture had the raw text")
    }
}
