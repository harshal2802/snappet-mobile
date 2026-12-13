import SwiftUI
import UIKit

/// Share a routine with a friend who has Snappet — a segmented **My Code / Scan** sheet
/// (workout-redesign E6). "My Code" renders the routine as a pure-black-on-white QR encoding a compact
/// `snappet://routine/v1/<blob>` `SharedRoutine` (+ a `ShareLink` for the link/file path); "Scan" opens
/// the generalized camera scanner to import a routine someone else is showing. Fully offline — both
/// phones ship the same exercise catalog, so the `exerciseId` references resolve locally.
///
/// **Honest size handling:** a routine whose encoded URL exceeds a comfortably-scannable QR
/// (`SharedRoutine.fitsInScannableQR`) hides the QR and leans on the always-present `ShareLink` instead
/// (link/file), so a 12-exercise routine that's too dense to scan is still shareable (README §10 Q4).
struct RoutineShareView: View {
    let routine: Routine
    /// Called with a routine read in the "Scan" tab, just before this sheet closes. The host must NOT present
    /// anything from it: it keeps the value and opens the import preview in this sheet's `onDismiss` (prompt 335).
    let onScan: (SharedRoutine) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var mode: Mode = .myCode
    /// Carry the schedule in the code (prompt 138) — on by default when the routine has one.
    @State private var includeSchedule = true

    private enum Mode: String, CaseIterable, Identifiable {
        case myCode, scan
        var id: String { rawValue }
        var label: String { self == .myCode ? "My Code" : "Scan" }
    }

    private var shared: SharedRoutine {
        SharedRoutine(name: routine.name, detail: routine.detail, exercises: routine.exercises,
                      schedule: includeSchedule ? routine.schedule : nil)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Picker("Mode", selection: $mode) {
                    ForEach(Mode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .accessibilityIdentifier("routine.share.modePicker")

                switch mode {
                case .myCode: myCode
                case .scan:
                    SnappetScannerView(
                        prompt: "Point at a Snappet routine QR code.",
                        foreignHint: "That isn't a Snappet routine code.",
                        decode: { SharedRoutine(decoding: $0) },
                        onScan: { decoded in Haptics.success(); found(decoded) })
                        .accessibilityIdentifier("routine.scanner")
                    // A screenshot of a routine code works here too (prompt 335; every scanner, prompt 201).
                    PhotoCodePickerRow(idPrefix: "routine.share", tint: SnappetColor.workout,
                                       decode: { SharedRoutine(decoding: $0) }, onFound: found)
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 16)
            .navigationTitle("Share routine")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                // UI-test seam (prompt 335): the simulator has no camera, so a canned code goes through the same
                // `found` a camera scan calls. Only on a UI-test launch that asks for it.
                if mode == .scan, Self.showsScanSample(ProcessInfo.processInfo.arguments) {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Sample") {
                            if let sample = SharedRoutine(decoding: Self.uiTestSampleCode) { found(sample) }
                        }
                        .accessibilityIdentifier("routine.share.scan.sample")
                    }
                }
            }
            .presentationDetents([.large])
        }
    }

    /// A routine read by the Scan tab (camera, photo, or the UI-test seam): hand it to the host and close. The host
    /// keeps it until this sheet has gone, then opens the import preview (`RoutineDetailView`, prompt 335).
    private func found(_ scanned: SharedRoutine) {
        onScan(scanned)
        dismiss()
    }

    /// Launch argument that shows the canned-scan button in the Scan tab (UI tests only).
    static let uiTestScanSampleArgument = "-uiTestRoutineScanSample"
    /// Pure: the button shows only on the in-memory test store AND with its own argument.
    static func showsScanSample(_ arguments: [String]) -> Bool {
        UITestStore.isFreshStore(arguments) && arguments.contains(uiTestScanSampleArgument)
    }
    /// The code the seam feeds in: a real encoded routine, so the seam runs the real decoder.
    static let uiTestSampleCode = SharedRoutine(
        name: "Scanned Leg Day", detail: nil,
        exercises: [RoutineExercise(exerciseId: "barbell_squat", sets: 3, reps: "5", restSeconds: 90)]).encoded

    @ViewBuilder private var myCode: some View {
        let shared = shared
        VStack(spacing: 14) {
            Text(routine.name).font(.headline).multilineTextAlignment(.center)

            if shared.fitsInScannableQR, let image = QRCodeImage.make(for: SnappetWebLink.webForm(shared.encoded)) {
                Image(uiImage: image)
                    .interpolation(.none)
                    .resizable().scaledToFit()
                    .frame(maxWidth: 260, maxHeight: 260)
                    .padding(16)
                    .background(.white, in: RoundedRectangle(cornerRadius: 16))
                    .accessibilityLabel("QR code for \(routine.name)")
                    .accessibilityIdentifier("routine.share.qr")
                Text("On another phone: Snappet → Routines → ＋ → Scan QR code, or just the Camera app.")
                    .font(.caption).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).padding(.horizontal)
            } else {
                // Too big to scan reliably (the QR size cliff) — the link/file is the path.
                ContentUnavailableView {
                    Label("Too big for a code", systemImage: "qrcode")
                } description: {
                    Text("This routine is large — share the link instead, and your friend opens it in Snappet.")
                }
            }

            if let schedule = routine.schedule {
                VStack(alignment: .leading, spacing: 4) {
                    Toggle(isOn: $includeSchedule) {
                        Label("Include schedule", systemImage: "calendar")
                    }
                    .tint(SnappetColor.workout)
                    .accessibilityIdentifier("routine.share.includeSchedule")
                    Text(includeSchedule ? schedule.summary() + " · your Habits data is never shared"
                                         : "Only the routine is shared.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(12)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
            }

            if let url = shared.url.map(SnappetWebLink.webForm) {
                ShareLink(item: url, subject: Text(routine.name),
                          message: Text("A workout routine from Snappet")) {
                    Label("Share link", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.borderedProminent)
                .tint(SnappetColor.workout)
                .accessibilityIdentifier("routine.share.link")
            }
        }
        .padding(.horizontal)
    }
}
