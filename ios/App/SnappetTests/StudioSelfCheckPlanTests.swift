import XCTest
@testable import Snappet

/// The pure decisions of the Studio render check (prompt 304): the fixture pattern, the scene
/// list, the tolerances, the pass / fail roll-up and the report text.
final class StudioSelfCheckPlanTests: XCTestCase {

    // MARK: Fixture pattern

    func testTheBlockMovesAFixedStepEveryFrameAndStartsAgain() {
        // 180 wide: a 30-pixel block, 6 pixels a frame, 151 places to be.
        XCTAssertEqual(StudioGoldenPattern.blockSide(width: 180, height: 320), 30)
        XCTAssertEqual(StudioGoldenPattern.blockStep(width: 180), 6)
        XCTAssertEqual(StudioGoldenPattern.blockOrigin(frame: 0, width: 180, height: 320).x, 0)
        XCTAssertEqual(StudioGoldenPattern.blockOrigin(frame: 17, width: 180, height: 320).x, 102)
        XCTAssertEqual(StudioGoldenPattern.blockOrigin(frame: 25, width: 180, height: 320).x, 150)
        XCTAssertEqual(StudioGoldenPattern.blockOrigin(frame: 26, width: 180, height: 320).x, 5)
        XCTAssertEqual(StudioGoldenPattern.blockOrigin(frame: 17, width: 180, height: 320).y, 145)
        // 320 wide: 10 pixels a frame.
        XCTAssertEqual(StudioGoldenPattern.blockStep(width: 320), 10)
        XCTAssertEqual(StudioGoldenPattern.blockOrigin(frame: 10, width: 320, height: 180).x, 100)
        // No two frames that are next to each other look the same.
        for index in 0 ..< 59 {
            XCTAssertNotEqual(StudioGoldenPattern.blockOrigin(frame: index, width: 180, height: 320).x,
                              StudioGoldenPattern.blockOrigin(frame: index + 1, width: 180, height: 320).x)
        }
    }

    func testAFrameHasFourQuartersAMarkAndTheBlock() {
        let image = StudioGoldenPattern.frame(.portraitA, index: 17)
        func pixel(_ x: Int, _ y: Int) -> [UInt8] { Array(image.rgba[(y * 180 + x) * 4 ..< (y * 180 + x) * 4 + 3]) }
        XCTAssertEqual(pixel(60, 60), [200, 60, 60])
        XCTAssertEqual(pixel(120, 60), [60, 170, 80])
        XCTAssertEqual(pixel(60, 260), [60, 90, 200])
        XCTAssertEqual(pixel(120, 260), [215, 185, 60])
        XCTAssertEqual(pixel(15, 15), [0, 0, 0], "the corner mark")
        XCTAssertEqual(pixel(102, 145), [255, 255, 255], "the block's first pixel")
        XCTAssertEqual(pixel(131, 174), [255, 255, 255], "the block's last pixel")
        XCTAssertEqual(pixel(101, 150), [60, 170, 80], "left of the block")
        XCTAssertEqual(pixel(132, 170), [215, 185, 60], "right of the block")
    }

    func testSourcesHaveDifferentColoursAndEvenSizes() {
        let sources = StudioGoldenSource.golden
        XCTAssertEqual(sources.count, 4)
        var seen: Set<[UInt8]> = []
        for source in sources {
            XCTAssertEqual(source.bufferWidth % 2, 0)
            XCTAssertEqual(source.bufferHeight % 2, 0)
            XCTAssertEqual(source.frameCount, 30)
            for colour in source.palette {
                XCTAssertTrue(seen.insert([colour.r, colour.g, colour.b]).inserted, "\(source) repeats a colour")
            }
        }
        XCTAssertTrue(StudioGoldenSource.rotated.isRotated)
        XCTAssertFalse(sources.contains(.large))
        XCTAssertEqual(StudioGoldenSource.large.frameCount, 150)
    }

    // MARK: Scenes

    func testSceneIDsAndFileNamesAreUnique() {
        let scenes = StudioGoldenScene.all
        XCTAssertEqual(Set(scenes.map(\.id)).count, scenes.count)
        let names = StudioGoldenScene.fileNames
        XCTAssertEqual(Set(names).count, names.count)
        XCTAssertEqual(StudioGoldenScene.all.first { $0.id == "cut" }?.fileName(frame: 29), "cut-f029.png")
        XCTAssertEqual(names.count, 90, "66 + text (5), stickers (1) and climb tags (4) since prompt 310, "
                       + "the heart-rate tile (4) and across a transition (4) since prompt 311, "
                       + "Share with heart rate (4) and its top-edge plain-title look (2) since prompt 334")
    }

    /// The list covers what the compositor draws today.
    func testScenesCoverEveryFilterAndEveryTransition() {
        let rendered = StudioGoldenScene.rendered
        let filters = Set(rendered.flatMap(\.clips).map(\.filter))
        XCTAssertEqual(filters, Set(StudioFilter.allCases))
        XCTAssertTrue(rendered.flatMap(\.clips).contains { $0.adjust != nil && $0.filter == .none })
        let kinds = Set(rendered.flatMap(\.transitions).map(\.kind))
        XCTAssertEqual(kinds, Set(StudioTransitionKind.allCases).subtracting([.none]))
        XCTAssertTrue(rendered.contains { $0.clips.contains { $0.speed != 1 && $0.trimStart > 0 } })
        XCTAssertTrue(rendered.contains { $0.baseFrame != nil && $0.background == .white })
        XCTAssertTrue(rendered.contains { $0.baseFrame != nil && $0.background == .blur && $0.aspect == .square1x1 })
        XCTAssertTrue(rendered.contains { $0.clips.contains { !$0.scaleKeyframes.isEmpty } })
        XCTAssertTrue(rendered.contains { $0.clips.contains { $0.localIdentifier == StudioGoldenSource.rotated.rawValue } })
        XCTAssertTrue(rendered.contains { scene in
            scene.overlays.contains { $0.kind == .video && $0.rotationDegrees != 0 && !$0.opacityKeyframes.isEmpty
                && $0.endSec < scene.durationSec }
        })
    }

    func testEveryFrameIsInsideItsSceneAndEverySourceExists() {
        for scene in StudioGoldenScene.rendered + [StudioGoldenScene.timed] {
            XCTAssertFalse(scene.clips.isEmpty, scene.id)
            for clip in scene.clips { XCTAssertNotNil(StudioGoldenSource(rawValue: clip.localIdentifier), scene.id) }
            for overlay in scene.overlays where overlay.kind == .video {
                XCTAssertNotNil(StudioGoldenSource(rawValue: overlay.content), scene.id)
            }
            let lastFrame = Int((scene.durationSec * 30).rounded()) - 1
            for frame in scene.frames { XCTAssertTrue((0 ... lastFrame).contains(frame), "\(scene.id) frame \(frame)") }
            XCTAssertEqual(Set(scene.frames).count, scene.frames.count, scene.id)
        }
        XCTAssertFalse(StudioGoldenScene.rendered.isEmpty)
        for scene in StudioGoldenScene.rendered { XCTAssertFalse(scene.frames.isEmpty, scene.id) }
    }

    func testSceneLengths() throws {
        func scene(_ id: String) throws -> StudioGoldenScene { try XCTUnwrap(StudioGoldenScene.all.first { $0.id == id }) }
        XCTAssertEqual(try scene("cut").durationSec, 2, accuracy: 1e-9)
        XCTAssertEqual(try scene("trim-speed").durationSec, 1.3, accuracy: 1e-9)
        XCTAssertEqual(try scene("filters").durationSec, 1.8, accuracy: 1e-9)
        XCTAssertEqual(try scene("transition-dissolve").durationSec, 1.4, accuracy: 1e-9)
        XCTAssertEqual(StudioGoldenScene.timed.durationSec, 20, accuracy: 1e-9)
        let overlay = try XCTUnwrap(StudioGoldenScene.timed.overlays.first)
        XCTAssertEqual(overlay.startSec, 2, accuracy: 1e-9)
        XCTAssertEqual(overlay.endSec, 18, accuracy: 1e-9)
        XCTAssertEqual(StudioGoldenScene.timedScene(source: .portraitA, transitionSec: 0.25).durationSec, 4, accuracy: 1e-9)
        XCTAssertTrue(StudioGoldenScene.timed.frames.isEmpty, "the timed export has no golden frames")
    }

    func testPlaceholdersNameThePromptThatFillsThemIn() {
        let pending = StudioGoldenScene.all.filter(\.isPending)
        XCTAssertEqual(pending.map(\.id), ["photo-clip"])
        XCTAssertEqual(pending.first?.pendingReason, StudioGoldenScene.pendingPhotos)
        // Prompts 310 and 311 filled these in.
        for id in ["text", "stickers", "climb-tags", "hr-tile", "hr-tile-transition"] {
            let scene = StudioGoldenScene.all.first { $0.id == id }
            XCTAssertNotNil(scene, id)
            XCTAssertFalse(scene?.isPending ?? true, id)
            XCTAssertFalse(scene?.frames.isEmpty ?? true, id)
        }
        for scene in pending { XCTAssertTrue(scene.frames.isEmpty && scene.clips.isEmpty) }
    }

    func testHeartRateFixtureIsFortySamplesOneASecond() {
        let series = StudioGoldenScene.heartRate
        XCTAssertEqual(series.count, 40)
        XCTAssertEqual(series.map(\.t), (0 ..< 40).map(Double.init))
        XCTAssertEqual(series.first?.bpm, 96)
        XCTAssertEqual(series.map(\.bpm).max(), 172)
        XCTAssertEqual(series.last?.bpm, 112)
    }

    // MARK: Tolerances

    /// The four tolerances, pinned. The simulator's are prompt 304's; the phone's are prompt 327's,
    /// set from three runs on an iPhone 13 Pro Max (`pdd/context/decisions.md`, 2026-11-28).
    func testTheTolerances() {
        XCTAssertEqual(StudioSelfCheck.tolerance(for: .export, on: .simulator),
                       StudioGoldenTolerance(luma: 10, chroma: 8, maxFraction: 0.002, maxCellFraction: 0.06, mean: 3))
        XCTAssertEqual(StudioSelfCheck.tolerance(for: .preview, on: .simulator),
                       StudioGoldenTolerance(luma: 24, chroma: 22, maxFraction: 0.005, maxCellFraction: 0.10, mean: 6))
        XCTAssertEqual(StudioSelfCheck.tolerance(for: .export, on: .device),
                       StudioGoldenTolerance(luma: 39, chroma: 22, maxFraction: 0.005, maxCellFraction: 0.05,
                                             mean: 6, edgeMean: 20, brightnessMean: 4))
        XCTAssertEqual(StudioSelfCheck.tolerance(for: .preview, on: .device),
                       StudioGoldenTolerance(luma: 39, chroma: 24, maxFraction: 0.005, maxCellFraction: 0.05,
                                             mean: 6, edgeMean: 20, brightnessMean: 4))
    }

    /// The phone's limits sit above the largest values measured on it (three runs, every scene;
    /// the region values from the frames the phone saved).
    func testThePhonesLimitsAreAboveWhatThePhoneMeasured() {
        // Brightness, colour, region mean at an edge, where flat, and a region's mean brightness.
        let measured: [StudioSelfCheck.RenderPath: (luma: Int, chroma: Int, edge: Double, flat: Double, bright: Double)] = [
            .export: (31, 17, 15.7, 4.0, 3.0), .preview: (31, 19, 15.4, 3.3, 1.1)]
        for path in StudioSelfCheck.RenderPath.allCases {
            let limit = StudioSelfCheck.tolerance(for: path, on: .device)
            let most = measured[path]!
            // At least a quarter above, so the measured pixels do not count as differing at all.
            XCTAssertGreaterThanOrEqual(Double(limit.luma), 1.25 * Double(most.luma), "\(path)")
            XCTAssertGreaterThanOrEqual(Double(limit.chroma), 1.25 * Double(most.chroma), "\(path)")
            XCTAssertGreaterThanOrEqual(limit.meanAtEdges, 1.25 * most.edge, "\(path)")
            XCTAssertGreaterThanOrEqual(limit.mean, 1.5 * most.flat, "\(path)")
            XCTAssertGreaterThanOrEqual(limit.brightnessMean ?? 0, 1.25 * 3.0, "\(path): the larger path's 3.0")
            XCTAssertGreaterThan(limit.brightnessMean ?? 0, most.bright, "\(path)")
            // A flat square is held to no more than the simulator's preview: a wrong filter or
            // opacity is a flat change.
            XCTAssertLessThanOrEqual(limit.mean, StudioSelfCheck.tolerance(for: .preview, on: .simulator).mean)
            // One square is held under a line one pixel wide across it (16 of 256 pixels).
            XCTAssertLessThan(limit.maxCellFraction, 16.0 / 256)
        }
    }

    /// Whatever the tolerance, the mistakes the goldens are for still fail: the block one frame
    /// out of place, one pixel out of place, and missing.
    func testEveryToleranceStillFailsAOneFrameShiftAOnePixelShiftAndAMissingBlock() {
        let golden = StudioGoldenPattern.frame(.portraitA, index: 17)
        let shifted = StudioGoldenPattern.frame(.portraitA, index: 18)
        let missing = StudioGoldenPattern.background(width: 180, height: 320, palette: StudioGoldenSource.portraitA.palette)
        let at = StudioGoldenPattern.blockOrigin(frame: 17, width: 180, height: 320)
        var onePixel = missing
        onePixel.fill(x: at.x + 1, y: at.y, width: 30, height: 30, r: 255, g: 255, b: 255)
        for machine in [StudioSelfCheck.Machine.simulator, .device] {
            for path in StudioSelfCheck.RenderPath.allCases {
                let tolerance = StudioSelfCheck.tolerance(for: path, on: machine)
                XCTAssertFalse(StudioGoldenCompare.compare(actual: shifted, golden: golden, tolerance: tolerance).passed,
                               "\(machine) \(path): one frame late")
                let pixel = StudioGoldenCompare.compare(actual: onePixel, golden: golden, tolerance: tolerance)
                XCTAssertFalse(pixel.passed, "\(machine) \(path): one pixel to the right — \(pixel.summary)")
                XCTAssertFalse(StudioGoldenCompare.compare(actual: missing, golden: golden, tolerance: tolerance).passed,
                               "\(machine) \(path): no block")
                XCTAssertTrue(StudioGoldenCompare.compare(actual: golden, golden: golden, tolerance: tolerance).passed)
            }
        }
    }

    /// A known gap, pinned so it stays visible (prompt 327 review). The red (200, 60, 60) and
    /// blue (60, 90, 200) quarters meet at y = 160 with almost the same brightness (89.7 and
    /// 91.6). Moving that edge down one pixel changes colour only, along an edge, which is what
    /// the phone itself does, so it passes at the phone's limits. The simulator's catch it.
    func testAOnePixelShiftOfAnEdgeOfSimilarBrightnessPassesOnAPhoneOnly() {
        let golden = StudioGoldenPattern.frame(.portraitA, index: 17)
        var shifted = golden
        shifted.fill(x: 0, y: 160, width: 90, height: 1, r: 200, g: 60, b: 60)
        for path in StudioSelfCheck.RenderPath.allCases {
            let phone = StudioGoldenCompare.compare(actual: shifted, golden: golden,
                                                    tolerance: StudioSelfCheck.tolerance(for: path, on: .device))
            XCTAssertTrue(phone.passed, "\(path): \(phone.summary)")
            XCTAssertLessThan(phone.maxBrightnessMean, 1, "the brightness hardly moves")
            let simulator = StudioGoldenCompare.compare(actual: shifted, golden: golden,
                                                        tolerance: StudioSelfCheck.tolerance(for: path, on: .simulator))
            XCTAssertFalse(simulator.passed, "\(path): \(simulator.summary)")
        }
    }

    /// What the phone does at a colour edge, made by hand: a band 4 pixels wide along the edge
    /// between the red and the green quarter, its colour moved (red +60, green −18) and its
    /// brightness kept — a region's mean is 15 off there, as measured on the phone. The phone's
    /// tolerance lets it through; the same change in a flat part of the green quarter fails,
    /// and fails the simulator's tolerances at the edge too.
    func testThePhonesColourAtAnEdgePassesAndTheSameChangeWhereFlatFails() {
        let golden = StudioGoldenPattern.frame(.portraitA, index: 17)
        func banded(x: Int) -> StudioGoldenImage {
            var image = golden
            for y in 0 ..< 140 {
                for column in x ..< x + 4 {
                    let i = (y * 180 + column) * 4
                    image.rgba[i] = UInt8(min(255, Int(image.rgba[i]) + 60))
                    image.rgba[i + 1] = UInt8(max(0, Int(image.rgba[i + 1]) - 18))
                }
            }
            return image
        }
        let atEdge = banded(x: 90), flat = banded(x: 130)
        for path in StudioSelfCheck.RenderPath.allCases {
            let phone = StudioSelfCheck.tolerance(for: path, on: .device)
            let edge = StudioGoldenCompare.compare(actual: atEdge, golden: golden, tolerance: phone)
            XCTAssertTrue(edge.passed, "\(path): \(edge.summary)")
            XCTAssertEqual(edge.differing, 0, "\(path): under the brightness and colour limits")
            XCTAssertEqual(edge.maxEdgeMean, 15, accuracy: 0.1)
            XCTAssertEqual(edge.maxFlatMean, 0)
            XCTAssertLessThan(edge.maxBrightnessMean, 0.5, "the colour moved, the brightness did not")
            let inside = StudioGoldenCompare.compare(actual: flat, golden: golden, tolerance: phone)
            XCTAssertFalse(inside.passed, "\(path): \(inside.summary)")
            XCTAssertEqual(inside.maxFlatMean, 15, accuracy: 0.1)
            XCTAssertTrue(inside.summary.contains("15.0 where flat (allowed 6.0) at x "), inside.summary)
            let simulator = StudioSelfCheck.tolerance(for: path, on: .simulator)
            XCTAssertFalse(StudioGoldenCompare.compare(actual: atEdge, golden: golden, tolerance: simulator).passed,
                           "\(path): the simulator's tolerance has no room at edges")
        }
    }

    // MARK: Roll-up

    private let tight = StudioGoldenTolerance(luma: 12, chroma: 12, maxFraction: 0.002, maxCellFraction: 0.08, mean: 255)

    private func check(_ frame: Int, _ path: StudioSelfCheck.RenderPath, passes: Bool) -> StudioSelfCheck.FrameCheck {
        let golden = StudioGoldenImage(width: 32, height: 32, r: 10, g: 10, b: 10)
        let actual = passes ? golden : StudioGoldenImage(width: 32, height: 32, r: 200, g: 10, b: 10)
        return .init(frame: frame, path: path, goldenName: "s-f\(frame).png",
                     outcome: .compared(StudioGoldenCompare.compare(actual: actual, golden: golden, tolerance: tight)))
    }

    func testASceneNeedsEveryFrameOnBothPaths() {
        let both = [check(1, .export, passes: true), check(2, .export, passes: true),
                    check(1, .preview, passes: true), check(2, .preview, passes: true)]
        XCTAssertEqual(StudioSelfCheck.status(frames: both, expectedFrames: 2), .passed)
        XCTAssertEqual(StudioSelfCheck.status(frames: Array(both.prefix(2)), expectedFrames: 2),
                       .failed("2 of 4 frames were checked"))
        XCTAssertEqual(StudioSelfCheck.status(frames: [], expectedFrames: 2), .failed("no frame was rendered"))
        XCTAssertEqual(StudioSelfCheck.status(frames: both, expectedFrames: 2, error: "boom"), .failed("boom"))
    }

    func testOneFailingFrameFailsTheSceneAndIsNamed() {
        var frames = [check(1, .export, passes: true), check(1, .preview, passes: false)]
        guard case .failed(let reason) = StudioSelfCheck.status(frames: frames, expectedFrames: 1) else {
            return XCTFail("a differing frame must fail the scene")
        }
        XCTAssertTrue(reason.hasPrefix("frame 1 (preview): FAIL — 1024 of 1024 pixels differ"), reason)

        frames.append(.init(frame: 2, path: .export, goldenName: "s-f002.png", outcome: .missingGolden))
        guard case .failed(let two) = StudioSelfCheck.status(frames: frames, expectedFrames: 1) else {
            return XCTFail("still failing")
        }
        XCTAssertTrue(two.hasPrefix("2 frames differ; first: frame 1 (preview)"), two)
        XCTAssertEqual(frames[2].line, "frame 2 (export): FAIL — no golden image s-f002.png")
        XCTAssertFalse(frames[2].passed)
    }

    func testSummaryCountsAndNeedsSomethingChecked() {
        let passed = StudioSelfCheck.SceneResult(id: "a", title: "A", status: .passed)
        let failed = StudioSelfCheck.SceneResult(id: "b", title: "B", status: .failed("x"))
        let skipped = StudioSelfCheck.skipped(StudioGoldenScene(id: "photo-clip", title: "Photo clip",
                                                               pendingReason: StudioGoldenScene.pendingPhotos))
        XCTAssertEqual(skipped.status, .skipped(StudioGoldenScene.pendingPhotos))
        XCTAssertEqual(StudioSelfCheck.summary([passed, passed, skipped]),
                       .init(passed: 2, failed: 0, skipped: 1))
        XCTAssertTrue(StudioSelfCheck.summary([passed, skipped]).allPassed)
        XCTAssertFalse(StudioSelfCheck.summary([passed, failed, skipped]).allPassed)
        XCTAssertFalse(StudioSelfCheck.summary([skipped]).allPassed, "nothing was checked")
        XCTAssertFalse(StudioSelfCheck.summary([]).allPassed)
        XCTAssertEqual(StudioSelfCheck.summary([passed, failed, skipped]).line, "1 passed, 1 failed, 1 skipped")
        XCTAssertEqual(StudioSelfCheck.summary([passed]).line, "1 passed, 0 failed")
        XCTAssertEqual([passed, failed, skipped].map(\.status.word), ["pass", "fail", "skipped"])
    }

    /// The largest differences over a scene's frames, per path: what a tolerance is set from.
    func testASceneReportsItsLargestDifferencesPerPath() {
        let golden = StudioGoldenImage(width: 32, height: 32, r: 100, g: 100, b: 100)
        func compared(_ frame: Int, _ path: StudioSelfCheck.RenderPath, red: UInt8) -> StudioSelfCheck.FrameCheck {
            let actual = StudioGoldenImage(width: 32, height: 32, r: red, g: 100, b: 100)
            return .init(frame: frame, path: path, goldenName: "s",
                         outcome: .compared(StudioGoldenCompare.compare(actual: actual, golden: golden, tolerance: tight)))
        }
        var result = StudioSelfCheck.SceneResult(id: "s", title: "S", status: .passed)
        result.frames = [compared(1, .export, red: 102), compared(2, .export, red: 105),
                         compared(1, .preview, red: 100),
                         .init(frame: 3, path: .preview, goldenName: "s", outcome: .missingGolden)]
        let export = result.worst(.export)
        XCTAssertEqual(export?.mean, 5)
        XCTAssertEqual(export?.luma, 1, "5 levels of red are 1 of brightness")
        XCTAssertEqual(export?.fraction, 0)
        XCTAssertEqual(result.worst(.preview), StudioSelfCheck.Worst())
        XCTAssertEqual(export?.flatMean, 5, "a one-colour golden is flat everywhere")
        XCTAssertEqual(export?.edgeMean, 0)
        XCTAssertEqual(export?.brightnessMean, 1.1, "5 levels of red move the mean brightness by 1.06")
        XCTAssertEqual(result.worst(.preview)?.line,
                       "brightness 0, colour 0, frame 0.00%, one region 0.00%, region mean 0.0 (flat 0.0, at an edge 0.0), "
                       + "region brightness 0.0")
        XCTAssertNil(StudioSelfCheck.SceneResult(id: "t", title: "T", status: .skipped("x")).worst(.export))
    }

    // MARK: The overlay reference

    func testOverlayReferenceScenesCoverTextStickersATagAndTheTile() {
        let scenes = StudioOverlayReference.scenes
        XCTAssertEqual(scenes.map(\.id), ["ref-text", "ref-sticker", "ref-climb-tag", "ref-hr-tile", "ref-hr-tile-transition"])
        let kinds = Set(scenes.flatMap(\.overlays).map(\.kind))
        XCTAssertEqual(kinds, [.text, .sticker, .climbName])
        XCTAssertEqual(scenes.filter { $0.heartRateTile != nil }.count, 2)
        for scene in scenes {
            XCTAssertFalse(scene.isPending)
            XCTAssertFalse(scene.frames.isEmpty, scene.id)
            XCTAssertTrue(scene.clips.allSatisfy { $0.localIdentifier == StudioGoldenSource.overlayBase.rawValue }, scene.id)
            let lastFrame = Int((scene.durationSec * 30).rounded()) - 1
            for frame in scene.frames { XCTAssertTrue((0 ... lastFrame).contains(frame), "\(scene.id) frame \(frame)") }
        }
        // Not golden scenes: no golden image is expected for them.
        XCTAssertTrue(Set(scenes.map(\.id)).isDisjoint(with: StudioGoldenScene.all.map(\.id)))
        XCTAssertEqual(StudioGoldenSource.overlayBase.bufferWidth, 540)
        XCTAssertEqual(StudioGoldenSource.overlayBase.bufferHeight, 960)
        XCTAssertFalse(StudioGoldenSource.golden.contains(.overlayBase))
        XCTAssertEqual(StudioOverlayReference.fileNames.count, 12)
        XCTAssertEqual(StudioOverlayReference.fileNames.first, "ref-text-f005.png")
        XCTAssertEqual(StudioOverlayReference.fileNames.last, "manifest.json")
    }

    func testOverlayReferenceManifest() throws {
        var sizes: [String: (width: Int, height: Int)] = [:]
        for scene in StudioOverlayReference.scenes { sizes[scene.id] = (540, 960) }
        let manifest = StudioOverlayReference.manifest(machine: .device, device: "iPhone16,1, iOS 18.1",
                                                       capturedAt: "2026-11-25T10:00:00Z", sizes: sizes)
        XCTAssertEqual(manifest.frames.count, 11)
        XCTAssertEqual(manifest.frames.first, .init(scene: "ref-text", title: "Text", frame: 5, timeSec: 5.0 / 30,
                                                    file: "ref-text-f005.png", width: 540, height: 960))
        XCTAssertEqual(manifest.machine, "device")
        XCTAssertEqual(manifest.renderer, StudioOverlayReference.renderer)
        XCTAssertTrue(manifest.note.contains("on a phone"))
        let data = try StudioOverlayReference.encoded(manifest)
        XCTAssertEqual(try JSONDecoder().decode(StudioOverlayReference.Manifest.self, from: data), manifest)
        XCTAssertEqual(try StudioOverlayReference.encoded(manifest), data, "the same manifest is the same bytes")

        // A scene that was not rendered is left out; the simulator's capture says what it is.
        sizes["ref-sticker"] = nil
        let partial = StudioOverlayReference.manifest(machine: .simulator, device: "sim", capturedAt: "t", sizes: sizes)
        XCTAssertEqual(partial.frames.count, 10)
        XCTAssertTrue(partial.note.contains("NOT a reference"))
        XCTAssertEqual(StudioOverlayReference.statusLine(fileCount: 0, machine: .device), "Nothing was saved")
        XCTAssertTrue(StudioOverlayReference.statusLine(fileCount: 12, machine: .device).hasPrefix("12 files saved. Share"))
        XCTAssertTrue(StudioOverlayReference.statusLine(fileCount: 12, machine: .simulator).contains("not a reference"))
    }

    // MARK: Timing and report

    private let timing = StudioSelfCheck.Timing(outputSeconds: 20, width: 1080, height: 1920, exportSeconds: 8,
                                                baselineBytes: 200 * 1_048_576, peakBytes: 452 * 1_048_576,
                                                fileBytes: 31_457_280)

    func testTimingLines() {
        XCTAssertEqual(timing.speed, 2.5, accuracy: 1e-9)
        XCTAssertEqual(timing.addedBytes, 252 * 1_048_576)
        XCTAssertEqual(timing.lines, [
            "20.0 s at 1080×1920 exported in 8.00 s (2.5× real time)",
            "Peak memory 452.0 MB (252.0 MB above the 200.0 MB before the export)",
            "File 30.0 MB"])
        var odd = timing
        odd.peakBytes = 100
        odd.exportSeconds = 0
        XCTAssertEqual(odd.addedBytes, 0)
        XCTAssertEqual(odd.speed, 0)
    }

    func testReportText() {
        var passed = StudioSelfCheck.SceneResult(id: "cut", title: "Plain cut", status: .passed)
        passed.frames = [check(1, .export, passes: true), check(1, .preview, passes: true)]
        passed.seconds = 0.5
        let bad = check(3, .preview, passes: false)
        var failed = StudioSelfCheck.SceneResult(id: "pip", title: "Picture-in-picture",
                                                 status: StudioSelfCheck.status(frames: [bad], expectedFrames: 1))
        failed.frames = [bad]
        let skipped = StudioSelfCheck.SceneResult(id: "photo-clip", title: "Photo clip",
                                                  status: .skipped(StudioGoldenScene.pendingPhotos))
        let machine = StudioSelfCheck.Machine.device
        let report = StudioSelfCheck.report(header: ["iPhone 15 Pro, iOS 18.1"], machine: machine,
                                            results: [passed, failed, skipped], timing: timing)
        let lines = report.components(separatedBy: "\n")
        XCTAssertEqual(lines[0], "Snappet Studio render check")
        XCTAssertEqual(lines[1], "iPhone 15 Pro, iOS 18.1")
        XCTAssertEqual(lines[2], "Result: FAIL — 1 passed, 1 failed, 1 skipped")
        XCTAssertEqual(lines[3], "Tolerance, export on device: brightness 39, colour 22, frame 0.50%, one region 5.00%, "
            + "region mean 6.0, at an edge 20.0, region brightness 4.0")
        XCTAssertEqual(lines[4], "Tolerance, preview on device: brightness 39, colour 24, frame 0.50%, one region 5.00%, "
            + "region mean 6.0, at an edge 20.0, region brightness 4.0")
        XCTAssertEqual(lines[5], "The device tolerances were measured on an iPhone 13 Pro Max (iOS 27.2.1, prompt 327). "
            + "If a scene fails, look at its difference pictures before changing a number.")
        XCTAssertEqual(lines[5], StudioSelfCheck.deviceToleranceNote)
        // What was measured is listed for every scene that was compared, pass or fail.
        XCTAssertTrue(lines.contains("         measured, export: brightness 0, colour 0, frame 0.00%, one region 0.00%, "
            + "region mean 0.0 (flat 0.0, at an edge 0.0), region brightness 0.0"), report)
        XCTAssertTrue(lines.contains("         measured, preview: brightness 40, colour 95, frame 100.00%, one region 100.00%, "
            + "region mean 190.0 (flat 190.0, at an edge 0.0), region brightness 40.4"), report)
        XCTAssertTrue(lines.contains("pass     cut — 2 frames, 0.50 s"), report)
        XCTAssertTrue(lines.contains { $0.hasPrefix("FAIL     pip — frame 3 (preview): FAIL — 1024 of 1024 pixels differ") }, report)
        XCTAssertTrue(lines.contains { $0.hasPrefix("         frame 3 (preview): FAIL") }, report)
        XCTAssertTrue(lines.contains("skipped  photo-clip — " + StudioGoldenScene.pendingPhotos), report)
        XCTAssertTrue(lines.contains("Timed export"), report)
        XCTAssertEqual(lines.last, "File 30.0 MB")

        let good = StudioSelfCheck.report(header: [], machine: .simulator, results: [passed, skipped], timing: nil)
        XCTAssertTrue(good.contains("Result: PASS — 1 passed, 0 failed, 1 skipped"), good)
        XCTAssertFalse(good.contains(StudioSelfCheck.deviceToleranceNote), "the note is about the phone's tolerances")
        XCTAssertTrue(good.contains("Tolerance, export on simulator: brightness 10, colour 8, frame 0.20%, "
            + "one region 6.00%, region mean 3.0\n"), "one region-mean limit on the simulator: \(good)")
        XCTAssertTrue(good.hasSuffix("Timed export: not run"), good)
        let broken = StudioSelfCheck.report(header: [], machine: .simulator, results: [passed], timing: nil,
                                            timingError: "no space")
        XCTAssertTrue(broken.hasSuffix("Timed export failed: no space"), broken)
    }
}
