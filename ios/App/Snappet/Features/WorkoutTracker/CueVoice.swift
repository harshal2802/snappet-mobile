import Foundation

/// Which voice says the timer's line, and how fast (prompt 349): Workout Settings → Timers → Voice / Speed.
///
/// Pure (Foundation only): the list offered, the saved choice read back, and the speaking rate. The voices
/// themselves are the phone's (`SpokenCueService.installedVoices()` maps them to `Option`s, and it applies
/// the choice to each line). Unit-tested in `CueVoiceTests`.
enum CueVoice {
    /// `@AppStorage` key for the chosen voice's identifier. Unset or empty ⇒ the phone's default voice.
    static let voiceKey = "workout.spokenCue.voiceID"
    /// `@AppStorage` key for `Speed.rawValue`. Unset ⇒ normal.
    static let speedKey = "workout.spokenCue.speed"
    /// The picker's tag for "System default".
    static let systemDefaultID = ""

    /// How natural a voice sounds. The better ones are downloads the person makes in the iPhone's Settings.
    enum Quality: Int, Comparable, Sendable {
        case standard = 1, enhanced, premium

        static func < (a: Quality, b: Quality) -> Bool { a.rawValue < b.rawValue }

        /// Shown after the name; a standard voice has no label.
        var label: String? {
            switch self {
            case .standard: return nil
            case .enhanced: return "Enhanced"
            case .premium:  return "Premium"
            }
        }
    }

    /// One installed voice, in plain values.
    struct Option: Identifiable, Equatable, Sendable {
        let id: String
        let name: String
        /// BCP 47, as the system gives it: "en-US".
        let language: String
        let quality: Quality
    }

    enum Speed: String, CaseIterable, Identifiable, Sendable {
        case slower, normal, faster

        var id: String { rawValue }

        var label: String {
            switch self {
            case .slower: return "Slower"
            case .normal: return "Normal"
            case .faster: return "Faster"
            }
        }

        /// Times the system's default speaking rate.
        var multiplier: Float {
            switch self {
            case .slower: return 0.85
            case .normal: return 1
            case .faster: return 1.15
            }
        }

        static func resolve(_ raw: String?) -> Speed { raw.flatMap(Speed.init(rawValue:)) ?? .normal }
    }

    /// "en-US" → "en"; "en_GB" → "en".
    static func languageCode(_ tag: String) -> String {
        let head = tag.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? tag
        return head.lowercased()
    }

    /// The voices offered: those that speak the phone's language (the lines are in it), the most natural
    /// first, then the phone's own region before the others ("en-US" before "en-GB" on a US phone), then by
    /// name. One row per voice id.
    static func options(from all: [Option], preferredLanguage: String) -> [Option] {
        let code = languageCode(preferredLanguage)
        let preferred = preferredLanguage.replacingOccurrences(of: "_", with: "-").lowercased()
        var seen = Set<String>()
        return all
            .filter { languageCode($0.language) == code && seen.insert($0.id).inserted }
            .sorted { a, b in
                if a.quality != b.quality { return a.quality > b.quality }
                let aHome = a.language.lowercased() == preferred, bHome = b.language.lowercased() == preferred
                if aHome != bHome { return aHome }
                let byName = a.name.localizedCaseInsensitiveCompare(b.name)
                if byName != .orderedSame { return byName == .orderedAscending }
                return a.id < b.id
            }
    }

    /// The saved choice as the picker should show it: the saved id while that voice is installed, otherwise
    /// "System default" (nothing saved, or the voice was removed from the phone). The saved value itself is
    /// left alone, so a voice downloaded again is used again.
    static func selection(saved: String, available: [Option]) -> String {
        available.contains { $0.id == saved } ? saved : systemDefaultID
    }

    /// A voice's name without the quality the system sometimes appends: "Ava (Premium)" → "Ava".
    static func plainName(_ option: Option) -> String {
        var name = option.name.trimmingCharacters(in: .whitespaces)
        for label in ["Enhanced", "Premium"] where name.hasSuffix("(\(label))") {
            name = String(name.dropLast(label.count + 2)).trimmingCharacters(in: .whitespaces)
        }
        return name.isEmpty ? option.name : name
    }

    /// The row's text: "Ava · Premium · English (United States)". `languageName` turns "en-US" into words.
    static func title(_ option: Option, languageName: (String) -> String?) -> String {
        var parts = [plainName(option)]
        if let quality = option.quality.label { parts.append(quality) }
        if let language = languageName(option.language), !language.isEmpty { parts.append(language) }
        return parts.joined(separator: " · ")
    }

    /// The utterance rate for a speed, kept inside what the synthesizer accepts.
    static func rate(_ speed: Speed, defaultRate: Float, minimum: Float, maximum: Float) -> Float {
        min(max(defaultRate * speed.multiplier, minimum), maximum)
    }

    /// What "Play a sample" says: a real timer line.
    static let sampleLine = TimerCue.timeUpLine(.drill(name: "Cat stretch"))

    /// The saved choice, read when a line is about to be spoken.
    struct Choice: Equatable, Sendable {
        /// `nil` ⇒ the phone's default voice.
        let voiceID: String?
        let speed: Speed

        static func load(_ defaults: UserDefaults = .standard) -> Choice {
            let id = defaults.string(forKey: voiceKey) ?? systemDefaultID
            return Choice(voiceID: id.isEmpty ? nil : id, speed: Speed.resolve(defaults.string(forKey: speedKey)))
        }
    }
}
