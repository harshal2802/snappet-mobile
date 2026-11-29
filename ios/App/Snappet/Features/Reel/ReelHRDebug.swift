#if DEBUG
import Foundation
import HighlightEngine
import SwiftUI

/// What the reel maker did with heart rate, for the device test of prompt 319 (items 14–22, prompt
/// 309's "Owed on device"). Recorded only on a launch with a Studio seed argument
/// (`StudioHRTimingDebug.isRecording`); read through invisible elements over `ReelView`
/// (`ReelHRDebugView`). On the device seed the exported reel is also copied to
/// `tmp/reel-debug/reel-<n>.mp4`, to be pulled with `devicectl` and looked at frame by frame.
final class ReelHRDebug: @unchecked Sendable {
    static let shared = ReelHRDebug()

    struct Segment: Codable, Equatable, Sendable {
        var mediaItemId: String
        var startWithinMedia: Double
        var endWithinMedia: Double
    }

    struct Placement: Codable, Equatable, Sendable {
        var mediaItemId: String
        var startSec: Double
        var durationSec: Double
        var segmentIndex: Int?
    }

    /// One stretch of the reel with a scorebug: where it is, and its readings (`[t, bpm]`, `t` from
    /// the stretch's start).
    struct Run: Codable, Equatable, Sendable {
        var start: Double
        var end: Double
        var samples: [[Double]]
        /// The burned live number (export only, prompt 325): each step as `[reel second it is put
        /// up, bpm]`, from the tile's segments. `nil` for the preview, which reads every frame.
        var numberSteps: [[Double]]? = nil
    }

    struct Report: Codable, Equatable, Sendable {
        var previews: Int = 0
        var segments: [Segment] = []
        var placements: [Placement] = []
        var previewRuns: [Run] = []
        var exports: Int = 0
        var exportRuns: [Run] = []
        var exportedFile: String?
    }

    private let lock = NSLock()
    private var report = Report()

    var current: Report { lock.withLock { report } }

    func preview(plan: ReelPlan, placements: [ActivityProgressReel.Placement], track: ReelHeartRate.Track?) {
        guard StudioHRTimingDebug.isRecording else { return }
        let segments = plan.segments.map {
            Segment(mediaItemId: $0.mediaItemId, startWithinMedia: Self.r($0.startWithinMedia),
                    endWithinMedia: Self.r($0.endWithinMedia))
        }
        let placed = placements.map {
            Placement(mediaItemId: $0.mediaItemId, startSec: Self.r($0.startSec),
                      durationSec: Self.r($0.durationSec), segmentIndex: $0.segmentIndex)
        }
        let runs = (track?.runs ?? []).map { Run(start: Self.r($0.start), end: Self.r($0.end), samples: Self.points($0.samples)) }
        lock.withLock {
            report.previews += 1
            report.segments = segments
            report.placements = placed
            report.previewRuns = runs
        }
    }

    /// The scorebugs an export burns (`ReelExporter.placedScorebugs`).
    func exported(_ placed: [PlacedClipHR]) {
        guard StudioHRTimingDebug.isRecording else { return }
        let runs = placed.map { p in
            let steps = p.tile?.metrics.first { $0.metric == .bpm }?.segments.map {
                [Self.r(p.startSec + $0.start * p.durationSec), Double($0.reading.value) ?? -1]
            }
            return Run(start: Self.r(p.startSec), end: Self.r(p.startSec + p.durationSec),
                       samples: Self.points(p.samples), numberSteps: steps)
        }
        lock.withLock {
            report.exports += 1
            report.exportRuns = runs
        }
    }

    /// A finished export's file, copied to `tmp/reel-debug/` on the device seed only.
    func exportedFile(_ url: URL) {
        guard StudioDevicePhotosSeed.isActive else { return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("reel-debug", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let n = lock.withLock { report.exports }
        let target = folder.appendingPathComponent("reel-\(n).mp4")
        try? FileManager.default.removeItem(at: target)
        let copied = (try? FileManager.default.copyItem(at: url, to: target)) != nil
        lock.withLock { report.exportedFile = copied ? target.lastPathComponent : "copy failed" }
    }

    private static func r(_ v: Double) -> Double { (v * 1000).rounded() / 1000 }
    private static func points(_ samples: [HRPoint]) -> [[Double]] { samples.map { [r($0.t), r($0.bpm)] } }
}

/// The reel maker's heart-rate record as one invisible element, `reelDebug.report` (JSON), on a
/// launch with a Studio seed argument only.
struct ReelHRDebugView: View {
    var body: some View {
        if StudioHRTimingDebug.isRecording {
            // The record is not observable: read it again every half second.
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                Color.clear
                    .frame(width: 1, height: 1)
                    .allowsHitTesting(false)
                    .accessibilityElement()
                    .accessibilityIdentifier("reelDebug.report")
                    .accessibilityLabel(StudioHRTimingDebugView.json(ReelHRDebug.shared.current))
            }
            .frame(width: 1, height: 1)
        }
    }
}
#endif
