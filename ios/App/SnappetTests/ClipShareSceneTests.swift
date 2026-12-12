import XCTest
@testable import Snappet

/// "Share with heart rate" as a Studio scene (prompt 334), pure: what `ClipShareScene` hands the
/// Studio's composer for a share plan — the kept range, the frame, the tile where a post draws it,
/// the title, and which heart-rate reading is on which second of the shared video.
final class ClipShareSceneTests: XCTestCase {

    private let portrait = CGSize(width: 1080, height: 1920)
    private let series = (0...40).map { HRPoint(t: Double($0), bpm: 110 + Double($0)) }

    private func media(dur: Double? = 8, edit: ClipStudioEdit? = nil) -> MediaInput {
        MediaInput(id: UUID(), kind: "video", offsetSec: 10, durationSec: dur,
                   exerciseId: nil, setIndex: nil, climbUUID: nil, localIdentifier: "asset", edit: edit)
    }

    /// A tile whose number is `values[i]` over the i-th equal part of the clip.
    private func tile(_ values: [String] = ["118", "131"], template: HRTileTemplate = .scorebug,
                      chart: Bool = true) -> ResolvedHRTile {
        let n = Double(values.count)
        let segments = values.enumerated().map { i, v in
            HROverlayValues.Segment(reading: HROverlayValues.Reading(text: v, hex: "#FF9500", value: v, unit: "BPM"),
                                    start: Double(i) / n, end: Double(i + 1) / n)
        }
        return ResolvedHRTile(templateRaw: template.rawValue, centerX: 0.5, centerY: 0.5, width: 0.62, height: 0.16,
                              showChart: chart, zoneColored: true, maxHR: 190, opacity: 1, window: nil,
                              metrics: [ResolvedTileMetric(metricRaw: HROverlayMetric.bpm.rawValue, segments: segments)])
    }

    private func plan(start: Double = 0, duration: Double = 8, tile: ResolvedHRTile? = nil,
                      title: ClipOverlayStyle.TitleText? = nil, style: ClipOverlayStyle = .builtIn) -> ClipSharePlan.Plan {
        ClipSharePlan.Plan(localIdentifier: "asset", start: start, duration: duration,
                           hr: PlacedClipHR(startSec: 0, durationSec: duration, samples: series,
                                            tile: tile ?? self.tile()),
                           title: title, style: style)
    }

    private func bpm(_ scene: ClipShareScene.Scene, at t: Double) -> String? {
        let layers = StudioRenderPlan.hrTileLayers(scene.placedHR, canvas: scene.canvas, totalDuration: scene.durationSec)
        for drawn in StudioRenderPlan.hrOverlayLayers(layers, at: t) {
            if case .hrTile(let look) = drawn.layer.look { return look.values.first?.value }
        }
        return nil
    }

    // MARK: The kept range

    /// One clip, trimmed to what the feed plays, and nothing else done to it.
    func testTheSceneIsOneClipOverTheKeptRange() throws {
        let m = media(dur: 10, edit: ClipStudioEdit(trimStart: 2, trimEnd: 7))
        let payload = try XCTUnwrap(ClipHROverlay.make(clip: m, hrSeries: series, maxHR: 190, restHR: 60))
        let sharePlan = try XCTUnwrap(ClipSharePlan.plan(clip: m, payload: payload, title: nil))
        let id = UUID()
        let scene = try XCTUnwrap(ClipShareScene.make(sharePlan, assetDuration: 10, orientedSize: portrait, clipID: id))
        XCTAssertEqual(scene.clip.id, id)
        XCTAssertEqual(scene.clip.localIdentifier, "asset")
        XCTAssertFalse(scene.clip.isPhoto)
        XCTAssertEqual(scene.clip.trimStart, 2, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(scene.clip.trimEnd), 7, accuracy: 1e-9)
        XCTAssertEqual(scene.clip.speed, 1)
        XCTAssertEqual(scene.clip.cropRect, CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertEqual(scene.clip.filter, .none)
        XCTAssertNil(scene.clip.adjust)
        XCTAssertNil(scene.clip.volume, "the clip's own sound, at full volume")
        XCTAssertTrue(scene.clip.scaleKeyframes.isEmpty)
        XCTAssertEqual(scene.durationSec, 5, accuracy: 1e-9)
        XCTAssertEqual(scene.sourceDurations, [id: 10])
        // The Studio's plan places it over the same 5 s, from the source's second 2.
        let studio = StudioRenderPlan.make(clips: [scene.clip], sourceDurations: scene.sourceDurations,
                                           orientedSizes: [id: scene.canvas], canvas: scene.canvas)
        XCTAssertEqual(studio.clips.count, 1)
        XCTAssertEqual(studio.clips[0].startSec, 0, accuracy: 1e-9)
        XCTAssertEqual(studio.clips[0].endSec, 5, accuracy: 1e-9)
        XCTAssertEqual(studio.clips[0].sourceStartSec, 2, accuracy: 1e-9)
        XCTAssertEqual(studio.clips[0].sourceDurationSec, 5, accuracy: 1e-9)
        XCTAssertEqual(studio.totalDuration, 5, accuracy: 1e-9)
    }

    /// The stored length is approximate: the render is cut to what the video holds, and the tile's
    /// slot with it, so its last reading and its dot end on the last frame.
    func testAShorterVideoShortensTheRenderAndTheTilesSlot() throws {
        let scene = try XCTUnwrap(ClipShareScene.make(plan(start: 2, duration: 5), assetDuration: 4.5,
                                                      orientedSize: portrait))
        XCTAssertEqual(scene.durationSec, 2.5, accuracy: 1e-9)
        XCTAssertEqual(scene.placedHR.first?.durationSec ?? 0, 2.5, accuracy: 1e-9)
        // A longer video never extends the kept range.
        XCTAssertEqual(try XCTUnwrap(ClipShareScene.make(plan(start: 2, duration: 5), assetDuration: 60,
                                                         orientedSize: portrait)).durationSec, 5, accuracy: 1e-9)
        // Nothing left after the trim start, or a video with no size: no render.
        XCTAssertNil(ClipShareScene.make(plan(start: 2, duration: 5), assetDuration: 2.05, orientedSize: portrait))
        XCTAssertNil(ClipShareScene.make(plan(), assetDuration: 8, orientedSize: .zero))
    }

    // MARK: The frame

    /// The video's own upright size, at its own resolution (even numbers, as the encoder needs).
    func testTheFrameIsTheVideosUprightSize() throws {
        XCTAssertEqual(try XCTUnwrap(ClipShareScene.make(plan(), assetDuration: 8, orientedSize: portrait)).canvas, portrait)
        let sideways = ClipShareScene.orientedSize(natural: CGSize(width: 1920, height: 1080),
                                                   preferredTransform: CGAffineTransform(rotationAngle: .pi / 2))
        XCTAssertEqual(sideways.width, 1080, accuracy: 0.001)
        XCTAssertEqual(sideways.height, 1920, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(ClipShareScene.make(plan(), assetDuration: 8, orientedSize: sideways)).canvas, portrait)
        let wide = CGSize(width: 3840, height: 2160)
        XCTAssertEqual(try XCTUnwrap(ClipShareScene.make(plan(), assetDuration: 8, orientedSize: wide)).canvas, wide)
        XCTAssertEqual(try XCTUnwrap(ClipShareScene.make(plan(), assetDuration: 8,
                                                         orientedSize: CGSize(width: 607, height: 1081))).canvas,
                       CGSize(width: 608, height: 1082))
        // The rule the composer applies to the same size (so the two cannot disagree).
        XCTAssertEqual(ClipEditGeometry.renderSize(for: .original, sourceSize: sideways), portrait)
    }

    // MARK: The tile

    /// The tile is the plan's (the post's), placed where a post draws that design: the poster's
    /// size and side, against the style's edge. Only its geometry changes.
    func testTheTileIsThePostsTileWhereAPostDrawsIt() throws {
        for canvas in [portrait, CGSize(width: 1920, height: 1080)] {
            for edge in ClipOverlayStyle.Edge.allCases {
                var style = ClipOverlayStyle.builtIn
                style.hrEdge = edge
                let source = tile(template: .scorebug)
                let scene = try XCTUnwrap(ClipShareScene.make(plan(tile: source, style: style), assetDuration: 8,
                                                              orientedSize: canvas))
                let content = try XCTUnwrap(scene.heartRate[scene.clip.id])
                XCTAssertEqual(content.samples, series)
                let drawn = try XCTUnwrap(content.tile)
                XCTAssertEqual(drawn, ClipOverlayStyle.placed(source, edge: edge, canvas: canvas))
                XCTAssertEqual(drawn.metrics, source.metrics)
                XCTAssertEqual(drawn.templateRaw, source.templateRaw)

                // As the compositor lays it out: the 4.2:1 band, the poster's inset on three sides.
                let layer = try XCTUnwrap(StudioRenderPlan.hrTileLayers(scene.placedHR, canvas: canvas,
                                                                        totalDuration: scene.durationSec).first)
                let inset = canvas.width * ClipOverlayStyle.insetFraction
                XCTAssertEqual(layer.rect.minX, inset, accuracy: 0.5)
                XCTAssertEqual(layer.rect.maxX, canvas.width - inset, accuracy: 0.5)
                XCTAssertEqual(layer.rect.width / layer.rect.height, 4.2, accuracy: 0.01)
                if edge == .bottom {
                    XCTAssertEqual(layer.rect.maxY, canvas.height - inset, accuracy: 0.5)
                } else {
                    XCTAssertEqual(layer.rect.minY, inset, accuracy: 0.5)
                }
                XCTAssertEqual(scene.tileHeight ?? 0, layer.rect.height, accuracy: 0.5)
            }
        }
    }

    /// The pill hugs the trailing side, as on a post.
    func testATrailingDesignHugsTheTrailingSide() throws {
        let scene = try XCTUnwrap(ClipShareScene.make(plan(tile: tile(template: .hudPill)), assetDuration: 8,
                                                      orientedSize: portrait))
        let layer = try XCTUnwrap(StudioRenderPlan.hrTileLayers(scene.placedHR, canvas: portrait,
                                                                totalDuration: scene.durationSec).first)
        XCTAssertEqual(layer.rect.maxX, portrait.width * (1 - ClipOverlayStyle.insetFraction), accuracy: 0.5)
        XCTAssertEqual(layer.rect.width, 0.5 * portrait.width, accuracy: 0.5)
    }

    // MARK: Heart-rate timing

    /// The tile's slot is the whole render, from 0: the placement the share's own render used
    /// (`plan.hr`, start 0 over the kept range), now made by the Studio's plan from the clip.
    func testTheTilesSlotIsTheWholeRender() throws {
        let scene = try XCTUnwrap(ClipShareScene.make(plan(start: 2, duration: 5), assetDuration: 10,
                                                      orientedSize: portrait))
        XCTAssertEqual(scene.placedHR.count, 1)
        let placed = try XCTUnwrap(scene.placedHR.first)
        XCTAssertEqual(placed.startSec, 0, accuracy: 1e-9)
        XCTAssertEqual(placed.durationSec, 5, accuracy: 1e-9)
        XCTAssertEqual(placed.visibleStartSec ?? -1, 0, accuracy: 1e-9)
        XCTAssertEqual(placed.visibleEndSec ?? -1, 5, accuracy: 1e-9)
        XCTAssertEqual(placed.samples, series)
        XCTAssertEqual(placed.tile, scene.heartRate[scene.clip.id]?.tile)
        let layer = try XCTUnwrap(StudioRenderPlan.hrTileLayers(scene.placedHR, canvas: portrait,
                                                                totalDuration: scene.durationSec).first)
        XCTAssertTrue(layer.reachesEnd)
        XCTAssertTrue(StudioRenderPlan.hrTileShown(layer, at: 0))
        XCTAssertTrue(StudioRenderPlan.hrTileShown(layer, at: 5), "drawn on the last frame")
    }

    /// A reading is on the second of the SHARED video that is its share of the kept range, for a
    /// whole clip and for a trimmed one: the feed's rule (`ClipHROverlay.fraction`: time into the
    /// kept range over its length) and the Studio export's (`slotFraction`).
    func testAReadingIsOnItsShareOfTheKeptRange() throws {
        let four = tile(["100", "120", "140", "160"])
        // Whole clip, 8 s: a new number every 2 s; a segment is half open, so 2.0 s has the second.
        let whole = try XCTUnwrap(ClipShareScene.make(plan(tile: four), assetDuration: 8, orientedSize: portrait))
        XCTAssertEqual(bpm(whole, at: 0), "100")
        XCTAssertEqual(bpm(whole, at: 1.99), "100")
        XCTAssertEqual(bpm(whole, at: 2), "120")
        XCTAssertEqual(bpm(whole, at: 5.5), "140")
        XCTAssertEqual(bpm(whole, at: 8), "160", "the last reading stays on the last frame")
        // Trimmed to 2–7 s of the source: the tile's four parts span the 5 s that are kept, so the
        // number changes every 1.25 s of the shared video (not every 2 s of the source).
        let trimmed = try XCTUnwrap(ClipShareScene.make(plan(start: 2, duration: 5, tile: four), assetDuration: 10,
                                                        orientedSize: portrait))
        XCTAssertEqual(bpm(trimmed, at: 0), "100")
        XCTAssertEqual(bpm(trimmed, at: 1.24), "100")
        XCTAssertEqual(bpm(trimmed, at: 1.25), "120")
        XCTAssertEqual(bpm(trimmed, at: 2.5), "140")
        XCTAssertEqual(bpm(trimmed, at: 4.9), "160")
        // Every moment: the reading the one resolver's segments give at that fraction.
        let segments = four.metrics[0].segments
        for step in 0 ... 50 {
            let t = 5 * Double(step) / 50
            let expected = (HROverlayValues.segment(in: segments, atFraction: t / 5) ?? segments.last)?.reading.value
            XCTAssertEqual(bpm(trimmed, at: t), expected, "at \(t) s")
        }
    }

    /// The chart's dot runs across the kept range too: at the start of its keys at 0, at their end
    /// on the last frame, half-way in between.
    func testTheDotRunsOverTheKeptRange() throws {
        let scene = try XCTUnwrap(ClipShareScene.make(plan(start: 2, duration: 5), assetDuration: 10,
                                                      orientedSize: portrait))
        let layer = try XCTUnwrap(StudioRenderPlan.hrTileLayers(scene.placedHR, canvas: portrait,
                                                                totalDuration: scene.durationSec).first)
        XCTAssertEqual(StudioRenderPlan.slotFraction(layer, at: 0), 0, accuracy: 1e-9)
        XCTAssertEqual(StudioRenderPlan.slotFraction(layer, at: 2.5), 0.5, accuracy: 1e-9)
        XCTAssertEqual(StudioRenderPlan.slotFraction(layer, at: 5), 1, accuracy: 1e-9)
        let first = try XCTUnwrap(StudioRenderPlan.hrDot(layer, at: 0)).center
        let middle = try XCTUnwrap(StudioRenderPlan.hrDot(layer, at: 2.5)).center
        let last = try XCTUnwrap(StudioRenderPlan.hrDot(layer, at: 5)).center
        XCTAssertLessThan(first.x, middle.x)
        XCTAssertLessThan(middle.x, last.x)
        XCTAssertTrue(layer.rect.insetBy(dx: -1, dy: -1).contains(first))
        XCTAssertTrue(layer.rect.insetBy(dx: -1, dy: -1).contains(last))
    }

    /// A baked clip (and a reel) carries its tile in its pixels, on the seconds the bake's map gives
    /// (prompt 305): it has no share plan, so no scene, and the share hands the video over as it is.
    /// Nothing is drawn over it a second time, on other seconds.
    func testABakedClipAndAReelHaveNoSharePlanAndAreOfferedAsTheyAre() throws {
        let plain = media()
        let payload = try XCTUnwrap(ClipHROverlay.make(clip: plain, hrSeries: series, maxHR: 190, restHR: 60))
        XCTAssertNotNil(ClipSharePlan.plan(clip: plain, payload: payload, title: nil))
        var baked = plain
        baked.isBaked = true
        XCTAssertNil(ClipSharePlan.plan(clip: baked, payload: payload, title: nil))
        XCTAssertEqual(ClipSharePlan.offer(for: baked, payload: payload), .raw)
        XCTAssertNil(ClipHROverlay.make(clip: baked, hrSeries: series, maxHR: 190, restHR: 60),
                     "the feed draws no live tile over a baked clip either")
        var reel = plain
        reel.reelTitle = "Push Day"
        XCTAssertNil(ClipSharePlan.plan(clip: reel, payload: payload, title: nil))
    }

    // MARK: The title

    private let text = ClipOverlayStyle.TitleText(primary: "Crimp Line", secondary: "6C · 40°", chip: "Attempt 3")

    func testTheTitleLookIsThePostsScaledToTheFrame() throws {
        let scene = try XCTUnwrap(ClipShareScene.make(plan(title: text), assetDuration: 8, orientedSize: portrait))
        let look = try XCTUnwrap(scene.title)
        XCTAssertEqual(look.primary, "Crimp Line")
        XCTAssertEqual(look.secondary, "6C · 40°")
        XCTAssertEqual(look.chip, "Attempt 3")
        XCTAssertTrue(look.onChip)
        let k = 1080.0 / 402.0
        XCTAssertEqual(look.scale, k, accuracy: 1e-9)
        XCTAssertEqual(look.primaryFontSize, 20 * k, accuracy: 1e-9)
        XCTAssertEqual(look.secondaryFontSize, 15 * k, accuracy: 1e-9)
        XCTAssertEqual(look.chipFontSize, 11 * k, accuracy: 1e-9)
        XCTAssertEqual(look.padding, 10 * k, accuracy: 1e-9)
        XCTAssertEqual(look.maxWidth, 1080 * (1 - 24.0 / 402.0), accuracy: 1e-6)
        XCTAssertNil(look.shadowBlur, "the dark chip has no shadow")

        var plainStyle = ClipOverlayStyle.builtIn
        plainStyle.titleLook = .plain
        let plain = try XCTUnwrap(ClipShareScene.make(plan(title: text, style: plainStyle), assetDuration: 8,
                                                      orientedSize: portrait)?.title)
        XCTAssertFalse(plain.onChip)
        XCTAssertEqual(plain.padding, 0)
        XCTAssertEqual(try XCTUnwrap(plain.shadowBlur), 5 * k * 10 / 3, accuracy: 1e-6)

        XCTAssertNil(try XCTUnwrap(ClipShareScene.make(plan(), assetDuration: 8, orientedSize: portrait)).title)
    }

    /// The title is one overlay layer for the whole render, where a post draws it: above the tile
    /// when both are at the bottom, under it when both are at the top, against its own edge otherwise.
    func testTheTitleLayerIsWhereAPostDrawsIt() throws {
        let block = CGSize(width: 400, height: 180)
        let inset = portrait.width * ClipOverlayStyle.insetFraction

        let bottom = try XCTUnwrap(ClipShareScene.make(plan(title: text), assetDuration: 8, orientedSize: portrait))
        let layer = try XCTUnwrap(bottom.titleLayer(blockSize: block))
        XCTAssertEqual(layer.kind, .clipTitle)
        XCTAssertEqual(layer.look, .clipTitle(try XCTUnwrap(bottom.title)))
        XCTAssertEqual(layer.overlayID, ClipShareScene.titleOverlayID)
        XCTAssertEqual(layer.rotationDegrees, 0)
        XCTAssertEqual(layer.opacity, 1)
        let origin = bottom.style.titleOrigin(blockSize: block, canvas: portrait, tileHeight: bottom.tileHeight)
        XCTAssertEqual(layer.center.x, origin.x + 200, accuracy: 1e-6)
        XCTAssertEqual(layer.center.y, origin.y + 90, accuracy: 1e-6)
        XCTAssertEqual(layer.center.x - 200, inset, accuracy: 1e-6, "the poster's inset on the leading side")
        // Above the tile, with the stack's gap.
        let tileTop = portrait.height - inset - (bottom.tileHeight ?? 0)
        XCTAssertEqual(layer.center.y + 90, tileTop - inset * 0.8, accuracy: 0.5)
        // Shown on every frame, the last included, whatever the composition's length rounds to.
        for t in [0, 4, bottom.durationSec, bottom.durationSec + 0.01] {
            XCTAssertEqual(StudioRenderPlan.overlayOpacity(layer, at: t), 1, "at \(t) s")
        }

        var style = ClipOverlayStyle.builtIn
        style.hrEdge = .top
        style.titleEdge = .top
        let top = try XCTUnwrap(ClipShareScene.make(plan(title: text, style: style), assetDuration: 8, orientedSize: portrait))
        let topLayer = try XCTUnwrap(top.titleLayer(blockSize: block))
        XCTAssertEqual(topLayer.center.y - 90, inset + (top.tileHeight ?? 0) + inset * 0.8, accuracy: 0.5)

        style.hrEdge = .bottom
        let apart = try XCTUnwrap(ClipShareScene.make(plan(title: text, style: style), assetDuration: 8, orientedSize: portrait))
        XCTAssertEqual(try XCTUnwrap(apart.titleLayer(blockSize: block)).center.y - 90, inset, accuracy: 0.5)

        // No title, or a block of no size: no layer.
        XCTAssertNil(try XCTUnwrap(ClipShareScene.make(plan(), assetDuration: 8, orientedSize: portrait))
            .titleLayer(blockSize: block))
        XCTAssertNil(bottom.titleLayer(blockSize: .zero))
    }

    // MARK: The title block's layout

    private func look(_ title: ClipOverlayStyle.TitleText, _ titleLook: ClipOverlayStyle.TitleLook = .chip,
                      width: CGFloat = 402) -> StudioRenderPlan.ClipTitleLook {
        StudioRenderPlan.ClipTitleLook(title, look: titleLook, canvas: CGSize(width: width, height: width * 16 / 9))
    }

    /// The poster's stack at the poster's own width (1 pixel a point): 10 of padding, the big line,
    /// 3, the small line, 6, the chip (its label + 14 × 4), 10 of padding.
    func testTheChipLookStacksItsPartsWithThePostersGaps() {
        let layout = StudioRenderPlan.clipTitleLayout(look(text), primary: CGSize(width: 99.2, height: 23.9),
                                                      secondary: CGSize(width: 60, height: 18),
                                                      chipLabel: CGSize(width: 50, height: 13.1))
        XCTAssertEqual(layout.primary, CGRect(x: 10, y: 10, width: 100, height: 24))
        XCTAssertEqual(layout.secondary, CGRect(x: 10, y: 37, width: 60, height: 18))
        XCTAssertEqual(layout.chip, CGRect(x: 10, y: 61, width: 64, height: 18))
        XCTAssertEqual(layout.chipLabel, CGRect(x: 17, y: 63, width: 50, height: 14))
        XCTAssertEqual(layout.block, CGSize(width: 120, height: 89))
    }

    func testThePlainLookHasNoPaddingAndNoChip() {
        let plain = look(.init(primary: "Bench Press", secondary: "Set 2", chip: nil), .plain)
        let layout = StudioRenderPlan.clipTitleLayout(plain, primary: CGSize(width: 120, height: 24),
                                                      secondary: CGSize(width: 40, height: 18), chipLabel: nil)
        XCTAssertEqual(layout.primary, CGRect(x: 0, y: 0, width: 120, height: 24))
        XCTAssertEqual(layout.secondary, CGRect(x: 0, y: 27, width: 40, height: 18))
        XCTAssertNil(layout.chip)
        XCTAssertNil(layout.chipLabel)
        XCTAssertEqual(layout.block, CGSize(width: 120, height: 45))
        // One line only.
        let single = StudioRenderPlan.clipTitleLayout(look(.init(primary: "Solo", secondary: nil, chip: nil), .plain),
                                                      primary: CGSize(width: 30, height: 24), secondary: nil, chipLabel: nil)
        XCTAssertEqual(single.block, CGSize(width: 30, height: 24))
    }

    /// A line wider than the block may be is cut at the block's widest (the frame less the inset on
    /// each side, less the chip's padding), so the block never reaches past the inset.
    func testALongLineIsHeldToTheBlocksWidest() {
        let l = look(text)
        XCTAssertEqual(l.maxWidth, 378, accuracy: 1e-6)
        XCTAssertEqual(l.textMaxWidth, 358, accuracy: 1e-6)
        let layout = StudioRenderPlan.clipTitleLayout(l, primary: CGSize(width: 900, height: 24),
                                                      secondary: CGSize(width: 700, height: 18),
                                                      chipLabel: CGSize(width: 600, height: 13))
        XCTAssertEqual(layout.primary.width, 358, accuracy: 1e-6)
        XCTAssertEqual(layout.secondary?.width ?? 0, 358, accuracy: 1e-6)
        XCTAssertEqual(layout.chip?.width ?? 0, 358, accuracy: 1e-6)
        XCTAssertEqual(layout.block.width, 378, accuracy: 1, "rounded up to a whole pixel")
    }

    // MARK: The title's picture

    /// The picture is the measured block with a margin for a plain title's shadow; the size the
    /// title is placed by is the block's.
    func testThePictureIsTheBlockWithRoomForTheShadow() throws {
        let chip = look(text, width: 1080)
        let block = StudioClipTitleRaster.blockSize(chip)
        XCTAssertGreaterThan(block.width, 0)
        XCTAssertEqual(block.width, block.width.rounded())
        XCTAssertEqual(block.height, block.height.rounded())
        XCTAssertEqual(StudioClipTitleRaster.margin(chip), 0)
        XCTAssertEqual(StudioClipTitleRaster.pictureSize(chip), block)
        let picture = try XCTUnwrap(StudioClipTitleRaster.draw(chip))
        XCTAssertEqual(picture.size, block)
        XCTAssertEqual(StudioOverlayRaster.pictureSize(for: .clipTitle(chip)), block)
        XCTAssertEqual(StudioOverlayRaster.picture(for: .clipTitle(chip))?.size, block)

        let plain = look(.init(primary: "Crimp Line", secondary: "6C · 40°", chip: nil), .plain, width: 1080)
        let margin = StudioClipTitleRaster.margin(plain)
        XCTAssertEqual(margin, ceil(2 * 5 * (1080.0 / 402.0) * 10 / 3), accuracy: 1e-6)
        let plainBlock = StudioClipTitleRaster.blockSize(plain)
        XCTAssertEqual(try XCTUnwrap(StudioClipTitleRaster.draw(plain)).size,
                       CGSize(width: plainBlock.width + 2 * margin, height: plainBlock.height + 2 * margin))
        XCTAssertLessThan(plainBlock.height, block.height, "no padding and no chip")

        // A longer line makes a wider block, up to the block's widest.
        let long = look(.init(primary: String(repeating: "Very long climb name ", count: 12), secondary: nil, chip: nil),
                        width: 1080)
        XCTAssertEqual(StudioClipTitleRaster.blockSize(long).width, ceil(CGFloat(long.maxWidth)), accuracy: 1)
        XCTAssertNil(StudioClipTitleRaster.draw(look(.init(primary: "", secondary: nil, chip: nil))))
    }

    // MARK: The overlay feed

    /// The title is a fixed layer of the composition's overlay feed: drawn under the heart-rate
    /// tile, on every frame, and kept when the feed's overlays are replaced.
    func testTheFeedDrawsTheTitleUnderTheTile() throws {
        let scene = try XCTUnwrap(ClipShareScene.make(plan(title: text), assetDuration: 8, orientedSize: portrait))
        let title = try XCTUnwrap(scene.titleLayer(blockSize: CGSize(width: 400, height: 180)))
        let plan = StudioRenderPlan.make(clips: [scene.clip], sourceDurations: scene.sourceDurations,
                                         orientedSizes: [scene.clip.id: portrait], canvas: portrait)
        let feed = StudioOverlayFeed(overlays: [], canvas: portrait, totalDuration: scene.durationSec, isLive: false,
                                     hrSlots: StudioRenderPlan.hrSlots(plan.clips),
                                     heartRate: .init(clipHRByID: scene.heartRate), fixedLayers: [title])
        XCTAssertEqual(feed.layers, [title])
        XCTAssertEqual(feed.placedHR, scene.placedHR)
        XCTAssertFalse(feed.isEmpty)
        for t in [0, 3.0, scene.durationSec] {
            let kinds = feed.visible(at: t).map(\.layer.kind)
            XCTAssertEqual(kinds, [.clipTitle, .hrTile, .hrTile], "title, tile face, tile dot at \(t) s")
        }
        feed.update(overlays: [])
        XCTAssertEqual(feed.layers, [title])
        // A Studio composition has no fixed layer.
        XCTAssertTrue(StudioOverlayFeed(overlays: [], canvas: portrait, totalDuration: 8, isLive: false).fixedLayers.isEmpty)
    }
}
