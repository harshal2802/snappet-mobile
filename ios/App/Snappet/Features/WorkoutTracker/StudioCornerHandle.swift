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
