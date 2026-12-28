import Foundation

/// **End-of-session notes** (prompt 345): what the person said about a session when it ended, kept with the
/// session (`WorkoutSession.feedbackText`) and read back **per routine, over time**.
///
/// Pure (Foundation only; `SessionFeedbackTests`): cleaning what was typed or dictated, joining a dictated
/// take onto what is already written, collecting a routine's notes from its sessions, and the plain text
/// that is shared (for example with an AI assistant).
enum SessionFeedback {
    /// The longest note kept; a longer one is cut at this many characters.
    static let maxLength = 4000

    /// The note as it is stored: trimmed, cut at `maxLength`; `nil` when nothing is left.
    static func cleaned(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(maxLength))
    }

    /// What the note reads while a dictated take is coming in: the text that was there before the take,
    /// then the take. A space joins them unless the earlier text ends a line.
    static func appended(base: String, dictated: String) -> String {
        let take = dictated.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !take.isEmpty else { return base }
        let head = base.trimmingCharacters(in: .whitespaces)
        guard !head.isEmpty else { return take }
        return head.hasSuffix("\n") ? head + take : head + " " + take
    }

    /// One dictated take as it comes in. The recognizer reports the whole stretch of speech again with every
    /// word; after a pause it can start over with only the new words. The finished stretch is kept then, so a
    /// pause never costs the sentences before it.
    struct Transcript: Equatable {
        /// Stretches that are finished.
        private(set) var settled = ""
        /// The stretch being recognized, as last reported.
        private(set) var current = ""

        var text: String { SessionFeedback.appended(base: settled, dictated: current) }

        mutating func hear(_ partial: String) {
            let new = partial.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !new.isEmpty else { return }
            if SessionFeedback.startsOver(after: current, new: new) { settled = text }
            current = new
        }
    }

    /// Whether `new` is a fresh stretch of speech and not a correction of `previous`: clearly shorter, and
    /// made of other words. Under three words there is too little to tell, so it counts as a correction.
    static func startsOver(after previous: String, new: String) -> Bool {
        let before = words(previous)
        let now = words(new)
        guard before.count >= 3, !now.isEmpty, now.count < before.count else { return false }
        let known = Set(before)
        let shared = now.filter { known.contains($0) }.count
        return shared * 2 < now.count || now.count * 3 <= before.count
    }

    private static func words(_ text: String) -> [String] {
        text.lowercased().split { !($0.isLetter || $0.isNumber || $0 == "'" || $0 == "’") }.map(String.init)
    }

    /// One session's note.
    struct Entry: Identifiable, Equatable {
        /// The session's id.
        let id: UUID
        /// When the session ended (its start when it has no end).
        let date: Date
        let text: String
        /// The session's length in whole minutes, at least 1.
        let minutes: Int
        let sets: Int
    }

    /// The notes of one routine's sessions, newest first. A session belongs to the routine by id; a session
    /// with no routine id belongs by name (a routine that was deleted and made again keeps its notes).
    static func entries(routineID: UUID, routineName: String, sessions: [WorkoutSession]) -> [Entry] {
        sessions.compactMap { session -> Entry? in
            guard let raw = session.feedbackText, let text = cleaned(raw) else { return nil }
            let mine = session.routineID == routineID
                || (session.routineID == nil && session.routineName == routineName)
            guard mine else { return nil }
            return entry(for: session, text: text)
        }
        .sorted { $0.date > $1.date }
    }

    /// The entry for one session's note.
    static func entry(for session: WorkoutSession, text: String) -> Entry {
        let end = session.completedAt ?? session.startedAt
        let minutes = max(1, Int((end.timeIntervalSince(session.startedAt) / 60).rounded()))
        return Entry(id: session.id, date: end, text: text, minutes: minutes, sets: session.completedSetCount)
    }

    /// The plain text that is shared: a heading, then each note under its date, newest first.
    static func exportText(routineName: String, entries: [Entry], timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        let count = entries.count == 1 ? "1 session" : "\(entries.count) sessions"
        var lines = ["My notes after \"\(routineName)\" (\(count), newest first)"]
        for entry in entries {
            let sets = entry.sets == 1 ? "1 set" : "\(entry.sets) sets"
            lines.append("")
            lines.append("\(formatter.string(from: entry.date)) · \(entry.minutes) min · \(sets)")
            lines.append(entry.text)
        }
        return lines.joined(separator: "\n")
    }
}
