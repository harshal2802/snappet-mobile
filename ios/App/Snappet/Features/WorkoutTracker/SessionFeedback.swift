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
