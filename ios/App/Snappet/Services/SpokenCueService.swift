import AVFoundation

/// Speaks one short line aloud (prompt 342): "Time's up. Next up, Forehand bounce."
///
/// A workout timer ending is the moment the phone is out of reach (a plank, a ball-bounce drill), so the cue
/// is a voice, not a tone: it says what comes next. `AVSpeechSynthesizer` needs no asset and no permission.
///
/// **Audio session.** A line is spoken on `.playback` / `.voicePrompt` with `.duckOthers`: it is heard with
/// the ring switch on silent (the person turned the cue on in Workout Settings), and their music drops in
/// volume while it speaks instead of stopping. The session is released when the line ends, so the music
/// comes back up. `ClipAudioSession` is the app's only other writer of the session; it sets its own category
/// each time it activates, so the two never leave each other's settings behind.
///
/// What to say is decided by the pure `TimerCue`; this type only speaks it. Owned by `AppModel`.
@MainActor
final class SpokenCueService: NSObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    /// The line most recently handed to `speak`.
    private(set) var lastLine: String?
    /// How many lines are queued or being spoken. The session is released when it drops to zero.
    private var pending = 0

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// Say `line` now. A line still being spoken is cut off: the newest cue is the one that matters.
    func speak(_ line: String) {
        let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        lastLine = text
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers])
        try? session.setActive(true)
        pending += 1
        synthesizer.speak(AVSpeechUtterance(string: text))
    }

    /// Stop talking (the player closed).
    func stop() {
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
    }

    private func lineEnded() {
        pending = max(0, pending - 1)
        guard pending == 0 else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // The synthesizer calls its delegate off the main actor.
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.lineEnded() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.lineEnded() }
    }
}
