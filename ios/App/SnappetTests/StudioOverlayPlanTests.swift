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
