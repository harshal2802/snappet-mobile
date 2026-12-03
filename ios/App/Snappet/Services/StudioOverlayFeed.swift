import Foundation
import CoreGraphics
import os

/// The text, stickers and climb tags of one Studio composition (prompt 310), shared by all its
/// `StudioCompositionInstruction`s and read by `StudioCompositor` on every frame.
///
/// An export's feed is made once and never changes. The preview's feed is **live**: the editor
/// updates it in place when an overlay is edited, and hides an overlay while the editing canvas
/// draws it (a drag), then asks the paused player for one new frame. So an overlay edit never
/// rebuilds the player item, and the composition's instructions stay the same.
///
/// A lock guards the state; reads happen on the compositor's queue, writes on the main thread.
final class StudioOverlayFeed: Sendable {

    private struct State {
        var layers: [StudioRenderPlan.OverlayLayer]
        var hidden: Set<UUID> = []
        var totalDuration: Double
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
    }

    var layers: [StudioRenderPlan.OverlayLayer] { state.withLock { $0.layers } }
    var hidden: Set<UUID> { state.withLock { $0.hidden } }
    var isEmpty: Bool { state.withLock { $0.layers.isEmpty } }

    /// Replace the overlays (the project's, as the composer was given them). Returns whether
    /// anything the compositor draws changed.
    @discardableResult
    func update(overlays: [OverlayItem], totalDuration: Double? = nil) -> Bool {
        state.withLock { state in
            if let totalDuration { state.totalDuration = totalDuration }
            let layers = StudioRenderPlan.overlayLayers(overlays, canvas: canvas, totalDuration: state.totalDuration)
            guard layers != state.layers else { return false }
            state.layers = layers
            return true
        }
    }

    /// Overlays the compositor leaves out (the canvas draws them). Returns whether it changed.
    @discardableResult
    func setHidden(_ ids: Set<UUID>) -> Bool {
        state.withLock { state in
            guard state.hidden != ids else { return false }
            state.hidden = ids
            return true
        }
    }

    /// What is drawn at output time `t`, bottom first.
    func visible(at t: Double) -> [(layer: StudioRenderPlan.OverlayLayer, opacity: Double)] {
        let (layers, hidden) = state.withLock { ($0.layers, $0.hidden) }
        return StudioRenderPlan.visibleOverlays(layers, at: t, hidden: hidden)
    }
}
