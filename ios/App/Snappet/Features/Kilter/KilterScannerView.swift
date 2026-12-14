import SwiftUI

/// A QR scanner sheet for opening a climb shared from another phone. Reads a
/// `snappet://kilter/climb/<uuid>` link, validates it, and reports the decoded `KilterClimbLink`.
/// Camera-only, on-device, no network. Now a thin wrapper over the generalized `SnappetScannerView`
/// (workout-redesign E6 lifted the AVFoundation plumbing into `Core/SnappetScannerView.swift` so the
/// climb scanner and the routine scanner share one camera path) — passing the climb-link decoder.
struct KilterScannerView: View {
    /// Called once with a successfully decoded link (the sheet then dismisses itself).
    let onScan: (KilterClimbLink) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                SnappetScannerView(
                    prompt: "Point at a Kilter climb QR code.",
                    foreignHint: "That isn't a Snappet code.",
                    decode: { KilterClimbLink(decoding: $0) },
                    onScan: { link in onScan(link); dismiss() })
                    .accessibilityIdentifier("kilter.scanner")
                // A screenshot of a climb code works too (prompt 201).
                PhotoCodePickerRow(idPrefix: "kilter.scanner", tint: SnappetColor.brand,
                                   decode: { KilterClimbLink(decoding: $0) },
                                   onFound: { link in onScan(link); dismiss() })
            }
            .padding(.vertical, 12)
                .navigationTitle("Scan climb")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    // UI-test seam (prompt 339): the simulator has no camera, so a canned code goes through the
                    // real decoder and the real `onScan` path. Only on the in-memory test store with its own argument.
                    if Self.showsScanSample(ProcessInfo.processInfo.arguments) {
                        ToolbarItem(placement: .primaryAction) {
                            Button("Sample") {
                                if let link = KilterClimbLink(decoding: Self.uiTestSampleCode) { onScan(link); dismiss() }
                            }
                            .accessibilityIdentifier("kilter.scan.sample")
                        }
                    }
                }
        }
    }

    /// Launch argument that shows the canned-scan button (UI tests only).
    static let uiTestScanSampleArgument = "-uiTestKilterScanSample"
    /// Pure: the button shows only on the in-memory test store AND with its own argument.
    static func showsScanSample(_ arguments: [String]) -> Bool {
        UITestStore.isFreshStore(arguments) && arguments.contains(uiTestScanSampleArgument)
    }
    /// The code the seam feeds in: what a climb's share sheet draws (the https form), for the test catalog's
    /// first climb at 40°.
    static let uiTestSampleCode = SnappetWebLink.webForm(
        KilterClimbLink(uuid: "11111111-1111-4111-8111-111111111111", angle: 40).encoded)
}
