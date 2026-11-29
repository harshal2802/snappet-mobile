import XCTest

/// Prompt 319, items 14–22 (prompt 309's "Owed on device"): the reel maker's heart rate on real
/// videos in Photos, in the preview and in the exported file.
///
/// `-uiTestSeedStudioDevicePhotos -uiTestStudioDeviceReels` writes five 40 s test videos into Photos
/// (dated February 2001) and seeds three sessions, one day apart, all with the ramp heart rate
/// `bpm = 60 + seconds / 2` where they have one (`StudioDevicePhotosSeed.reelSessions`):
///
/// - "Reel Efforts" (day 0): clips at +60 s (≈ 90–110 bpm) and +200 s (≈ 160–180 bpm), and one at
///   +420 s, two minutes after the heart rate ends at 300 s;
/// - "Reel No Band" (day 1): one clip, no heart rate at all;
/// - "Reel Baked 2x" (day 2): one clip whose row is a "Save to original" at 2× of an 80 s recording
///   (reel time `t` of the clip ↔ second 60 + 2t of the session).
///
/// The test opens the session's highlight reel (item 14, 18) and the month reel from the Clips grid
/// (items 15, 16), reads the scorebug's readings over each placed clip from the app's record
/// (`reelDebug.report`, `ReelHRDebug`), checks them against the ramp, exports, and checks the
/// burned scorebugs equal the preview's. The exported files stay in the app's `tmp/reel-debug/`
/// for the frames to be looked at on the Mac. Opt-in, device only, with the `SnappetDevice` scheme.
final class ReelHRDeviceUITests: StudioDeviceSeedTestCase {
    override var extraArguments: [String] { ["-uiTestStudioDeviceReels"] }
    override var expectedAssetCount: Int { 5 }

    private func ramp(_ seconds: Double) -> Double { 60 + seconds / 2 }
    /// The seeded rows, restated (the test target cannot import the app): key → (offset, capture of media time).
    private struct Clip { let key: String; let offset: Double; let capture: ((Double) -> Double)?; let name: String }
    private let clips: [Clip] = [
        Clip(key: "0@60", offset: 60, capture: { 60 + $0 }, name: "Efforts +60"),
        Clip(key: "0@200", offset: 200, capture: { 200 + $0 }, name: "Efforts +200"),
        Clip(key: "0@420", offset: 420, capture: nil, name: "Efforts +420 (band stopped)"),
        Clip(key: "1@30", offset: 30, capture: nil, name: "No band"),
        Clip(key: "2@60", offset: 60, capture: { 60 + 2 * $0 }, name: "Baked 2x"),
    ]

    func testReelScorebugPerClipInPreviewAndExport() throws {
        // Items 14 and 18: the session's highlight reel.
        openSession(named: "Reel Efforts")
        let generate = app.buttons["generateHighlight"]
        for _ in 0 ..< 6 where !(generate.exists && generate.isHittable) {
            guard guardFront(before: "scroll to Make a Highlight Reel") else { return }
            app.swipeUp()
        }
        sleep(1)   // let the scroll settle: a tap during it is lost
        step("Tap Make a Highlight Reel", screen: "Reel editor") {
            generate.tap()
            if !any("reelDebug.report").waitForExistence(timeout: 8), generate.exists, generate.isHittable {
                generate.tap()   // once more, if the first tap did not open the reel
            }
            waitForPreview(count: 1)
        }
        let session = try checkPreview("session reel", expectClips: ["0@60", "0@200"], noHR: ["0@420"])
        try exportAndCompare(session.runs, placed: session.placed, exports: 1)
        step("Close the reel", screen: "Session detail") {
            let done = app.buttons["Done"].firstMatch
            if done.exists { done.tap() } else { app.swipeDown(velocity: .fast) }
            sleep(1)
            if app.buttons["generateHighlight"].exists == false { app.swipeDown(velocity: .fast) }
        }

        // Items 15 and 16: the month reel (February 2001) from the Clips grid.
        let grid = app.buttons["clips.grid.button"]
        step("Tap the Clips tab", screen: "Clips", until: grid, timeout: 15) { app.tabBars.buttons["Clips"].tap() }
        let monthReel = app.buttons["clips.grid.monthReel"].firstMatch
        step("Tap the grid button", screen: "Clips grid", until: monthReel, timeout: 10) { grid.tap() }
        step("Tap ✦ Make reel (February 2001)", screen: "Reel editor") {
            monthReel.tap()
            waitForPreview(count: 2)
        }
        let month = try checkPreview("month reel", expectClips: ["2@60"], noHR: ["1@30", "0@420"])
        try exportAndCompare(month.runs, placed: month.placed, exports: 2)
    }

    // MARK: Checks

    private struct Placed {
        let clip: Clip
        let start: Double
        let duration: Double
        let startWithin: Double
        let endWithin: Double
    }

    /// Every placed clip of the preview: a clip with heart rate is under exactly one stretch of
    /// scorebug whose readings over it are the ramp at its own capture times; a clip without heart
    /// rate is under none. Returns the preview's stretches.
    private func checkPreview(_ what: String, expectClips: [String], noHR: [String]) throws -> (runs: [Run], placed: [Placed]) {
        let report = try reelReport()
        print("REEL-DEVICE \(what) placements: " + report.placements.map { String(format: "%.2f+%.2f", $0.startSec, $0.durationSec) }.joined(separator: ", "))
        print("REEL-DEVICE \(what) runs: " + report.previewRuns.map { r in
            String(format: "%.2f–%.2f (%d samples, %.1f → %.1f)", r.start, r.end, r.samples.count,
                   r.samples.first?[1] ?? 0, r.samples.last?[1] ?? 0) }.joined(separator: "; "))
        let byID = Dictionary(uniqueKeysWithValues: clips.compactMap { c in seededIDs[c.key].map { ($0, c) } })
        var placed: [Placed] = []
        for p in report.placements {
            guard let clip = byID[p.mediaItemId] else { XCTFail("\(what): a clip the test did not seed: \(p.mediaItemId)"); continue }
            let segment = p.segmentIndex.flatMap { report.segments.indices.contains($0) ? report.segments[$0] : nil }
                ?? report.segments.first { $0.mediaItemId == p.mediaItemId }
            let seg = try XCTUnwrap(segment, "\(what): the segment of \(clip.name)")
            placed.append(Placed(clip: clip, start: p.startSec, duration: p.durationSec,
                                 startWithin: seg.startWithinMedia, endWithin: seg.endWithinMedia))
        }
        var lines: [String] = []
        for p in placed {
            let covering = report.previewRuns.filter { $0.start < p.start + p.duration - 0.05 && $0.end > p.start + 0.05 }
            if let capture = p.clip.capture {
                XCTAssertEqual(covering.count, 1, "\(what): one scorebug over \(p.clip.name), found \(covering.count)")
                guard let run = covering.first else { continue }
                // 0.05 s inside the clip: at a cut, one run holds the outgoing clip's last reading and the
                // incoming clip's first at the same instant.
                let inset = 0.05
                let first = try bpm(in: run.samples, at: p.start + inset - run.start)
                let last = try bpm(in: run.samples, at: p.start + p.duration - inset - run.start)
                let want0 = ramp(capture(p.startWithin + inset)), want1 = ramp(capture(p.endWithin - inset))
                let line = String(format: "%@ at %.2f–%.2f s (media %.2f–%.2f): %.2f → %.2f bpm, ramp %.2f → %.2f",
                                  p.clip.name, p.start, p.start + p.duration, p.startWithin, p.endWithin,
                                  first, last, want0, want1)
                lines.append(line)
                print("REEL-DEVICE \(what): \(line)")
                XCTAssertEqual(first, want0, accuracy: 0.6, "\(what): \(p.clip.name) starts on its own reading")
                XCTAssertEqual(last, want1, accuracy: 0.6, "\(what): \(p.clip.name) ends on its own reading")
            } else {
                let line = String(format: "%@ at %.2f–%.2f s: %d scorebug(s) over it",
                                  p.clip.name, p.start, p.start + p.duration, covering.count)
                lines.append(line)
                print("REEL-DEVICE \(what): \(line)")
                XCTAssertTrue(covering.isEmpty, "\(what): no scorebug over \(p.clip.name)")
            }
        }
        let present = Set(placed.map(\.clip.key))
        for key in expectClips { XCTAssertTrue(present.contains(key), "\(what): the reel uses \(key) — it has \(present.sorted())") }
        for key in noHR where !present.contains(key) { lines.append("\(key): not in this reel") }
        print("REEL-DEVICE \(what) preview:\n  " + lines.joined(separator: "\n  "))
        observed("Read \(what) — " + lines.joined(separator: "; "), screen: "Reel editor")
        return (report.previewRuns, placed)
    }

    private func exportAndCompare(_ preview: [Run], placed: [Placed], exports: Int) throws {
        let export = app.buttons["reelExport"]
        XCTAssertTrue(export.waitForExistence(timeout: 10))
        step("Tap Export", screen: "Reel exported") {
            export.tap()
            let deadline = Date().addingTimeInterval(300)
            while Date() < deadline, (try? reelReport().exports) ?? 0 < exports { sleep(2) }
            _ = app.buttons["reelShare"].waitForExistence(timeout: 120)
        }
        let report = try reelReport()
        XCTAssertEqual(report.exports, exports, "the export ran")
        XCTAssertEqual(report.exportRuns.count, preview.count, "as many burned scorebugs as preview stretches")
        for (a, b) in zip(report.exportRuns, preview) {
            XCTAssertEqual(a.start, b.start, accuracy: 0.05)
            XCTAssertEqual(a.end, b.end, accuracy: 0.05)
            XCTAssertEqual(a.samples.first?[1] ?? 0, b.samples.first?[1] ?? 0, accuracy: 0.01)
            XCTAssertEqual(a.samples.last?[1] ?? 0, b.samples.last?[1] ?? 0, accuracy: 0.01)
        }
        // Prompt 325: at a cut inside a burned stretch the number changes AT the cut. One frame
        // (40 ms) before it the outgoing clip's number, at it and 10 ms after the incoming clip's.
        // (Before, the number of the clip before held until the next of its 60 steps: 109 at 40.5 s
        // where the reading is 160.)
        for run in report.exportRuns {
            guard let steps = run.numberSteps, !steps.isEmpty else { continue }
            func number(at t: Double) -> Double { steps.last { $0[0] <= t + 1e-6 }?[1] ?? steps[0][1] }
            for (outgoing, incoming) in zip(placed, placed.dropFirst())
            where incoming.start > run.start + 0.1 && incoming.start < run.end - 0.1 {
                guard let captureOut = outgoing.clip.capture, let captureIn = incoming.clip.capture else { continue }
                let cut = incoming.start
                let wantIn = ramp(captureIn(incoming.startWithin)), wantOut = ramp(captureOut(outgoing.endWithin))
                let line = String(format: "cut at %.2f s: %.0f at -0.04 s, %.0f at the cut, %.0f at +0.01 s (want %.1f then %.1f)",
                                  cut, number(at: cut - 0.04), number(at: cut), number(at: cut + 0.01), wantOut, wantIn)
                print("REEL-DEVICE export \(exports): \(line)")
                observed("Read export \(exports) — \(line)", screen: "Reel exported")
                // The step before the cut can be up to a run/59 old: its value is from the outgoing clip.
                // Two clips within 1 bpm of each other cannot tell which clip a number is from.
                if abs(wantOut - wantIn) >= 1 {
                    XCTAssertLessThan(abs(number(at: cut - 0.04) - wantOut), abs(number(at: cut - 0.04) - wantIn),
                                      "\(line): the outgoing clip's number before the cut")
                }
                XCTAssertEqual(number(at: cut), wantIn, accuracy: 1.0, "\(line): the incoming clip's number at the cut")
                XCTAssertEqual(number(at: cut + 0.01), wantIn, accuracy: 1.0, "\(line): just after the cut")
            }
        }
        print("REEL-DEVICE export \(exports): \(report.exportRuns.map { String(format: "%.2f–%.2f", $0.start, $0.end) }) "
              + "file \(report.exportedFile ?? "none")")
        observed("Read export \(exports) — burned stretches \(report.exportRuns.count), file \(report.exportedFile ?? "none")",
                 screen: "Reel exported")
    }

    private func waitForPreview(count: Int) {
        let started = Date(), deadline = started.addingTimeInterval(180)
        while Date() < deadline {
            if let r = try? reelReport(), r.previews >= count, !r.placements.isEmpty {
                print(String(format: "REEL-DEVICE preview %d built in %.0f s", count, Date().timeIntervalSince(started)))
                return
            }
            sleep(2)
        }
        print(String(format: "REEL-DEVICE preview %d NOT built after %.0f s (still on Building your reel…)", count, Date().timeIntervalSince(started))); XCTFail("the reel preview was not built in 3 minutes")
    }

    // MARK: The app's record

    private struct Segment: Decodable { let mediaItemId: String; let startWithinMedia: Double; let endWithinMedia: Double }
    private struct Placement: Decodable { let mediaItemId: String; let startSec: Double; let durationSec: Double; let segmentIndex: Int? }
    private struct Run: Decodable { let start: Double; let end: Double; let samples: [[Double]]; let numberSteps: [[Double]]? }
    private struct Report: Decodable {
        let previews: Int
        let segments: [Segment]
        let placements: [Placement]
        let previewRuns: [Run]
        let exports: Int
        let exportRuns: [Run]
        let exportedFile: String?
    }

    private func reelReport() throws -> Report {
        let element = any("reelDebug.report")
        guard element.exists else { throw NSError(domain: "reel", code: 1) }
        return try JSONDecoder().decode(Report.self, from: Data(element.label.utf8))
    }

    private func bpm(in samples: [[Double]], at t: Double) throws -> Double {
        XCTAssertFalse(samples.isEmpty)
        guard let after = samples.firstIndex(where: { $0[0] >= t }) else { return samples.last?[1] ?? 0 }
        guard after > 0 else { return samples[0][1] }
        let a = samples[after - 1], b = samples[after]
        return a[1] + (b[1] - a[1]) * (t - a[0]) / (b[0] - a[0])
    }
}
