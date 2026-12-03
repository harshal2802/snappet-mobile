import Foundation
import CoreGraphics
import os

/// The text, stickers and climb tags of one Studio composition (prompt 310), shared by all its
/// `StudioCompositionInstruction`s and read by `StudioCompositor` on every frame.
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

    init(overlays: [OverlayItem], canvas: CGSize, totalDuration: Double, isLive: Bool) {
        self.canvas = canvas
        self.isLive = isLive
        state = OSAllocatedUnfairLock(initialState: State(
            layers: StudioRenderPlan.overlayLayers(overlays, canvas: canvas, totalDuration: totalDuration),
            totalDuration: totalDuration))
        pinPictures(layers)
    }

    var layers: [StudioRenderPlan.OverlayLayer] { state.withLock { $0.layers } }
    var hidden: Set<UUID> { state.withLock { $0.hidden } }
    var isEmpty: Bool { state.withLock { $0.layers.isEmpty } }
    /// Bumped by every change of what the compositor draws.
    var generation: Int { state.withLock { $0.generation } }
    /// The newest generation the compositor has rendered a frame of; `-1` before the first.
    var renderedGeneration: Int { state.withLock { $0.renderedGeneration } }

    /// Replace the overlays (the project's, as the composer was given them). Returns whether
    /// anything the compositor draws changed.
    @discardableResult
    func update(overlays: [OverlayItem], totalDuration: Double? = nil) -> Bool {
        let changed: [StudioRenderPlan.OverlayLayer]? = state.withLock { state in
            if let totalDuration { state.totalDuration = totalDuration }
            let layers = StudioRenderPlan.overlayLayers(overlays, canvas: canvas, totalDuration: state.totalDuration)
            guard layers != state.layers else { return nil }
            state.layers = layers
            state.generation += 1
            return layers
        }
        guard let changed else { return false }
        pinPictures(changed)
        return true
    }

    /// The pictures this composition draws are kept in `StudioOverlayRaster` whatever its budget,
    /// until the feed goes.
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

    /// What is drawn at output time `t`, bottom first, and the generation it belongs to.
    func frame(at t: Double) -> (overlays: [(layer: StudioRenderPlan.OverlayLayer, opacity: Double)], generation: Int) {
        let (layers, hidden, generation) = state.withLock { ($0.layers, $0.hidden, $0.generation) }
        return (StudioRenderPlan.visibleOverlays(layers, at: t, hidden: hidden), generation)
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
