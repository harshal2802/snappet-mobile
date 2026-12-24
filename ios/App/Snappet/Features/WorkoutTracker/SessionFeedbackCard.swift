import AVFoundation
import SwiftUI

/// **"How did it go?"** on the finish screen (prompt 345): a note about the session, **said out loud** (the
/// microphone button turns speech into text while the person talks) or typed. It is kept with the session
/// and read back per routine on the routine's page.
///
/// The text field is the note; a dictated take is added after what is already written. The host stores
/// what `onChange` reports. Dictation runs on the device only (`SpeechDictation`); where it can't run the
/// card says why and the note is typed.
struct SessionFeedbackCard: View {
    /// The note as it is stored now (`nil` when there is none).
    let saved: String?
    /// The note changed: the cleaned text, `nil` when it was emptied.
    let onChange: (String?) -> Void

    @State private var text = ""
    @State private var dictation = SpeechDictation()
    /// What the note read when the running take began.
    @State private var baseBeforeTake = ""
    @State private var loaded = false
    @FocusState private var typing: Bool
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("How did it go?", systemImage: "text.bubble")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(SnappetColor.ink)

            TextField("Say it or type it: what felt good, what to change next time", text: $text, axis: .vertical)
                .lineLimit(2...8)
                .font(.system(size: 15))
                .focused($typing)
                .disabled(dictation.isListening)
                .accessibilityIdentifier("feedback.text")

            HStack(spacing: 12) {
                Button { micTapped() } label: {
                    Label(dictation.isListening ? "Stop" : "Record",
                          systemImage: dictation.isListening ? "stop.fill" : "mic.fill")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(dictation.isListening ? SnappetColor.onBrand : SnappetColor.brand)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 40)
                        .background(dictation.isListening ? SnappetColor.brand : Color.clear, in: Capsule())
                        .overlay(Capsule().strokeBorder(SnappetColor.brand.opacity(0.55)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("feedback.mic")

                Text(status)
                    .font(.system(size: 13))
                    .foregroundStyle(SnappetColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("feedback.status")
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .snappetPanel()
        .accessibilityElement(children: .contain)   // keeps the children's own identifiers
        .accessibilityIdentifier("feedback.card")
        .onAppear {
            guard !loaded else { return }
            loaded = true
            text = saved ?? ""
        }
        .onChange(of: text) { _, new in
            guard loaded else { return }
            onChange(SessionFeedback.cleaned(new))
        }
        .onChange(of: dictation.heard) { _, heard in
            guard dictation.isListening || !heard.isEmpty else { return }
            text = SessionFeedback.appended(base: baseBeforeTake, dictated: heard)
        }
        .onDisappear { dictation.stop() }
        // A call, Siri or leaving the app takes the microphone: end the take, keep what was heard.
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { dictation.stop() }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
            .receive(on: RunLoop.main)) { _ in
            if dictation.isListening { dictation.stop() }
        }
    }

    private var status: String {
        switch dictation.state {
        case .starting:
            return "Starting…"
        case .listening:
            return "Listening. Tap Stop when you're done."
        case .finishing:
            return "Finishing…"
        case .unavailable(let why):
            return why
        case .idle:
            return SessionFeedback.cleaned(text) == nil ? "Tap Record and talk, or type." : "Saved with this session."
        }
    }

    private func micTapped() {
        if dictation.isListening {
            dictation.finish()
            return
        }
        app.spokenCues.stop()   // a "Time's up" still being said would be written into the note
        typing = false
        baseBeforeTake = text
        Task { await dictation.start() }
    }
}
