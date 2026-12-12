import SwiftUI

/// One corner resize handle of the Studio canvas (prompt 329), shared by the heart-rate tile
/// (`HRTileEditorView`) and the text / sticker / climb-tag overlays (`StudioOverlayCanvas`): a
/// 14-point dot on the corner inside a 44-point touch target that reaches out past the box
/// (`StudioCornerResize`). The caller places it with `.position(StudioCornerResize.touchCenter(…))`
/// and attaches the drag; the handle is an adjustable VoiceOver element ("Resize, top-right
/// corner"; swipe up to grow, down to shrink) whose frame is the touch target.
struct StudioCornerHandle: View {
    let corner: StudioCornerResize.Corner
    /// The box's rotation (degrees), so the dot sits on the turned corner.
    var rotationDegrees: Double = 0
    let accessibilityLabel: String
    let accessibilityIdentifier: String
    /// A VoiceOver increment (`true`, grow) or decrement (`false`, shrink).
    let onAdjust: (Bool) -> Void

    var body: some View {
        let back = StudioCornerResize.outsetVector(corner, rotationDegrees: rotationDegrees)
        Circle()
            .fill(SnappetColor.workout)
            .frame(width: StudioCornerResize.dotDiameter, height: StudioCornerResize.dotDiameter)
            .overlay(Circle().stroke(.white, lineWidth: 1.5))
            // The dot is on the corner; the target's centre is `outset` out from it.
            .offset(x: -back.dx, y: -back.dy)
            .frame(width: StudioCornerResize.touchSide, height: StudioCornerResize.touchSide)
            .contentShape(Rectangle())
            .accessibilityElement()
            .accessibilityLabel(accessibilityLabel)
            .accessibilityIdentifier(accessibilityIdentifier)
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: onAdjust(true)
                case .decrement: onAdjust(false)
                @unknown default: break
                }
            }
    }
}

extension View {
    /// A VoiceOver "Select" action (the Actions rotor) on an item of the Studio canvas (prompt 333):
    /// the heart-rate tile's face and the text / sticker / climb-tag chips. Selecting is what shows
    /// the item's corner handles, which are adjustable elements. The same `select` a touch calls.
    ///
    /// A named action, not the default one: with a default action the tile's element stops being
    /// a static text for XCUITest, which is how the simulator and device tests find the tile. A
    /// double tap still selects: VoiceOver then sends a touch to the item, and a touch selects at
    /// touch-down.
    func studioCanvasSelectAction(selected: Bool, _ select: @escaping () -> Void) -> some View {
        accessibilityAction(named: "Select") { select() }
            .accessibilityHint(selected ? "Selected. Its resize handles come next."
                                        : "Double tap to select it and show its resize handles.")
    }
}
