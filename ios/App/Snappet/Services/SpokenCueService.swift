import AVFoundation

/// Speaks one short line aloud (prompt 342): "Time's up. Next up, Forehand bounce."
///
/// A workout timer ending is the moment the phone is out of reach (a plank, a ball-bounce drill), so the cue
/// is a voice, not a tone: it says what comes next. `AVSpeechSynthesizer` needs no asset and no permission.
///
/// **Audio session.** A line is spoken on `.playback` / `.voicePrompt` with `.duckOthers`: it is heard with
/// the ring switch on silent (the person turned the cue on in Workout Settings), and their music drops in
/// volume while it speaks instead of stopping. `SharedAudioSession` sets it up off the main thread and puts
/// it back when the line ends, unless dictation has taken it over by then.
///
/// What to say is decided by the pure `TimerCue`, and in which voice and how fast by the pure `CueVoice`
/// (prompt 349: the person's choice in Workout Settings, read as each line is spoken); this type only speaks
/// it. Owned by `AppModel`.
@MainActor
final class SpokenCueService: NSObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    /// Counts `speak` and `stop` calls, so a line overtaken while the session was being set up is not said.
    private var latest = 0
    /// How many lines are being spoken. The session is given back when it drops to zero.
    private var pending = 0

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// Who has asked for silence (the camera, while it is open). A line asked for meanwhile is dropped, not
    /// queued: speaking takes the audio session as `.playback`, which would break a recording's sound, and a
    /// timer line said late is wrong.
    private var quietFor = Set<String>()

    /// Keep quiet while `reason` holds (`true`), or let lines be spoken again (`false`).
    func setQuiet(_ quiet: Bool, for reason: String) {
        if quiet {
            quietFor.insert(reason)
            stop()
        } else {
            quietFor.remove(reason)
        }
    }

    var isQuiet: Bool { !quietFor.isEmpty }

    /// Say `line` now. A line still being spoken is cut off: the newest cue is the one that matters.
    func speak(_ line: String) {
        let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, quietFor.isEmpty else { return }
        latest += 1
        let mine = latest
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        Task {
            await Self.takeSession()
            say(text, id: mine)
        }
    }

    /// Stop talking: something else needs the sound (dictation), or the moment has passed.
    func stop() {
        latest += 1
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
    }

    private func say(_ text: String, id: Int) {
        guard id == latest else {
            releaseIfQuiet()
            return
        }
        pending += 1
        synthesizer.speak(Self.utterance(text, choice: CueVoice.Choice.load()))
    }

    // MARK: - Voice and speed (prompt 349)

    /// The line as the person chose to hear it. A chosen voice that is no longer on the phone falls back to
    /// the phone's default voice.
    nonisolated static func utterance(_ text: String, choice: CueVoice.Choice) -> AVSpeechUtterance {
        let utterance = AVSpeechUtterance(string: text)
        if let id = choice.voiceID, let voice = AVSpeechSynthesisVoice(identifier: id) {
            utterance.voice = voice
        }
        utterance.rate = CueVoice.rate(choice.speed, defaultRate: AVSpeechUtteranceDefaultSpeechRate,
                                       minimum: AVSpeechUtteranceMinimumSpeechRate,
                                       maximum: AVSpeechUtteranceMaximumSpeechRate)
        return utterance
    }

    /// The voices on this phone, in plain values. Novelty voices (bells, whispers) are left out: a timer line
    /// should be understood. Listing the voices can take a moment the first time, so call it off the main actor.
    nonisolated static func installedVoices() -> [CueVoice.Option] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { !$0.voiceTraits.contains(.isNoveltyVoice) && !$0.voiceTraits.contains(.isPersonalVoice) }
            .map { voice in
                let quality: CueVoice.Quality
                switch voice.quality {
                case .premium:  quality = .premium
                case .enhanced: quality = .enhanced
                default:        quality = .standard
                }
                return CueVoice.Option(id: voice.identifier, name: voice.name, language: voice.language,
                                       quality: quality)
            }
    }

    /// The phone's speech language ("en-US"): the voices offered are the ones that speak it.
    nonisolated static var phoneLanguage: String { AVSpeechSynthesisVoice.currentLanguageCode() }

    private func lineEnded() {
        pending = max(0, pending - 1)
        releaseIfQuiet()
    }

    private func releaseIfQuiet() {
        guard pending == 0 else { return }
        SharedAudioSession.queue.async { SharedAudioSession.release(.cue) }
    }

    nonisolated private static func takeSession() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            SharedAudioSession.queue.async {
                try? SharedAudioSession.take(.cue, category: .playback, mode: .voicePrompt, options: [.duckOthers])
                continuation.resume()
            }
        }
    }

    // The synthesizer calls its delegate off the main actor.
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.lineEnded() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.lineEnded() }
    }
}
