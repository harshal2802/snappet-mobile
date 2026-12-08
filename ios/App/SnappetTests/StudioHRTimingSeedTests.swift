#if DEBUG
import XCTest
@testable import Snappet

/// The seed behind `StudioHRTimingUITests` (prompt 306): its rows are what a real "Save to
/// original" writes, and each clip's capture time is the one the UI test expects.
final class StudioHRTimingSeedTests: XCTestCase {

    private func rows() -> [StudioHRTimingSeed.Clip: SessionMedia] {
        let made = StudioHRTimingSeed.mediaRows(sessionID: UUID())
        return Dictionary(uniqueKeysWithValues: zip(StudioHRTimingSeed.Clip.allCases, made))
    }

    func testTheUnbakedClipHasNoMap() throws {
        let a = try XCTUnwrap(rows()[.a])
        XCTAssertFalse(a.isBaked)
        XCTAssertNil(a.bakeTimeMap)
        XCTAssertEqual(a.offsetSec, 60)
        XCTAssertEqual(a.durationSec, 10)
        XCTAssertEqual(a.captureClock.captureTime(renditionTime: 4), 64)
    }

    func testTheStartTrimClipMapsRenditionZeroToSourceTwenty() throws {
        let b = try XCTUnwrap(rows()[.b])
        XCTAssertTrue(b.isBaked)
        XCTAssertEqual(b.offsetSec, 200, "a 'Save to original' does not move the offset")
        XCTAssertEqual(b.durationSec, 10, "the rendered length")
        let map = try XCTUnwrap(b.bakeTimeMap)
        XCTAssertTrue(map.isRevertible)
        XCTAssertNil(map.revertsTo)
        XCTAssertEqual(map.segments, [.init(renditionStartSec: 0, sourceStartSec: 20, speed: 1)])
        XCTAssertEqual(map.renditionDurationSec, 10, accuracy: 1e-9)
        XCTAssertEqual(b.captureClock.captureTime(renditionTime: 0), 220)
        XCTAssertEqual(b.captureClock.captureTime(renditionTime: 4), 224)
        // What the revert check would do with "no edited video": back to the recording.
        XCTAssertEqual(ClipBakePlan.revertFinding(map: map), .backToRecording)
    }

    func testTheDoubleSpeedClipMapsRenditionTimeToTwiceTheSourceTime() throws {
        let c = try XCTUnwrap(rows()[.c])
        XCTAssertTrue(c.isBaked)
        XCTAssertEqual(c.offsetSec, 120)
        XCTAssertEqual(c.durationSec, 10)
        let map = try XCTUnwrap(c.bakeTimeMap)
        XCTAssertTrue(map.isRevertible)
        XCTAssertEqual(map.segments, [.init(renditionStartSec: 0, sourceStartSec: 0, speed: 2)])
        XCTAssertEqual(map.renditionDurationSec, 10, accuracy: 1e-9)
        XCTAssertEqual(c.captureClock.captureTime(renditionTime: 4), 128)
        let window = c.captureClock.captureWindow(renditionStart: 0, renditionEnd: 10)
        XCTAssertEqual(window.start, 120)
        XCTAssertEqual(window.span, 20, accuracy: 1e-9)
    }

    /// Prompt 326: D's recording is the generated video itself, 4 s trimmed off its start. A 2 s
    /// start trim on the baked video is second 6 of the recording after a revert.
    func testTheRevertClipIsAStartTrimOfTheGeneratedVideo() throws {
        let d = try XCTUnwrap(rows()[.d])
        XCTAssertTrue(d.isBaked)
        XCTAssertEqual(d.offsetSec, 30)
        XCTAssertEqual(d.durationSec, StudioHRTimingSeed.videoSeconds)
        let map = try XCTUnwrap(d.bakeTimeMap)
        XCTAssertEqual(map.segments, [.init(renditionStartSec: 0, sourceStartSec: 4, speed: 1)])
        XCTAssertEqual(ClipBakePlan.revertFinding(map: map), .backToRecording)
        XCTAssertEqual(d.captureClock.captureTime(renditionTime: 2), 36)
        let t = ClipBakePlan.trimAfterRevert(trimStart: 2, trimEnd: nil, bakedMap: map,
                                             bakedLengthSec: d.durationSec,
                                             restoredLengthSec: StudioHRTimingSeed.videoSeconds)
        XCTAssertEqual(t, .init(trimStart: 6, trimEnd: nil, fit: .kept))
        // the simulated revert is off for every identifier until the UI test asks
        XCTAssertNil(StudioHRTimingDebug.shared.simulatedRevert(of: d.localIdentifier))
    }

    func testTheRampNamesItsSecondAndCoversEveryClipsWindow() {
        let series = StudioHRTimingSeed.rampSeries()
        XCTAssertEqual(series.first?.bpm, 60)
        XCTAssertEqual(series.last?.t, StudioHRTimingSeed.sessionSeconds)
        XCTAssertTrue(zip(series, series.dropFirst()).allSatisfy { $0.bpm < $1.bpm }, "strictly rising")
        XCTAssertEqual(StudioHRTimingSeed.rampBPM(at: 220), 170)
        // Clip B's window with the default 30 s tail ends at 260 s.
        XCTAssertGreaterThanOrEqual(StudioHRTimingSeed.sessionSeconds,
                                    200 + 20 + StudioHRTimingSeed.videoSeconds + HRClipWindow.defaultTailSec)
    }

    func testOnlySeededIdentifiersResolveToTheGeneratedVideo() async {
        let real = await StudioHRTimingSeed.asset(forLocalIdentifier: "3F2A1B0C-1234-4D5E-8F90-ABCDEF012345/L0/001")
        XCTAssertNil(real, "a Photos identifier is never answered by the seed")
        let bundled = await StudioHRTimingSeed.asset(forLocalIdentifier: "uitest-bundled://recap-uitest-clip.mov")
        XCTAssertNil(bundled)
        let seeded = await StudioHRTimingSeed.asset(forLocalIdentifier: StudioHRTimingSeed.Clip.b.localIdentifier)
        let seconds = try? await seeded?.load(.duration).seconds
        XCTAssertEqual(seconds ?? 0, StudioHRTimingSeed.videoSeconds, accuracy: 0.05)
    }

    /// Prompt 331: the seed saves a feed default unlike the built-in (hero at the top), so the UI test
    /// sees the Studio's tile start from it; hero keeps the tile the timing tests were written for.
    func testTheSeedsFeedDefaultIsAHeroCardAtTheTop() {
        let style = StudioHRTimingSeed.feedOverlayStyle
        XCTAssertEqual(style.hrTile.template, .hero)
        XCTAssertEqual(style.hrEdge, .top)
        XCTAssertNotEqual(style.hrTile.template, ClipOverlayStyle.builtIn.hrTile.template)
    }

    func testNothingIsRecordedOnALaunchWithoutTheSeedArgument() {
        XCTAssertFalse(StudioHRTimingSeed.isActive)
        let before = StudioHRTimingDebug.shared.current
        StudioHRTimingDebug.shared.exportPlaced([PlacedClipHR(startSec: 0, durationSec: 1, samples: [])])
        StudioHRTimingDebug.shared.probed("x", BakedAssetProbe(hasEditedRendition: false, currentDuration: 1))
        StudioHRTimingDebug.shared.checked(rows: 1, answered: true, reverted: 1, seconds: 0)
        XCTAssertEqual(StudioHRTimingDebug.shared.current, before)
    }
}
#endif
