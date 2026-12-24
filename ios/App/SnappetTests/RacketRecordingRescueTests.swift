import XCTest
@testable import Snappet

/// The rescue of a racket recording the app never closed (prompt 350). The planner is pure: which files in `tmp/`
/// are rescued, which recording a file belongs to, and what attaching it does to the recording's log.
final class RacketRecordingRescueTests: XCTestCase {
    private typealias Planner = RacketRecordingRescuePlanner
    private let id = "0293041F-CF36-47CB-889A-8C31092F397A"
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func file(_ name: String, created: TimeInterval? = -3600, modified: TimeInterval? = -600,
                      size: Int64 = 5_000_000) -> Planner.File {
        Planner.File(name: name, createdAt: created.map { now.addingTimeInterval($0) },
                     modifiedAt: modified.map { now.addingTimeInterval($0) }, size: size)
    }

    /// A recording that began an hour before `now`, with the given runs (start, end).
    private func makeLog(startedAgo: TimeInterval = 3600, runs: [(Double, Double?)]) -> RacketRecordingLog {
        var l = RacketRecordingLog(startedAt: now.addingTimeInterval(-startedAgo))
        l.runs = runs.map { .init(startSec: $0.0, endSec: $0.1, endReasonRaw: nil) }
        return l
    }

    // MARK: - Which files

    func testOnlyTheRecordersOwnFilesAreRecognised() {
        XCTAssertTrue(Planner.isRecorderFile("snappet-racket-\(id).mov"))
        XCTAssertTrue(Planner.isRecorderFile("snappet-racket-\(id).MOV"))
        XCTAssertFalse(Planner.isRecorderFile("snappet-\(id).mov"), "the plain in-app camera's file")
        XCTAssertFalse(Planner.isRecorderFile("snappet-racket-\(id).mp4"))
        XCTAssertFalse(Planner.isRecorderFile("snappet-racket-notes.mov"))
        XCTAssertFalse(Planner.isRecorderFile("snappet-racket-\(id)-copy.mov"))
        XCTAssertFalse(Planner.isRecorderFile("racket-\(id).mp4"), "a copy made for sharing")
    }

    func testCandidatesAreNonEmptyRecorderFilesOldestFirst() {
        let second = "1293041F-CF36-47CB-889A-8C31092F397A"
        let justNow = "2293041F-CF36-47CB-889A-8C31092F397A"
        let files = [
            file("snappet-racket-\(second).mov", created: -1200),
            file("snappet-racket-\(id).mov", created: -7200),
            file("snappet-\(id).mov"),                                             // not the recorder's
            file("snappet-racket-\(justNow).mov", created: -900, modified: -5),             // cut off five seconds ago
            file("snappet-racket-3293041F-CF36-47CB-889A-8C31092F397A.mov", size: 1_000),     // nothing in it
            file("snappet-racket-4293041F-CF36-47CB-889A-8C31092F397A.mov", modified: nil),   // unreadable date
            file("snappet-racket-5293041F-CF36-47CB-889A-8C31092F397A.mov", modified: 60),    // dated after now
        ]
        // A crash and straight back into the app: the file written seconds ago is rescued too.
        XCTAssertEqual(Planner.candidates(files, now: now).map(\.name),
                       ["snappet-racket-\(id).mov", "snappet-racket-\(second).mov", "snappet-racket-\(justNow).mov"])
        XCTAssertEqual(Planner.candidates(files, now: now, minimumAge: 30).map(\.name),
                       ["snappet-racket-\(id).mov", "snappet-racket-\(second).mov"], "an age rule, when one is asked for")
    }

    func testAVideoStartsWhenItsFileWasCreatedElseItsLastWriteMinusItsLength() {
        XCTAssertEqual(Planner.startedAt(file("a", created: -3600), durationSec: 1200), now.addingTimeInterval(-3600))
        XCTAssertEqual(Planner.startedAt(file("a", created: nil, modified: -600), durationSec: 1200),
                       now.addingTimeInterval(-1800))
        XCTAssertNil(Planner.startedAt(file("a", created: nil, modified: nil), durationSec: 1200))
    }

    func testTheRescueRunsWhenTheSweepDoes() {
        XCTAssertTrue(Planner.runsAtLaunch(isTestLaunch: false, isUnitTestHost: false))
        XCTAssertFalse(Planner.runsAtLaunch(isTestLaunch: true, isUnitTestHost: false))
        XCTAssertFalse(Planner.runsAtLaunch(isTestLaunch: false, isUnitTestHost: true))
    }

    // MARK: - Where a file belongs

    func testAFileBelongsToTheOpenRunItStartedIn() {
        let l = makeLog(runs: [(0, nil)])
        // The camera creates the file a moment after the run is stamped.
        let place = l.rescuePlace(fileStartedAt: l.startedAt.addingTimeInterval(0.6))
        XCTAssertEqual(place?.runIndex, 0)
        XCTAssertEqual(place?.startSec ?? -1, 0.6, accuracy: 0.001)
    }

    func testAFileBelongsToTheRunAfterAResumeNotTheOneBeforeIt() {
        // A call at 10:00 closed the first run; the recording resumed at 12:00 and the app was killed later.
        let l = makeLog(runs: [(0, 600), (720, nil)])
        XCTAssertEqual(l.rescuePlace(fileStartedAt: l.startedAt.addingTimeInterval(721))?.runIndex, 1)
        // A file from the first run whose save failed still finds it.
        XCTAssertEqual(l.rescuePlace(fileStartedAt: l.startedAt.addingTimeInterval(0.5))?.runIndex, 0)
    }

    /// An interruption that ends seconds later (review finding): each run keeps its own video.
    func testAQuickStopAndResumeKeepTheirOwnVideos() {
        // Recorded 0 to 5 s and saved; resumed at 10 s, then the app was killed.
        var l = makeLog(runs: [(0, 5), (10, nil)])
        l.assets = [.init(localIdentifier: "first", startSec: 0.4, durationSec: 4.6)]
        XCTAssertTrue(l.attachRescued(localIdentifier: "second", fileStartedAt: l.startedAt.addingTimeInterval(10.6),
                                      durationSec: 600))
        XCTAssertEqual(l.assets.map(\.localIdentifier), ["first", "second"])
        XCTAssertEqual(l.runs[0].endSec, 5)
        XCTAssertEqual(l.runs[1].endSec ?? -1, 610.6, accuracy: 0.001)

        // The first run's own video was the one that wasn't saved: it isn't given to the run after it.
        let both = makeLog(runs: [(0, 5), (7, nil)])
        XCTAssertEqual(both.rescuePlace(fileStartedAt: both.startedAt.addingTimeInterval(0.6), durationSec: 4)?.runIndex, 0)
        XCTAssertEqual(both.rescuePlace(fileStartedAt: both.startedAt.addingTimeInterval(7.4), durationSec: 90)?.runIndex, 1)
    }

    func testAFileFromBeforeOrAfterTheRecordingIsNotPlaced() {
        let l = makeLog(runs: [(0, 600)])
        XCTAssertNil(l.rescuePlace(fileStartedAt: l.startedAt.addingTimeInterval(-120)), "before it began")
        XCTAssertNil(l.rescuePlace(fileStartedAt: l.startedAt.addingTimeInterval(900)), "after its only run ended")
        XCTAssertNil(makeLog(runs: []).rescuePlace(fileStartedAt: now), "a log with no run")
    }

    func testAVideoTheRecordingAlreadyHasIsNotPlacedAgain() {
        var l = makeLog(runs: [(0, 600)])
        l.assets = [.init(localIdentifier: "saved", startSec: 0.4, durationSec: 599)]
        XCTAssertNil(l.rescuePlace(fileStartedAt: l.startedAt.addingTimeInterval(0.6)))
    }

    // MARK: - Attaching

    func testAttachingClosesARunTheAppNeverClosed() {
        var l = makeLog(runs: [(0, nil)])
        XCTAssertTrue(l.attachRescued(localIdentifier: "rescued", fileStartedAt: l.startedAt.addingTimeInterval(1),
                                      durationSec: 1500))
        XCTAssertEqual(l.assets.map(\.localIdentifier), ["rescued"])
        XCTAssertEqual(l.assets.first?.startSec ?? -1, 1, accuracy: 0.001)
        XCTAssertEqual(l.assets.first?.durationSec, 1500)
        XCTAssertEqual(l.runs.first?.endSec ?? -1, 1501, accuracy: 0.001)
        XCTAssertEqual(l.runs.first?.endReasonRaw, RacketInterruption.appLeft.rawValue)
        XCTAssertEqual(l.savedUpToSec, 1501, accuracy: 0.001)
    }

    /// The session's own recovery (prompt 263) closes an open run where its last saved video ends; with none saved,
    /// where it began. Whichever of the two runs first, the recording ends the same.
    func testAttachingBeforeOrAfterTheSessionsRecoveryEndsTheSame() throws {
        var open = makeLog(runs: [(0, nil)])
        open.marks = [.init(kindRaw: "block", index: 0, startSec: 0, endSec: 300),
                      .init(kindRaw: "rest", index: 0, startSec: 300, endSec: 360),
                      .init(kindRaw: "block", index: 1, startSec: 360, endSec: nil)]
        let fileStart = open.startedAt.addingTimeInterval(0.5)

        var rescuedFirst = open
        XCTAssertTrue(rescuedFirst.attachRescued(localIdentifier: "v", fileStartedAt: fileStart, durationSec: 899.5))
        rescuedFirst = try XCTUnwrap(RacketRecordingRecovery.recovered(rescuedFirst))

        var recoveredFirst = try XCTUnwrap(RacketRecordingRecovery.recovered(open))
        XCTAssertEqual(recoveredFirst.runs.first?.endSec, 0, "nothing saved yet: the run closes where it began")
        XCTAssertTrue(recoveredFirst.attachRescued(localIdentifier: "v", fileStartedAt: fileStart, durationSec: 899.5))

        XCTAssertEqual(recoveredFirst, rescuedFirst)
        XCTAssertEqual(rescuedFirst.runs.first?.endSec ?? -1, 900, accuracy: 0.001)
        XCTAssertEqual(rescuedFirst.marks.map(\.endSec), [300, 360, 900])
        XCTAssertEqual(rescuedFirst.endedAt, open.startedAt.addingTimeInterval(900))
        XCTAssertEqual(rescuedFirst.recordedSec(now: now), 900, accuracy: 0.001)
    }

    func testARescuedVideoNeverRunsIntoTheNextRun() {
        // The first run's video was never saved; the recording was resumed at 12:00 and ended normally.
        var l = makeLog(runs: [(0, 0), (720, 1500)])
        XCTAssertTrue(l.attachRescued(localIdentifier: "v", fileStartedAt: l.startedAt.addingTimeInterval(1),
                                      durationSec: 2000))
        XCTAssertEqual(l.runs.map(\.endSec), [720, 1500])
    }

    func testAttachingLeavesAClosedRunAsItWas() {
        var l = makeLog(runs: [(0, 600)])
        XCTAssertTrue(l.attachRescued(localIdentifier: "rescued", fileStartedAt: l.startedAt.addingTimeInterval(1),
                                      durationSec: 598))
        XCTAssertEqual(l.runs.first?.endSec, 600)
        XCTAssertNil(l.runs.first?.endReasonRaw)
    }

    func testAttachingKeepsVideosInTimeOrderAndNeverTwice() {
        var l = makeLog(runs: [(0, 600), (720, nil)])
        l.assets = [.init(localIdentifier: "first", startSec: 0.5, durationSec: 599)]
        XCTAssertTrue(l.attachRescued(localIdentifier: "second", fileStartedAt: l.startedAt.addingTimeInterval(721),
                                      durationSec: 300))
        XCTAssertEqual(l.assets.map(\.localIdentifier), ["first", "second"])
        let before = l
        XCTAssertFalse(l.attachRescued(localIdentifier: "second", fileStartedAt: l.startedAt.addingTimeInterval(721),
                                       durationSec: 300))
        XCTAssertFalse(l.attachRescued(localIdentifier: "other", fileStartedAt: l.startedAt.addingTimeInterval(722),
                                       durationSec: 300), "a video already sits there")
        XCTAssertEqual(l, before)
    }

    func testAttachingAFileThatIsNotThisRecordingsChangesNothing() {
        var l = makeLog(runs: [(0, 600)])
        let before = l
        XCTAssertFalse(l.attachRescued(localIdentifier: "x", fileStartedAt: l.startedAt.addingTimeInterval(5000),
                                       durationSec: 60))
        XCTAssertEqual(l, before)
    }

    // MARK: - Which recording

    func testTheOwnerIsTheRecordingWhoseRunStartsClosest() {
        let morning = Planner.Recording(sessionID: UUID(), exerciseID: UUID(), log: makeLog(startedAgo: 20_000, runs: [(0, 1800)]))
        let evening = Planner.Recording(sessionID: UUID(), exerciseID: UUID(), log: makeLog(startedAgo: 3600, runs: [(0, nil)]))
        let fileStart = now.addingTimeInterval(-3599)
        XCTAssertEqual(Planner.owner(fileStartedAt: fileStart, among: [morning, evening]), evening)
        XCTAssertNil(Planner.owner(fileStartedAt: now.addingTimeInterval(-10_000), among: [morning, evening]),
                     "between the two recordings")
        XCTAssertNil(Planner.owner(fileStartedAt: fileStart, among: []))
    }
}
