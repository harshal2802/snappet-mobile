#if DEBUG
import AVFoundation
import AVKit
import SwiftUI

/// Test-only (prompt 336): the video a Clips post's share made, played inside the app.
///
/// A guided phone tour (`StudioPhotosDeviceUITests.testGuidedFollowUpsTour1Studio`) has a person compare
/// the file "Share with heart rate" renders with the post it came from. The system share sheet has no
/// player, and its "Save Video" would put the file into the person's own Photos, which a test launch
/// must not do. So on a launch with `-uiTestClipSharePreview` **on the test store** the post presents
/// this sheet in place of the share sheet: the same file from the same `ClipShareService` render, in a
/// player, with its size, length and whether it has sound. At half height the post stays in view and in
/// use behind it. The file is deleted when the sheet goes, as the share sheet's completion does.
///
/// A normal launch never has the argument (`isOn` also needs a test-store argument), and the type is
/// not in a release build.
struct ClipSharePreviewSeam: View {
    static let argument = "-uiTestClipSharePreview"

    /// Pure: only on the in-memory test store AND with its own argument.
    static func isOn(_ arguments: [String]) -> Bool {
        UITestStore.isFreshStore(arguments) && arguments.contains(argument)
    }
    static let isOn = isOn(ProcessInfo.processInfo.arguments)

    let url: URL

    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var facts = "reading…"
    @State private var detent: PresentationDetent = .large

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                if let player {
                    VideoPlayer(player: player)
                } else {
                    Color.black
                }
                Text(facts)
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("clips.share.preview.facts")
            }
            .padding(.bottom, 8)
            .navigationTitle("Shared video (test)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("clips.share.preview.done")
                }
            }
        }
        .presentationDetents([.medium, .large], selection: $detent)
        .presentationDragIndicator(.visible)
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        .task {
            facts = await Self.facts(of: url)
            let made = AVPlayer(url: url)
            made.isMuted = true
            player = made
            made.play()
        }
        .onDisappear {
            player?.pause()
            player = nil
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// "540 × 960 px · 40.0 s · no sound": the file's upright size, its length and its sound track.
    static func facts(of url: URL) async -> String {
        let asset = AVURLAsset(url: url)
        guard let video = try? await asset.loadTracks(withMediaType: .video).first,
              let natural = try? await video.load(.naturalSize),
              let seconds = try? await asset.load(.duration).seconds else { return "no video track" }
        let transform = (try? await video.load(.preferredTransform)) ?? .identity
        let upright = CGRect(origin: .zero, size: natural).applying(transform)
        let sound = ((try? await asset.loadTracks(withMediaType: .audio)) ?? []).isEmpty ? "no sound" : "sound"
        return String(format: "%d × %d px · %.1f s · %@", Int(abs(upright.width).rounded()),
                      Int(abs(upright.height).rounded()), seconds, sound)
    }
}
#endif
