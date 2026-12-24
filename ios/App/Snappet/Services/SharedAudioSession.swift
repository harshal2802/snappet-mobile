import AVFoundation

/// Who holds the app's audio session for a short job: the spoken timer cue (prompt 342) or dictation
/// (prompt 345). One serial queue does every change, because `setActive` can block its thread for
/// 50–200 ms (see `ClipAudioSession`) and because two jobs can follow each other closely: the last
/// "Time's up" may still be speaking when the person taps Record on the finish screen.
///
/// The newest owner wins, and only the current owner can give the session back. A release puts the session
/// back as it was before, unless someone else (a clip, the camera) has set it up for themselves since.
///
/// Call `take` and `release` on `queue`.
enum SharedAudioSession {
    enum Owner: Sendable { case cue, dictation }

    private struct Settings {
        var category: AVAudioSession.Category
        var mode: AVAudioSession.Mode
        var options: AVAudioSession.CategoryOptions
    }

    static let queue = DispatchQueue(label: "com.snappet.shared-audio", qos: .userInitiated)

    // Only touched on `queue`.
    nonisolated(unsafe) private static var owner: Owner?
    nonisolated(unsafe) private static var held: Settings?
    nonisolated(unsafe) private static var before: Settings?

    static func take(_ newOwner: Owner, category: AVAudioSession.Category, mode: AVAudioSession.Mode,
                     options: AVAudioSession.CategoryOptions) throws {
        dispatchPrecondition(condition: .onQueue(queue))
        let audio = AVAudioSession.sharedInstance()
        if owner == nil {
            before = Settings(category: audio.category, mode: audio.mode, options: audio.categoryOptions)
        }
        owner = newOwner
        held = Settings(category: category, mode: mode, options: options)
        try audio.setCategory(category, mode: mode, options: options)
        try audio.setActive(true)
    }

    static func release(_ oldOwner: Owner) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard owner == oldOwner else { return }
        let audio = AVAudioSession.sharedInstance()
        if let held, audio.category == held.category, audio.mode == held.mode {
            try? audio.setActive(false, options: .notifyOthersOnDeactivation)
            if let before { try? audio.setCategory(before.category, mode: before.mode, options: before.options) }
        }
        owner = nil
        held = nil
        before = nil
    }
}
