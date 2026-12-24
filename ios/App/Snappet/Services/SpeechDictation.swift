import AVFoundation
import Observation
import Speech

/// **Voice to text for a session note** (prompt 345): listens on the microphone and reports what was said
/// as text, while the person is still talking.
///
/// **On the device only.** The recognizer is asked for on-device recognition and nothing else; where the
/// device or the language has none, dictation reports itself unavailable and the note is typed instead.
/// No audio is kept: the microphone's buffers go to the recognizer and are gone.
///
/// The microphone and the recognizer call back on their own queues, so everything that touches them lives
/// in `DictationPipeline`, outside the main actor; this class is the main-actor face the view reads.
@MainActor
@Observable
final class SpeechDictation {
    enum State: Equatable {
        case idle
        case starting
        case listening
        /// The person tapped Stop; the last words are still being written.
        case finishing
        /// Dictation can't run; the text says why, in words for the person.
        case unavailable(String)
    }

    private(set) var state: State = .idle
    /// What has been heard in the take that is running (or the last one).
    private(set) var heard = ""

    @ObservationIgnored private var pipeline: DictationPipeline?
    /// Counts takes, so a late callback from an earlier take is ignored.
    @ObservationIgnored private var take = 0
    /// The take so far: finished stretches of speech, then the one still being recognized.
    @ObservationIgnored private var transcript = SessionFeedback.Transcript()

    /// A take is running or winding down: the note is not typed into meanwhile.
    var isListening: Bool { state == .listening || state == .starting || state == .finishing }

    /// Start a take. Asks for the two permissions the first time.
    func start() async {
        guard !isListening else { return }
        state = .starting
        heard = ""
        transcript = SessionFeedback.Transcript()
        take += 1
        let mine = take
        guard await DictationPipeline.permitted() else {
            guard mine == take else { return }
            state = .unavailable("Allow Microphone and Speech Recognition for Snappet in Settings to dictate. You can type the note instead.")
            return
        }
        guard mine == take, state == .starting else { return }
        let pipeline = DictationPipeline()
        do {
            try await pipeline.start(onEvent: Self.relay(to: self, take: mine))
            guard mine == take else {   // stopped while the microphone was starting
                pipeline.stop()
                return
            }
            self.pipeline = pipeline
            state = .listening
        } catch {
            guard mine == take else { return }
            state = .unavailable((error as? DictationPipeline.Failure)?.message
                                 ?? "Dictation couldn't start. You can type the note instead.")
        }
    }

    /// The person tapped Stop. The microphone stops now; the recognizer gets a moment to write the last words.
    func finish() {
        guard state == .listening, let pipeline else {
            stop()
            return
        }
        state = .finishing
        pipeline.endInput()
        let mine = take
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard let self, mine == self.take else { return }
            self.stop()
        }
    }

    /// End the take at once (the screen closed, a call came in). What was heard stays in `heard`.
    func stop() {
        take += 1
        pipeline?.stop()
        pipeline = nil
        if isListening { state = .idle }
    }

    /// The pipeline's callback. Made here, outside the main actor, because the recognizer calls it on its own
    /// queue; it hops to the main actor to report.
    nonisolated private static func relay(to owner: SpeechDictation,
                                          take: Int) -> @Sendable (DictationPipeline.Event) -> Void {
        { [weak owner] event in
            Task { @MainActor [weak owner] in owner?.handle(event, take: take) }
        }
    }

    private func handle(_ event: DictationPipeline.Event, take mine: Int) {
        guard mine == take else { return }
        switch event {
        case .text(let text, let isFinal):
            transcript.hear(text)
            heard = transcript.text
            if isFinal { stop() }
        case .failed:
            let silent = heard.isEmpty && state != .finishing
            stop()
            if silent {
                state = .unavailable("Dictation stopped before it heard anything. Check that Dictation is on in Settings → General → Keyboard, or type the note.")
            }
        }
    }
}

/// The microphone → recognizer pipeline. Not on the main actor: its callbacks arrive on audio and
/// recognizer queues, and its own state is only touched on `SharedAudioSession.queue`. One instance runs one
/// take.
final class DictationPipeline: @unchecked Sendable {
    enum Event: Sendable {
        case text(String, isFinal: Bool)
        case failed
    }

    struct Failure: Error {
        let message: String
    }

    private let engine = AVAudioEngine()
    /// Kept for the whole take: the recognition task needs its recognizer alive.
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var tapInstalled = false

    /// Ask for (or read) the speech-recognition and microphone permissions.
    static func permitted() async -> Bool {
        let speech = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
        guard speech else { return false }
        return await AVCaptureDevice.requestAccess(for: .audio)
    }

    /// Start listening, off the main thread. Throws a `Failure` with words for the person when dictation
    /// can't run here.
    func start(onEvent: @escaping @Sendable (Event) -> Void) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            SharedAudioSession.queue.async {
                do {
                    try self.begin(onEvent: onEvent)
                    continuation.resume()
                } catch {
                    self.tearDown()
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// Stop the microphone; the recognizer finishes what it already has and reports a final result.
    func endInput() {
        SharedAudioSession.queue.async { self.stopMicrophone() }
    }

    /// Stop listening and give the microphone back.
    func stop() {
        SharedAudioSession.queue.async { self.tearDown() }
    }

    private func begin(onEvent: @escaping @Sendable (Event) -> Void) throws {
        let recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
        guard let recognizer, recognizer.isAvailable else {
            throw Failure(message: "Dictation isn't available right now. You can type the note instead.")
        }
        guard recognizer.supportsOnDeviceRecognition else {
            throw Failure(message: "On-device dictation isn't available on this device or in this language. You can type the note instead.")
        }

        self.recognizer = recognizer

        try SharedAudioSession.take(.dictation, category: .record, mode: .measurement, options: [.duckOthers])

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true
        request.addsPunctuation = true
        self.request = request

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw Failure(message: "No microphone is available. You can type the note instead.")
        }
        let box = RequestBox(request)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            box.request.append(buffer)
        }
        tapInstalled = true
        engine.prepare()
        try engine.start()

        task = recognizer.recognitionTask(with: request) { result, error in
            if let result {
                onEvent(.text(result.bestTranscription.formattedString, isFinal: result.isFinal))
            }
            if error != nil { onEvent(.failed) }
        }
    }

    private func stopMicrophone() {
        if engine.isRunning { engine.stop() }
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        request?.endAudio()
    }

    private func tearDown() {
        stopMicrophone()
        task?.cancel()
        task = nil
        request = nil
        recognizer = nil
        SharedAudioSession.release(.dictation)
    }
}

/// Carries the recognition request into the microphone's callback, which runs on the audio queue.
private final class RequestBox: @unchecked Sendable {
    let request: SFSpeechAudioBufferRecognitionRequest
    init(_ request: SFSpeechAudioBufferRecognitionRequest) { self.request = request }
}
