import Foundation
import CoreGraphics
import os

/// The text, stickers and climb tags (prompt 310) and the heart-rate tiles (prompt 311) of one
/// Studio composition, shared by all its `StudioCompositionInstruction`s and read by
/// `StudioCompositor` on every frame.
///
/// The tiles are kept as the composer's clip slots plus each clip's heart-rate content, so the
/// editor can change a tile (its design, its metrics, its frame, a clip's heart-rate window)
/// without a new composition: the slots stay, the content changes (`update(heartRate:)`).
/// The editing canvas hides the tile with `StudioRenderPlan.hrTileOverlayID`.
///
/// An export's feed is made once and never changes. The preview's feed is **live**: the editor
/// updates it in place when an overlay is edited, and hides an overlay while the editing canvas
/// draws it (a drag), then asks the paused player for a new frame. So an overlay edit never
/// rebuilds the player item.
///
/// Every change bumps `generation`; the compositor reports the generation of each frame it
/// rendered (`markRendered`). The editor hands an overlay between the canvas and the compositor
/// when a frame with the change has been rendered, not after a fixed delay.
///
/// A lock guards the state; reads happen on the compositor's queue, writes on the main thread.
final class StudioOverlayFeed: Sendable {

    private struct State {
        var layers: [StudioRenderPlan.OverlayLayer]
        var heartRate: HeartRate
        var hrLayers: [StudioRenderPlan.HRTileLayer] = []
        var hidden: Set<UUID> = []
        var totalDuration: Double
        var generation = 0
        var renderedGeneration = -1
    }

    /// The canvas the layers are laid out on (the composition's render size).
    let canvas: CGSize
    /// True for the preview's feed, which the editor updates.
    let isLive: Bool
    private let state: OSAllocatedUnfairLock<State>

    /// The heart-rate content of a composition: each clip's (keyed by clip id) and the
    /// session-wide fallback tile.
    struct HeartRate: Equatable, Sendable {
        var clipHRByID: [UUID: StudioClipHRContent] = [:]
        var sessionSamples: [HRPoint] = []
        var sessionTile: ResolvedHRTile? = nil
    }

    /// Where each clip's tile sits (the composer's plan). Fixed for the composition.
    let hrSlots: [StudioRenderPlan.HRSlot]

    /// Layers that are not made from an `OverlayItem` and never change: drawn on top of the
    /// overlays' layers, under the heart-rate tile. "Share with heart rate" hands the feed's title
    /// block over this way (prompt 334); a Studio composition has none.
    let fixedLayers: [StudioRenderPlan.OverlayLayer]

    init(overlays: [OverlayItem], canvas: CGSize, totalDuration: Double, isLive: Bool,
         hrSlots: [StudioRenderPlan.HRSlot] = [], heartRate: HeartRate = HeartRate(),
         fixedLayers: [StudioRenderPlan.OverlayLayer] = []) {
        self.canvas = canvas
        self.isLive = isLive
        self.hrSlots = hrSlots
        self.fixedLayers = fixedLayers
        var initial = State(
            layers: StudioRenderPlan.overlayLayers(overlays, canvas: canvas, totalDuration: totalDuration) + fixedLayers,
            heartRate: heartRate, totalDuration: totalDuration)
        initial.hrLayers = Self.hrLayers(heartRate, slots: hrSlots, canvas: canvas, totalDuration: totalDuration)
        state = OSAllocatedUnfairLock(initialState: initial)
        pinPictures(layers)
    }

    private static func hrLayers(_ heartRate: HeartRate, slots: [StudioRenderPlan.HRSlot], canvas: CGSize,
                                 totalDuration: Double) -> [StudioRenderPlan.HRTileLayer] {
        let placed = StudioRenderPlan.placedHR(slots: slots, clipHRByID: heartRate.clipHRByID,
                                               sessionSamples: heartRate.sessionSamples,
                                               sessionTile: heartRate.sessionTile, totalDuration: totalDuration)
        return StudioRenderPlan.hrTileLayers(placed, canvas: canvas, totalDuration: totalDuration)
    }

    var layers: [StudioRenderPlan.OverlayLayer] { state.withLock { $0.layers } }
    /// The heart-rate tiles drawn on top of the layers (prompt 311).
    var hrLayers: [StudioRenderPlan.HRTileLayer] { state.withLock { $0.hrLayers } }
    /// The tiles as placed on the timeline (what the export drew; the HR timing test reads it).
    var placedHR: [PlacedClipHR] {
        let (heartRate, total) = state.withLock { ($0.heartRate, $0.totalDuration) }
        return StudioRenderPlan.placedHR(slots: hrSlots, clipHRByID: heartRate.clipHRByID,
                                         sessionSamples: heartRate.sessionSamples,
                                         sessionTile: heartRate.sessionTile, totalDuration: total)
    }
    var hidden: Set<UUID> { state.withLock { $0.hidden } }
    var isEmpty: Bool { state.withLock { $0.layers.isEmpty && $0.hrLayers.isEmpty } }
    /// Bumped by every change of what the compositor draws.
    var generation: Int { state.withLock { $0.generation } }
    /// The newest generation the compositor has rendered a frame of; `-1` before the first.
    var renderedGeneration: Int { state.withLock { $0.renderedGeneration } }

    /// Replace the overlays (the project's, as the composer was given them). Returns whether
    /// anything the compositor draws changed.
    @discardableResult
    func update(overlays: [OverlayItem], totalDuration: Double? = nil) -> Bool {
        let changed: [StudioRenderPlan.OverlayLayer]? = state.withLock { state in
            var tilesChanged = false
            if let totalDuration, totalDuration != state.totalDuration {
                state.totalDuration = totalDuration
                let hr = Self.hrLayers(state.heartRate, slots: hrSlots, canvas: canvas, totalDuration: totalDuration)
                tilesChanged = hr != state.hrLayers
                state.hrLayers = hr
            }
            let layers = StudioRenderPlan.overlayLayers(overlays, canvas: canvas, totalDuration: state.totalDuration)
                + fixedLayers
            guard layers != state.layers || tilesChanged else { return nil }
            state.layers = layers
            state.generation += 1
            return layers
        }
        guard let changed else { return false }
        pinPictures(changed)
        return true
    }

    /// Replace the heart-rate content (the tile, each clip's samples and window). Returns whether
    /// anything the compositor draws changed.
    @discardableResult
    func update(heartRate: HeartRate) -> Bool {
        state.withLock { state in
            guard heartRate != state.heartRate else { return false }
            state.heartRate = heartRate
            let layers = Self.hrLayers(heartRate, slots: hrSlots, canvas: canvas, totalDuration: state.totalDuration)
            guard layers != state.hrLayers else { return false }
            state.hrLayers = layers
            state.generation += 1
            return true
        }
    }

    /// The pictures this composition draws are kept in `StudioOverlayRaster` whatever its budget,
    /// until the feed goes.
    /// (The heart-rate tile's pictures change with its readings and are not pinned.)
    private func pinPictures(_ layers: [StudioRenderPlan.OverlayLayer]) {
        StudioOverlayRaster.setWorkingSet(Set(layers.map(\.look)), for: ObjectIdentifier(self))
    }

    deinit {
        StudioOverlayRaster.setWorkingSet([], for: ObjectIdentifier(self))
    }

    /// Overlays the compositor leaves out (the canvas draws them). Returns whether it changed.
    @discardableResult
    func setHidden(_ ids: Set<UUID>) -> Bool {
        state.withLock { state in
            guard state.hidden != ids else { return false }
            state.hidden = ids
            state.generation += 1
            return true
        }
    }

    /// What is drawn at output time `t`, bottom first, and the generation it belongs to: the text,
    /// stickers and climb tags, then the heart-rate tile shown now and its dot.
    func frame(at t: Double) -> (overlays: [(layer: StudioRenderPlan.OverlayLayer, opacity: Double)], generation: Int) {
        let (layers, hrLayers, hidden, generation) = state.withLock { ($0.layers, $0.hrLayers, $0.hidden, $0.generation) }
        var drawn = StudioRenderPlan.visibleOverlays(layers, at: t, hidden: hidden)
        if !hidden.contains(StudioRenderPlan.hrTileOverlayID) {
            drawn += StudioRenderPlan.hrOverlayLayers(hrLayers, at: t)
        }
        return (drawn, generation)
    }

    /// What is drawn at output time `t`, bottom first.
    func visible(at t: Double) -> [(layer: StudioRenderPlan.OverlayLayer, opacity: Double)] {
        frame(at: t).overlays
    }

    /// The compositor finished a frame drawn from `generation`.
    func markRendered(_ generation: Int) {
        state.withLock { $0.renderedGeneration = max($0.renderedGeneration, generation) }
    }
}
