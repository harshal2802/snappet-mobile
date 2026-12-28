import XCTest
@testable import Snappet

/// The pure rules of end-of-session notes (prompt 345): cleaning, joining a dictated take, collecting a
/// routine's notes over time, and the text that is shared.
final class SessionFeedbackTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!

    private func session(routineID: UUID?, name: String, end: TimeInterval, minutes: Double = 10,
                         note: String?) -> WorkoutSession {
        let completed = Date(timeIntervalSince1970: end)
        let s = WorkoutSession(routineID: routineID, routineName: name,
                               startedAt: completed.addingTimeInterval(-minutes * 60), completedAt: completed)
        s.feedbackText = note
        return s
    }

    // MARK: - Cleaning

    func testCleanedTrimsAndDropsAnEmptyNote() {
        XCTAssertEqual(SessionFeedback.cleaned("  Felt strong.\n"), "Felt strong.")
        XCTAssertNil(SessionFeedback.cleaned(""))
        XCTAssertNil(SessionFeedback.cleaned("  \n \n"))
    }

    func testCleanedCutsAVeryLongNote() {
        let long = String(repeating: "a", count: SessionFeedback.maxLength + 50)
        XCTAssertEqual(SessionFeedback.cleaned(long)?.count, SessionFeedback.maxLength)
    }

    // MARK: - A dictated take joins what is already written

    func testADictatedTakeFollowsTheTypedText() {
        XCTAssertEqual(SessionFeedback.appended(base: "Good warm-up.", dictated: "Third set was hard"),
                       "Good warm-up. Third set was hard")
    }

    func testADictatedTakeIntoAnEmptyNoteIsTheNote() {
        XCTAssertEqual(SessionFeedback.appended(base: "", dictated: " Felt great "), "Felt great")
        XCTAssertEqual(SessionFeedback.appended(base: "   ", dictated: "Felt great"), "Felt great")
    }

    func testAnEmptyTakeLeavesTheNoteAlone() {
        XCTAssertEqual(SessionFeedback.appended(base: "Good warm-up.", dictated: "  "), "Good warm-up.")
    }

    func testATakeAfterALineBreakStartsOnTheNewLine() {
        XCTAssertEqual(SessionFeedback.appended(base: "Line one\n", dictated: "line two"), "Line one\nline two")
    }

    // MARK: - A routine's notes over time

    func testEntriesAreThisRoutinesNotesNewestFirst() {
        let routine = UUID()
        let other = UUID()
        let sessions = [
            session(routineID: routine, name: "Ball bounce", end: 1_000, note: "First go."),
            session(routineID: routine, name: "Ball bounce", end: 3_000, note: "Much better."),
            session(routineID: routine, name: "Ball bounce", end: 2_000, note: nil),
            session(routineID: routine, name: "Ball bounce", end: 2_500, note: "   "),
            session(routineID: other, name: "Legs", end: 4_000, note: "Heavy."),
        ]
        let entries = SessionFeedback.entries(routineID: routine, routineName: "Ball bounce", sessions: sessions)
        XCTAssertEqual(entries.map(\.text), ["Much better.", "First go."])
        XCTAssertEqual(entries.first?.date, Date(timeIntervalSince1970: 3_000))
        XCTAssertEqual(entries.first?.minutes, 10)
    }

    func testASessionWithNoRoutineIdBelongsByName() {
        let routine = UUID()
        let sessions = [
            session(routineID: nil, name: "Ball bounce", end: 1_000, note: "By name."),
            session(routineID: nil, name: "Quick session", end: 2_000, note: "Not this one."),
        ]
        let entries = SessionFeedback.entries(routineID: routine, routineName: "Ball bounce", sessions: sessions)
        XCTAssertEqual(entries.map(\.text), ["By name."])
    }

    func testAnEntryCountsAtLeastOneMinute() {
        let s = session(routineID: nil, name: "R", end: 1_000, minutes: 0.2, note: "Short.")
        XCTAssertEqual(SessionFeedback.entry(for: s, text: "Short.").minutes, 1)
    }

    // MARK: - The shared text

    func testExportTextListsEachNoteUnderItsDate() {
        let entries = [
            SessionFeedback.Entry(id: UUID(), date: Date(timeIntervalSince1970: 1_797_897_600), // 2026-12-22 UTC
                                  text: "Much better.", minutes: 14, sets: 6),
            SessionFeedback.Entry(id: UUID(), date: Date(timeIntervalSince1970: 1_797_724_800), // 2026-12-20 UTC
                                  text: "First go.", minutes: 9, sets: 1),
        ]
        let text = SessionFeedback.exportText(routineName: "Ball bounce", entries: entries, timeZone: utc)
        XCTAssertEqual(text, """
        My notes after "Ball bounce" (2 sessions, newest first)

        2026-12-22 · 14 min · 6 sets
        Much better.

        2026-12-20 · 9 min · 1 set
        First go.
        """)
    }

    func testExportTextForOneSession() {
        let entries = [SessionFeedback.Entry(id: UUID(), date: Date(timeIntervalSince1970: 1_797_897_600),
                                             text: "Solid.", minutes: 5, sets: 3)]
        let text = SessionFeedback.exportText(routineName: "Core", entries: entries, timeZone: utc)
        XCTAssertTrue(text.hasPrefix("My notes after \"Core\" (1 session, newest first)"), text)
    }

    // MARK: - A take as the recognizer reports it

    func testGrowingAndCorrectedPartialsReplaceEachOther() {
        var t = SessionFeedback.Transcript()
        for partial in ["Third", "Third set", "Third set was hard", "Third set was hard."] { t.hear(partial) }
        XCTAssertEqual(t.text, "Third set was hard.")
        t.hear("The third set was hard")
        XCTAssertEqual(t.text, "The third set was hard")
    }

    func testARestartAfterAPauseKeepsTheEarlierSentence() {
        var t = SessionFeedback.Transcript()
        t.hear("Third set was hard.")
        t.hear("Next")
        t.hear("Next time try 35 seconds")
        XCTAssertEqual(t.text, "Third set was hard. Next time try 35 seconds")
    }

    func testAnEmptyFinalResultKeepsWhatWasHeard() {
        var t = SessionFeedback.Transcript()
        t.hear("Felt great")
        t.hear("")
        XCTAssertEqual(t.text, "Felt great")
    }

    func testAShortCorrectionIsNotARestart() {
        XCTAssertFalse(SessionFeedback.startsOver(after: "I am", new: "I'm"))
        XCTAssertFalse(SessionFeedback.startsOver(after: "the third set was", new: "third set was"))
    }
}
