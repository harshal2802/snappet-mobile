#if DEBUG
import Foundation

/// The decisions of the Studio render check (prompt 304): which tolerance a comparison gets, what
/// a scene's frames add up to, and the text of the report. The golden-frame unit tests and the
/// debug screen both use them, so the two cannot disagree about what "pass" means. Foundation only.
enum StudioSelfCheck {

    /// How a frame was made.
    enum RenderPath: String, CaseIterable, Sendable {
        /// Written to a file by the export session and read back from the file.
        case export
        /// Drawn by the compositor for the preview's video composition, with no file in between.
        case preview

        var label: String { self == .export ? "Export" : "Preview" }
    }

    /// Where the frame was rendered. The golden images are recorded on the simulator.
    enum Machine: String, Sendable {
        case simulator, device
        var label: String { self == .simulator ? "Simulator" : "Device" }
    }

    /// The tolerance for one comparison. Measured values and the reasons are in
    /// `pdd/context/decisions.md` (2026-11-25, prompt 304; device: 2026-11-28, prompt 327).
    ///
    /// - Simulator, export: the golden images were made this way. Two runs on one Mac gave the
    ///   same bytes, so this only leaves room for another Mac's encoder. A region's mean colour
    ///   may be 3 levels off: a filter at 0.7 for 1 moves it by 4, a dropped filter by 9 or more,
    ///   an opacity a tenth off by 8, a dissolve a tenth off by 17.
    /// - Simulator, preview: the same frame without the export's H.264 pass. Measured against the
    ///   export frames over every scene: brightness up to 25 apart on single pixels, averaged
    ///   colour up to 18, a region's mean colour up to 4.2 (where a colour edge crosses it).
    /// - Device: another encoder and decoder made the source files and the export, and another
    ///   GPU drew the frames. Measured on an iPhone 13 Pro Max (iOS 27.2.1), three runs, every
    ///   scene: brightness up to 31 on single pixels, averaged colour up to 17 (export) and 19
    ///   (preview), a region's mean colour up to 15.7 where the golden image has a colour edge
    ///   (the phone places colour differently along it) and up to 4.0 where it is flat.
    ///   Brightness and colour are the largest measured × 1.25, so no measured pixel counts as
    ///   differing; that lets one square be held to 5 %, under the 6.25 % of a line one pixel
    ///   wide across it (an element one pixel out of place). Edge squares get the largest
    ///   measured mean × 1.25; flat squares get 6, the simulator preview's own limit (4.0 × 1.5:
    ///   the scenes that passed did not save their frames, so their flat squares are not known).
    ///   At an edge the phone moves colour, not brightness (a square's mean brightness at most
    ///   3.0 off), so every square's mean brightness is held to 4: that is what catches a
    ///   picture-in-picture a tenth too faint, whose every square is an edge square.
    static func tolerance(for path: RenderPath, on machine: Machine) -> StudioGoldenTolerance {
        switch (machine, path) {
        case (.simulator, .export):
            return StudioGoldenTolerance(luma: 10, chroma: 8, maxFraction: 0.002, maxCellFraction: 0.06, mean: 3)
        case (.simulator, .preview):
            return StudioGoldenTolerance(luma: 24, chroma: 22, maxFraction: 0.005, maxCellFraction: 0.10, mean: 6)
        case (.device, .export):
            return StudioGoldenTolerance(luma: 39, chroma: 22, maxFraction: 0.005, maxCellFraction: 0.05,
                                         mean: 6, edgeMean: 20, brightnessMean: 4)
        case (.device, .preview):
            return StudioGoldenTolerance(luma: 39, chroma: 24, maxFraction: 0.005, maxCellFraction: 0.05,
                                         mean: 6, edgeMean: 20, brightnessMean: 4)
        }
    }

    // MARK: Results

    /// One frame of one scene, compared (or not) with its golden image.
    struct FrameCheck: Identifiable, Sendable {
        enum Outcome: Equatable, Sendable {
            case compared(StudioGoldenCompare.Result)
            /// No golden image with this name is in the app.
            case missingGolden
        }
        let frame: Int
        let path: RenderPath
        let goldenName: String
        let outcome: Outcome
        /// PNG data for the screen: the rendered frame, and where it differs.
        var actualPNG: Data?
        var diffPNG: Data?

        var id: String { "\(path.rawValue)-\(frame)" }
        var passed: Bool {
            if case .compared(let result) = outcome { return result.passed }
            return false
        }
        var line: String {
            let what: String
            switch outcome {
            case .compared(let result): what = (result.passed ? "pass — " : "FAIL — ") + result.summary
            case .missingGolden: what = "FAIL — no golden image \(goldenName)"
            }
            return "frame \(frame) (\(path.rawValue)): \(what)"
        }
    }

    enum Status: Equatable, Sendable {
        case passed
        case failed(String)
        case skipped(String)
        /// Rendered and compared, its numbers reported, but not a pass or a fail (prompt 310):
        /// a scene with no limits set for this machine yet. The reason says what it measured.
        case measured(String)

        /// The word the screen and the report show, and the UI test reads.
        var word: String {
            switch self {
            case .passed: return "pass"
            case .failed: return "fail"
            case .skipped: return "skipped"
            case .measured: return "measured"
            }
        }
    }

    struct SceneResult: Identifiable, Sendable {
        let id: String
        let title: String
        let status: Status
        var frames: [FrameCheck] = []
        /// How long the scene took to render and compare.
        var seconds: Double = 0

        /// The largest differences over the scene's frames on one path; `nil` when no frame of
        /// that path was compared.
        func worst(_ path: RenderPath) -> Worst? {
            var worst = Worst()
            var any = false
            for check in frames where check.path == path {
                guard case .compared(let result) = check.outcome, result.sizeMatches else { continue }
                any = true
                worst.luma = max(worst.luma, result.maxLuma)
                worst.chroma = max(worst.chroma, result.maxChroma)
                worst.fraction = max(worst.fraction, result.fraction)
                worst.cellFraction = max(worst.cellFraction, result.cellFraction)
                worst.mean = max(worst.mean, result.maxMean)
                worst.flatMean = max(worst.flatMean, result.maxFlatMean)
                worst.edgeMean = max(worst.edgeMean, result.maxEdgeMean)
                worst.brightnessMean = max(worst.brightnessMean, result.maxBrightnessMean)
            }
            return any ? worst : nil
        }
    }

    /// The largest value of each measure over a set of frames. These are what was measured,
    /// whatever the tolerance: the numbers a tolerance is set from.
    struct Worst: Equatable, Sendable {
        var luma = 0
        var chroma = 0
        /// The share of the frame over the tolerance's brightness or colour limit.
        var fraction = 0.0
        var cellFraction = 0.0
        var mean = 0.0
        /// `mean` over the squares where the golden image is flat, and where it has an edge.
        var flatMean = 0.0
        var edgeMean = 0.0
        /// The largest difference of one square's mean brightness.
        var brightnessMean = 0.0

        var line: String {
            "brightness \(luma), colour \(chroma), frame \(StudioGoldenCompare.Result.percent(fraction)), "
                + "one region \(StudioGoldenCompare.Result.percent(cellFraction)), "
                + "region mean \(StudioGoldenCompare.Result.decimal(mean)) "
                + "(flat \(StudioGoldenCompare.Result.decimal(flatMean)), "
                + "at an edge \(StudioGoldenCompare.Result.decimal(edgeMean))), "
                + "region brightness \(StudioGoldenCompare.Result.decimal(brightnessMean))"
        }
    }

    /// What a scene's frames add up to. A render error fails the scene. A scene with no frames
    /// did not check anything, so it fails too. Otherwise every frame on every path must pass.
    ///
    /// `gated: false` (a scene whose phone limits are not set yet, `StudioGoldenScene.gatedOnDevice`;
    /// none today: text, stickers and climb tags were measured this way until prompt 319's fourth pass,
    /// the heart-rate tile's two scenes until the fifth): a scene that rendered every frame is `measured`, with how many frames are
    /// over today's limits; a render error or a missing frame still fails it.
    static func status(frames: [FrameCheck], expectedFrames: Int, error: String? = nil,
                       gated: Bool = true) -> Status {
        if let error { return .failed(error) }
        guard !frames.isEmpty else { return .failed("no frame was rendered") }
        let failing = frames.filter { !$0.passed }
        if !gated {
            let wanted = expectedFrames * RenderPath.allCases.count
            guard frames.count == wanted else { return .failed("\(frames.count) of \(wanted) frames were checked") }
            return .measured("not gated on this machine yet; \(failing.count) of \(frames.count) frames over its limits")
        }
        if let first = failing.first {
            return .failed(failing.count == 1 ? first.line : "\(failing.count) frames differ; first: \(first.line)")
        }
        let wanted = expectedFrames * RenderPath.allCases.count
        guard frames.count == wanted else {
            return .failed("\(frames.count) of \(wanted) frames were checked")
        }
        return .passed
    }

    /// The result of a placeholder scene.
    static func skipped(_ scene: StudioGoldenScene) -> SceneResult {
        SceneResult(id: scene.id, title: scene.title, status: .skipped(scene.pendingReason ?? "not rendered"))
    }

    struct Summary: Equatable, Sendable {
        let passed: Int, failed: Int, skipped: Int
        /// Scenes measured but not gated (`Status.measured`).
        var measured = 0

        /// True when something was checked and nothing failed.
        var allPassed: Bool { failed == 0 && passed > 0 }
        var line: String {
            var parts = ["\(passed) passed", "\(failed) failed"]
            if measured > 0 { parts.append("\(measured) measured, not gated") }
            if skipped > 0 { parts.append("\(skipped) skipped") }
            return parts.joined(separator: ", ")
        }
    }

    static func summary(_ results: [SceneResult]) -> Summary {
        var passed = 0, failed = 0, skipped = 0, measured = 0
        for result in results {
            switch result.status {
            case .passed: passed += 1
            case .failed: failed += 1
            case .skipped: skipped += 1
            case .measured: measured += 1
            }
        }
        return Summary(passed: passed, failed: failed, skipped: skipped, measured: measured)
    }

    // MARK: The timed export

    struct Timing: Equatable, Sendable {
        /// The exported video's length and size.
        var outputSeconds: Double
        var width: Int
        var height: Int
        /// Wall-clock time of the export session alone.
        var exportSeconds: Double
        /// The app's memory just before the export, and the most it reached during it.
        var baselineBytes: UInt64
        var peakBytes: UInt64
        var fileBytes: UInt64

        /// Output seconds rendered per second of waiting.
        var speed: Double { exportSeconds > 0 ? outputSeconds / exportSeconds : 0 }
        var addedBytes: UInt64 { peakBytes > baselineBytes ? peakBytes - baselineBytes : 0 }

        var lines: [String] {
            ["\(format(outputSeconds, 1)) s at \(width)×\(height) exported in \(format(exportSeconds, 2)) s "
                + "(\(format(speed, 1))× real time)",
             "Peak memory \(megabytes(peakBytes)) MB (\(megabytes(addedBytes)) MB above the \(megabytes(baselineBytes)) MB before the export)",
             "File \(megabytes(fileBytes)) MB"]
        }
    }

    static func megabytes(_ bytes: UInt64) -> String { format(Double(bytes) / 1_048_576, 1) }

    static func format(_ value: Double, _ digits: Int) -> String {
        String(format: "%.\(digits)f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    // MARK: Report

    /// Under the device tolerances in the report: where they come from, and what to do on a fail.
    static let deviceToleranceNote = "The device tolerances were measured on an iPhone 13 Pro Max (iOS 27.2.1, "
        + "prompt 327). If a scene fails, look at its difference pictures before changing a number."

    /// The plain-text report behind "Copy report". `header` is whatever identifies the run (the
    /// device, the system version, the build); it is passed in so this stays a pure function.
    static func report(header: [String], machine: Machine, results: [SceneResult],
                       timing: Timing?, timingError: String? = nil) -> String {
        var lines = ["Snappet Studio render check"]
        lines += header
        let summary = summary(results)
        lines.append("Result: \(summary.allPassed ? "PASS" : "FAIL") — \(summary.line)")
        for path in RenderPath.allCases {
            let t = tolerance(for: path, on: machine)
            lines.append("Tolerance, \(path.rawValue) on \(machine.rawValue): brightness \(t.luma), colour \(t.chroma), "
                + "frame \(StudioGoldenCompare.Result.percent(t.maxFraction)), "
                + "one region \(StudioGoldenCompare.Result.percent(t.maxCellFraction)), "
                + "region mean \(StudioGoldenCompare.Result.decimal(t.mean))"
                + (t.edgeMean.map { ", at an edge \(StudioGoldenCompare.Result.decimal($0))" } ?? "")
                + (t.brightnessMean.map { ", region brightness \(StudioGoldenCompare.Result.decimal($0))" } ?? ""))
        }
        if machine == .device {
            lines.append(deviceToleranceNote)
        }
        lines.append("")
        for result in results {
            switch result.status {
            case .passed:
                lines.append("pass     \(result.id) — \(result.frames.count) frames, \(format(result.seconds, 2)) s")
            case .skipped(let reason):
                lines.append("skipped  \(result.id) — \(reason)")
            case .measured(let reason):
                lines.append("measured \(result.id) — \(reason)")
                for frame in result.frames where !frame.passed { lines.append("         \(frame.line)") }
            case .failed(let reason):
                lines.append("FAIL     \(result.id) — \(reason)")
                for frame in result.frames where !frame.passed { lines.append("         \(frame.line)") }
            }
            // What was measured, pass or fail: the largest differences on each path.
            for path in RenderPath.allCases {
                if let worst = result.worst(path) {
                    lines.append("         measured, \(path.rawValue): \(worst.line)")
                }
            }
        }
        lines.append("")
        if let timing {
            lines.append("Timed export")
            lines += timing.lines
        } else if let timingError {
            lines.append("Timed export failed: \(timingError)")
        } else {
            lines.append("Timed export: not run")
        }
        return lines.joined(separator: "\n")
    }
}
#endif
