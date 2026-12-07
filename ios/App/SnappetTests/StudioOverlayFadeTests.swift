import XCTest
import SwiftData
@testable import Snappet

/// Prompt 330: the one-tap Fade in / Fade out of a text, sticker or climb tag. The pure rule
/// (`StudioOverlayFade`), the editor's toggle, the render plan's opacity (the compositor draws
/// with it in the preview and the export), the stored field's migration, and one undo step per
/// tap in the view model. The pixels are in `StudioGoldenFrameTests.testTheFadeInButtonDrawsTheKeyframedFade`.
final class StudioOverlayFadeTests: XCTestCase {

    private let canvas = CGSize(width: 1080, height: 1920)

    private func layer(_ overlay: OverlayItem, total: Double = 10) throws -> StudioRenderPlan.OverlayLayer {
        try XCTUnwrap(StudioRenderPlan.overlayLayer(overlay, canvas: canvas, totalDuration: total))
    }

    private func snapshot(_ overlays: [OverlayItem]) -> StudioProjectSnapshot {
        StudioProjectSnapshot(title: "T", aspectRaw: "portrait9x16", backgroundRaw: "black",
                              clips: [], transitions: [], overlays: overlays, audioTracks: [])
    }

    // MARK: The rule

    func testLengthsAreKeptWhenTheyFitAndShortenedInProportionWhenNot() {
        var l = StudioOverlayFade.lengths(fadeIn: 0.5, fadeOut: 0.5, windowSec: 3)
        XCTAssertEqual(l.fadeIn, 0.5); XCTAssertEqual(l.fadeOut, 0.5)
        l = StudioOverlayFade.lengths(fadeIn: 0.5, fadeOut: nil, windowSec: 3)
        XCTAssertEqual(l.fadeIn, 0.5); XCTAssertEqual(l.fadeOut, 0)
        // Both on a 0.6 s window: they meet in the middle.
        l = StudioOverlayFade.lengths(fadeIn: 0.5, fadeOut: 0.5, windowSec: 0.6)
        XCTAssertEqual(l.fadeIn, 0.3, accuracy: 1e-9); XCTAssertEqual(l.fadeOut, 0.3, accuracy: 1e-9)
        // In proportion, not halves.
        l = StudioOverlayFade.lengths(fadeIn: 1, fadeOut: 0.5, windowSec: 1)
        XCTAssertEqual(l.fadeIn, 2.0 / 3, accuracy: 1e-9); XCTAssertEqual(l.fadeOut, 1.0 / 3, accuracy: 1e-9)
        // One fade longer than the window: the whole window.
        l = StudioOverlayFade.lengths(fadeIn: nil, fadeOut: 2, windowSec: 0.4)
        XCTAssertEqual(l.fadeOut, 0.4, accuracy: 1e-9)
        // Nonsense is none.
        l = StudioOverlayFade.lengths(fadeIn: -1, fadeOut: .nan, windowSec: 3)
        XCTAssertEqual(l.fadeIn, 0); XCTAssertEqual(l.fadeOut, 0)
        l = StudioOverlayFade.lengths(fadeIn: 0.5, fadeOut: 0.5, windowSec: 0)
        XCTAssertEqual(l.fadeIn, 0); XCTAssertEqual(l.fadeOut, 0)
    }

    func testTheEnvelopeRampsUpFromTheStartAndDownToTheEnd() {
        func e(_ t: Double) -> Double {
            StudioOverlayFade.envelope(at: t, start: 1, end: 4, fadeIn: 0.5, fadeOut: 1)
        }
        XCTAssertEqual(e(0.5), 0, "before the window: the fade in's start")
        XCTAssertEqual(e(1), 0)
        XCTAssertEqual(e(1.25), 0.5, accuracy: 1e-9)
        XCTAssertEqual(e(1.5), 1)
        XCTAssertEqual(e(2.5), 1)
        XCTAssertEqual(e(3), 1)
        XCTAssertEqual(e(3.5), 0.5, accuracy: 1e-9)
        XCTAssertEqual(e(4), 0)
        XCTAssertEqual(e(5), 0, "after the window: the fade out's end")
        XCTAssertEqual(StudioOverlayFade.envelope(at: 2, start: 1, end: 4, fadeIn: 0, fadeOut: 0), 1, "no fades")
        XCTAssertEqual(StudioOverlayFade.envelope(at: .nan, start: 1, end: 4, fadeIn: 0.5, fadeOut: 0), 0)
    }

    func testOnlyTextStickersAndTagsFade() {
        XCTAssertTrue(StudioOverlayFade.supports(.text))
        XCTAssertTrue(StudioOverlayFade.supports(.sticker))
        XCTAssertTrue(StudioOverlayFade.supports(.climbName))
        XCTAssertFalse(StudioOverlayFade.supports(.video))
    }

    // MARK: The editor

    func testATapTurnsAFadeOnAndASecondTapTurnsItOff() {
        let ov = OverlayItem(kind: .text, content: "Hi", endSec: 3)
        var s = snapshot([ov])
        s = StudioProjectEditor.toggleOverlayFade(s, id: ov.id, edge: .fadeIn)
        XCTAssertEqual(s.overlays[0].fadeInSec, StudioOverlayFade.defaultSec)
        XCTAssertNil(s.overlays[0].fadeOutSec, "the other edge is its own switch")
        s = StudioProjectEditor.toggleOverlayFade(s, id: ov.id, edge: .fadeOut)
        XCTAssertEqual(s.overlays[0].fadeOutSec, StudioOverlayFade.defaultSec)
        s = StudioProjectEditor.toggleOverlayFade(s, id: ov.id, edge: .fadeIn)
        XCTAssertNil(s.overlays[0].fadeInSec)
        XCTAssertEqual(s.overlays[0].fadeOutSec, StudioOverlayFade.defaultSec)
        XCTAssertTrue(StudioOverlayFade.isOn(s.overlays[0], .fadeOut))
        XCTAssertFalse(StudioOverlayFade.isOn(s.overlays[0], .fadeIn))
    }

    func testAFadeLeavesTheKeyframesAndTheOpacityAlone() {
        let keys = [StudioKeyframe(timeSec: 1, value: 1, easing: .linear),
                    StudioKeyframe(timeSec: 2, value: 0.3, easing: .linear)]
        let ov = OverlayItem(kind: .sticker, content: "star.fill", endSec: 3, opacity: 0.8, opacityKeyframes: keys)
        var s = snapshot([ov])
        s = StudioProjectEditor.toggleOverlayFade(s, id: ov.id, edge: .fadeIn)
        XCTAssertEqual(s.overlays[0].opacityKeyframes, keys)
        XCTAssertEqual(s.overlays[0].opacity, 0.8)
        s = StudioProjectEditor.clearOverlayOpacityKeyframes(s, id: ov.id)
        XCTAssertTrue(s.overlays[0].opacityKeyframes.isEmpty)
        XCTAssertEqual(s.overlays[0].fadeInSec, StudioOverlayFade.defaultSec, "clearing keyframes keeps the fade")
    }

    func testAPictureInPictureAndAnUnknownIDAreLeftAlone() {
        let pip = OverlayItem(kind: .video, content: "clip")
        let s = snapshot([pip])
        XCTAssertEqual(StudioProjectEditor.toggleOverlayFade(s, id: pip.id, edge: .fadeIn), s)
        XCTAssertEqual(StudioProjectEditor.toggleOverlayFade(s, id: UUID(), edge: .fadeOut), s)
    }

    // MARK: The render plan (what the compositor draws, preview and export)

    func testTheCompositorsOpacityFollowsTheFades() throws {
        let ov = OverlayItem(kind: .text, content: "a", startSec: 2, endSec: 5,
                             fadeInSec: 0.5, fadeOutSec: 0.5)
        let l = try layer(ov)
        XCTAssertEqual(l.fadeInSec, 0.5); XCTAssertEqual(l.fadeOutSec, 0.5)
        XCTAssertEqual(StudioRenderPlan.overlayOpacity(l, at: 1.9), 0)
        XCTAssertEqual(StudioRenderPlan.overlayOpacity(l, at: 2), 0, "invisible on its first frame")
        XCTAssertEqual(StudioRenderPlan.overlayOpacity(l, at: 2.25), 0.5, accuracy: 1e-9)
        XCTAssertEqual(StudioRenderPlan.overlayOpacity(l, at: 3.5), 1)
        XCTAssertEqual(StudioRenderPlan.overlayOpacity(l, at: 4.75), 0.5, accuracy: 1e-9)
        XCTAssertEqual(StudioRenderPlan.overlayOpacity(l, at: 4.99), 0.02, accuracy: 1e-9)
        XCTAssertEqual(StudioRenderPlan.overlayOpacity(l, at: 5), 0)
        // Without fades nothing changes (every existing project).
        let plain = try layer(OverlayItem(kind: .text, content: "a", startSec: 2, endSec: 5, opacity: 0.7))
        XCTAssertEqual(plain.fadeInSec, 0); XCTAssertEqual(plain.fadeOutSec, 0)
        XCTAssertEqual(StudioRenderPlan.overlayOpacity(plain, at: 2), 0.7, accuracy: 1e-9)
    }

    /// The decision of prompt 330: the fade multiplies the overlay's own opacity, keyframed or fixed.
    func testTheFadeMultipliesTheKeyframesAndTheFixedOpacity() throws {
        let fixed = try layer(OverlayItem(kind: .text, content: "a", startSec: 0, endSec: 4, opacity: 0.6,
                                          fadeInSec: 1))
        XCTAssertEqual(StudioRenderPlan.overlayOpacity(fixed, at: 0.5), 0.3, accuracy: 1e-9)
        XCTAssertEqual(StudioRenderPlan.overlayOpacity(fixed, at: 2), 0.6, accuracy: 1e-9)
        let keys = [StudioKeyframe(timeSec: 0, value: 1, easing: .linear),
                    StudioKeyframe(timeSec: 4, value: 0.2, easing: .linear)]
        let keyed = try layer(OverlayItem(kind: .text, content: "a", startSec: 0, endSec: 4,
                                          opacityKeyframes: keys, fadeOutSec: 1))
        // At 3.5 s the keyframes give 0.3, the fade out 0.5.
        XCTAssertEqual(StudioRenderPlan.overlayOpacity(keyed, at: 3.5), 0.15, accuracy: 1e-9)
        XCTAssertEqual(StudioRenderPlan.overlayOpacity(keyed, at: 2), 0.6, accuracy: 1e-9, "the keyframes alone")
    }

    /// The fade is relative to the window it is drawn in: a moved window takes it along, and a
    /// window cut by the end of the timeline fades out at the cut.
    func testTheFadeFollowsTheWindowItIsDrawnIn() throws {
        let moved = try layer(OverlayItem(kind: .text, content: "a", startSec: 6, endSec: 8, fadeInSec: 0.5))
        XCTAssertEqual(StudioRenderPlan.overlayOpacity(moved, at: 6.25), 0.5, accuracy: 1e-9)
        let cut = try layer(OverlayItem(kind: .text, content: "a", startSec: 8, endSec: 12, fadeOutSec: 1), total: 10)
        XCTAssertTrue(cut.reachesEnd)
        XCTAssertEqual(StudioRenderPlan.overlayOpacity(cut, at: 9.5), 0.5, accuracy: 1e-9)
        XCTAssertEqual(StudioRenderPlan.overlayOpacity(cut, at: 8.5), 1)
        // A short window with both fades rises and falls with no jump.
        let short = try layer(OverlayItem(kind: .sticker, content: "star.fill", startSec: 0, endSec: 0.6,
                                          fadeInSec: 0.5, fadeOutSec: 0.5))
        XCTAssertEqual(StudioRenderPlan.overlayOpacity(short, at: 0.3), 1, accuracy: 1e-9)
        XCTAssertEqual(StudioRenderPlan.overlayOpacity(short, at: 0.15), 0.5, accuracy: 1e-9)
        XCTAssertEqual(StudioRenderPlan.overlayOpacity(short, at: 0.45), 0.5, accuracy: 1e-9)
    }

    /// The golden "text" scene's keyframed "Fade in" (0 at 0.2 s → 1 at 0.6 s, linear) and the Fade
    /// in button over a window from 0.2 s with a 0.4 s fade give the same opacity on every frame,
    /// which is why the golden test can compare the button's render with the stored images.
    func testTheFadeInButtonMatchesTheGoldenKeyframedFadeOnEveryFrame() throws {
        let scene = try XCTUnwrap(StudioGoldenScene.all.first { $0.id == "text" })
        let keyed = try XCTUnwrap(scene.overlays.first { $0.content == "Fade in" })
        let button = StudioGoldenFrameTests.fadeButtonVersion(of: keyed)
        let a = try layer(keyed, total: scene.durationSec), b = try layer(button, total: scene.durationSec)
        for frame in 0 ..< 30 {
            let t = Double(frame) / 30
            XCTAssertEqual(StudioRenderPlan.overlayOpacity(b, at: t), StudioRenderPlan.overlayOpacity(a, at: t),
                           accuracy: 1e-9, "frame \(frame)")
        }
    }

    // MARK: Stored

    func testAnOverlayWithoutTheFadeKeysDecodesWithNoFades() throws {
        let json = """
        {"id":"\(UUID().uuidString)","kindRaw":"text","content":"Hi","startSec":0,"endSec":3,\
        "normalizedX":0.5,"normalizedY":0.5,"scale":1,"rotationDegrees":0,"opacity":1,\
        "colorHex":"#FFFFFF","opacityKeyframes":[]}
        """.data(using: .utf8)!
        let ov = try JSONDecoder().decode(OverlayItem.self, from: json)
        XCTAssertNil(ov.fadeInSec)
        XCTAssertNil(ov.fadeOutSec)
        let faded = OverlayItem(kind: .text, content: "Hi", fadeInSec: 0.5, fadeOutSec: 0.75)
        let back = try JSONDecoder().decode(OverlayItem.self, from: JSONEncoder().encode(faded))
        XCTAssertEqual(back, faded)
    }

    // MARK: The view model: one undo step per tap

    @MainActor
    private func makeViewModel() throws -> (StudioEditorViewModel, StudioProject, ModelContainer) {
        let container = try ModelContainer(
            for: Schema(SnappetSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let project = StudioProject(sessionID: UUID(), title: "Fades")
        project.clips = [TimelineClip(sessionMediaID: UUID(), localIdentifier: "A", isPhoto: false,
                                      order: 0, trimStart: 0, trimEnd: nil)]
        container.mainContext.insert(project)
        return (StudioEditorViewModel(project: project, context: container.mainContext), project, container)
    }

    @MainActor
    func testEachFadeTapAndEachKeyframeIsOneUndoStepAndIsSaved() throws {
        let (vm, project, container) = try makeViewModel()
        defer { withExtendedLifetime(container) {} }
        vm.addText("Hello")
        XCTAssertNotNil(vm.selectedOverlay, "a new text is selected")

        vm.toggleSelectedOverlayFade(.fadeIn)
        XCTAssertTrue(vm.selectedOverlayFade(.fadeIn))
        XCTAssertEqual(project.overlays.first?.fadeInSec, StudioOverlayFade.defaultSec, "saved")
        XCTAssertEqual(vm.notice?.text, "Fade in: 0.5 s")
        vm.toggleSelectedOverlayFade(.fadeOut)
        vm.addOverlayKeyframeAtPlayhead()
        XCTAssertEqual(vm.selectedOverlay?.opacityKeyframes.count, 1)
        XCTAssertEqual(vm.notice?.text, "Keyframe at 0:00.0: 100 % opacity")

        vm.undoEdit()
        XCTAssertEqual(vm.selectedOverlay?.opacityKeyframes.count, 0, "one undo takes the keyframe back")
        XCTAssertTrue(vm.selectedOverlayFade(.fadeOut))
        vm.undoEdit()
        XCTAssertFalse(vm.selectedOverlayFade(.fadeOut), "one undo per fade tap")
        XCTAssertTrue(vm.selectedOverlayFade(.fadeIn))
        vm.undoEdit()
        XCTAssertFalse(vm.selectedOverlayFade(.fadeIn))
        XCTAssertNil(project.overlays.first?.fadeInSec, "the undo is saved")
        vm.redoEdit()
        XCTAssertTrue(vm.selectedOverlayFade(.fadeIn))

        vm.toggleSelectedOverlayFade(.fadeIn)          // a second tap: off, its own step
        XCTAssertFalse(vm.selectedOverlayFade(.fadeIn))
        XCTAssertEqual(vm.notice?.text, "Fade in off")
        vm.undoEdit()
        XCTAssertTrue(vm.selectedOverlayFade(.fadeIn))
    }

    /// Review of #518: a keyframe with the playhead outside the overlay's time is refused with the
    /// reason (no edit, no undo step, no haptic); at the window's start it is added.
    @MainActor
    func testAKeyframeOutsideTheOverlaysTimeIsRefusedWithTheReason() throws {
        let (vm, _, container) = try makeViewModel()
        defer { withExtendedLifetime(container) {} }
        vm.addText("Hello")
        let id = try XCTUnwrap(vm.selectedOverlay?.id)
        vm.setOverlayTimeRange(id, start: 1, end: 3)   // the playhead stays at 0
        XCTAssertEqual(vm.currentTime, 0)
        let before = vm.snapshot
        let steps = vm.canUndo
        vm.addOverlayKeyframeAtPlayhead()
        XCTAssertEqual(vm.snapshot, before, "nothing is added")
        XCTAssertEqual(vm.canUndo, steps)
        XCTAssertEqual(vm.notice?.text, "Move the playhead inside the text's time to add a keyframe")
        XCTAssertEqual(vm.notice?.haptic, false, "no success haptic for a refusal")

        vm.setOverlayTimeRange(id, start: 0, end: 3)
        vm.addOverlayKeyframeAtPlayhead()
        XCTAssertEqual(vm.selectedOverlay?.opacityKeyframes.count, 1, "inside its time it is added")
        XCTAssertEqual(vm.notice?.haptic, true)
    }

    /// Review of #518: the notice says the fade length that is drawn, fitted to a short window.
    @MainActor
    func testTheFadeNoticeSaysTheLengthThatIsDrawn() throws {
        let (vm, _, container) = try makeViewModel()
        defer { withExtendedLifetime(container) {} }
        vm.addText("Hello")
        let id = try XCTUnwrap(vm.selectedOverlay?.id)
        vm.setOverlayTimeRange(id, start: 0, end: 0.6)
        vm.toggleSelectedOverlayFade(.fadeIn)
        XCTAssertEqual(vm.notice?.text, "Fade in: 0.5 s", "alone it fits")
        vm.toggleSelectedOverlayFade(.fadeOut)
        XCTAssertEqual(vm.notice?.text, "Fade out: 0.3 s", "both on 0.6 s meet in the middle")
    }

    @MainActor
    func testTheDiamondWithNothingSelectedSaysWhyAndChangesNothing() throws {
        let (vm, _, container) = try makeViewModel()
        defer { withExtendedLifetime(container) {} }
        vm.addText("Hello")
        vm.selectOverlay(nil)
        let before = vm.snapshot
        vm.addOverlayKeyframeAtPlayhead()
        XCTAssertEqual(vm.snapshot, before)
        XCTAssertTrue(vm.notice?.text.hasPrefix("Select a text, sticker or tag first") ?? false)
        vm.clearNotice(try XCTUnwrap(vm.notice?.id))
        XCTAssertNil(vm.notice)
    }

    @MainActor
    func testNoticeTimes() {
        XCTAssertEqual(StudioEditorViewModel.noticeTime(0), "0:00.0")
        XCTAssertEqual(StudioEditorViewModel.noticeTime(1.24), "0:01.2")
        XCTAssertEqual(StudioEditorViewModel.noticeTime(75.06), "1:15.1")
    }
}
