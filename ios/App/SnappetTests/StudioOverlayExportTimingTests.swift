import XCTest
import AVFoundation
@testable import Snappet

/// How long a Studio export with text, stickers and a climb tag takes (prompt 310): 20 s at
/// 1080×1920 (four 5 s clips of `StudioGoldenSource.large`) with three texts, two stickers and a
/// climb tag. Run before and after the overlays moved into the compositor; the numbers are in
/// the prompt.
///
/// The full measurement takes minutes on the simulator, so it runs only while the marker file
/// `SnappetTests/GoldenFrames/.timing` exists (as `.record` does for the golden images:
/// `xcodebuild` does not pass the shell's environment to a hosted test). The suite runs the same
/// code on a small scene so it cannot rot.
final class StudioOverlayExportTimingTests: XCTestCase {

    static let markerURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("GoldenFrames/.timing")

    /// The full measurement is asked for: the marker file (on the Mac), or, on a phone, the
    /// `SnappetDeviceUnit` scheme's `SNAPPET_DEVICE_TIMING` (the repo's files are not on the phone).
    static var timingRequested: Bool {
        FileManager.default.fileExists(atPath: markerURL.path)
            || ProcessInfo.processInfo.environment["SNAPPET_DEVICE_TIMING"] == "1"
    }

    /// Four clips of `source` back to back, cut, with the overlays.
    static func overlayScene(source: StudioGoldenSource) -> StudioGoldenScene {
        let clips = (0 ..< 4).map { StudioGoldenScene.clip(source, $0) }
        let total = source.seconds * 4
        let overlays = [
            OverlayItem(kind: .text, content: "REP PR", startSec: 0, endSec: total,
                        position: CGPoint(x: 0.5, y: 0.2)),
            OverlayItem(kind: .text, content: "Second go, a longer line that wraps on the canvas",
                        startSec: total * 0.25, endSec: total * 0.75,
                        position: CGPoint(x: 0.5, y: 0.45), rotationDegrees: 10, opacity: 0.8,
                        colorHex: "#000000", highlightHex: "#FFD60A", bold: false, italic: true),
            OverlayItem(kind: .text, content: "Fade", startSec: 0, endSec: total,
                        position: CGPoint(x: 0.3, y: 0.6),
                        opacityKeyframes: [StudioKeyframe(timeSec: 0, value: 0, easing: .linear),
                                           StudioKeyframe(timeSec: total, value: 1, easing: .linear)]),
            OverlayItem(kind: .sticker, content: "star.fill", startSec: 0, endSec: total,
                        position: CGPoint(x: 0.25, y: 0.3)),
            OverlayItem(kind: .sticker, content: "flame.fill", startSec: 0, endSec: total,
                        position: CGPoint(x: 0.75, y: 0.7), scale: 2, rotationDegrees: -20,
                        colorHex: "#FF9500"),
            OverlayItem(kind: .climbName, content: "Pinch Me · V5 · 40°\nAttempt 2", startSec: 0, endSec: total,
                        position: CGPoint(x: 0.5, y: 0.85), highlightHex: "#000000")]
        return StudioGoldenScene(id: "timed-overlays", title: "Text, stickers and a climb tag",
                                 clips: clips, overlays: overlays)
    }

    private func export(_ source: StudioGoldenSource) async throws -> StudioSelfCheck.Timing {
        let directory = StudioGoldenRenderer.newFixtureDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try StudioGoldenRenderer.makeFixture([source], in: directory)
        return try await StudioGoldenRenderer.timedExport(Self.overlayScene(source: source), fixture: fixture)
    }

    /// The 20 s, 1080×1920 export. Prints its time.
    func testExportTimeWithOverlays() async throws {
        try XCTSkipUnless(Self.timingRequested,
                          "touch SnappetTests/GoldenFrames/.timing to measure")
        let timing = try await export(.large)
        XCTAssertEqual(timing.width, 1080)
        XCTAssertEqual(timing.height, 1920)
        XCTAssertEqual(timing.outputSeconds, 20, accuracy: 0.1)
        print(String(format: "StudioOverlayExportTimingTests: %.0f s at %dx%d with 3 texts, 2 stickers and a tag: "
                     + "export %.2f s (%.2fx real time), peak memory +%.0f MB",
                     timing.outputSeconds, timing.width, timing.height, timing.exportSeconds,
                     timing.outputSeconds / max(0.001, timing.exportSeconds),
                     Double(timing.peakBytes &- min(timing.peakBytes, timing.baselineBytes)) / 1_048_576))
    }

    /// The same code on 4 s at 180×320, in every run of the suite.
    func testTheTimedOverlayExportRuns() async throws {
        let timing = try await export(.portraitA)
        XCTAssertEqual(timing.outputSeconds, 4, accuracy: 0.1)
        XCTAssertGreaterThan(timing.exportSeconds, 0)
        XCTAssertGreaterThan(timing.fileBytes, 0)
    }
}
