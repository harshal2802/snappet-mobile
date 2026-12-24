import XCTest
@testable import Snappet

/// The launch-time sweep of the app's own leftover temporary videos (prompt 332). The planner is pure:
/// which names it recognises, what it keeps, and the age rule. The last tests run the edge on a scratch
/// folder of real files (never the real `tmp/`).
final class TempFileSweepTests: XCTestCase {
    private typealias Planner = TempFileSweepPlanner
    private let id = "0293041F-CF36-47CB-889A-8C31092F397A"
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var old: Date { now.addingTimeInterval(-3 * 24 * 60 * 60) }

    /// An entry three days old unless `modifiedAt` says otherwise; `noDate` = the date could not be read.
    private func entry(_ name: String, directory: Bool = false, modifiedAt: Date? = nil, noDate: Bool = false,
                       size: Int64 = 10) -> Planner.Entry {
        Planner.Entry(name: name, isDirectory: directory, modifiedAt: noDate ? nil : (modifiedAt ?? old), size: size)
    }

    // MARK: - Names the app writes

    func testEveryWriterNameIsRecognised() {
        let names = [
            "snappet-\(id).mov",          // CameraController
            "snappet-racket-\(id).mov",   // RacketRecorder
            "snappet-rescue-\(id).mov",   // RacketRecordingRescuer, a rewritten copy
            "snappet-studio-\(id).mp4",   // StudioComposer
            "snappet-clip-\(id).mp4",     // ClipShareService (re-encode)
            "snappet-clip-\(id).mov",     // ClipShareService (passthrough)
            "snappet-photo-\(id).mp4",    // PhotoClipRenderer
            "racket-\(id).mp4",           // RacketVideoLibrary
            "vault-\(id).mov",            // MediaVaultService, the original's own extension
            "vault-\(id).MOV",
            "vault-\(id).heic",
            "gpick-\(id).mp4",            // MediaVaultService, a Google Photos pick
            "gpick-\(id).jpg",
        ]
        for name in names {
            XCTAssertTrue(Planner.isOwnTempName(name, isDirectory: false), name)
        }
        XCTAssertTrue(Planner.isOwnTempName("racket-frames-\(id)", isDirectory: true))
    }

    func testALowercaseUUIDIsRecognised() {
        XCTAssertTrue(Planner.isOwnTempName("snappet-\(id.lowercased()).mov", isDirectory: false))
    }

    // MARK: - Names it must never touch

    func testUnknownNamesAreKept() {
        let files = [
            "uitest-share-a-rally-original-1.0x-labels.mp4",   // a UI test reads this back
            "studio-device-owned-assets.txt",
            "studio-device-\(id).mov",                          // a device test seed
            "snappet-date-test-\(id).png",
            "kilter-import-\(id).sqlite3",                      // Kilter catalog files
            "kilter-dl-\(id).sqlite.gz",
            "kilter-raw-\(id).sqlite3",
            "kilter-fixture-\(id).sqlite3",
            "highlight-feedback.jsonl",                         // FeedbackStore
            "report.txt",
            "reel-0.mp4",
            "CFNetworkDownload_abc123.tmp",
            "\(id).mov",                                        // no prefix
            "snappet-.mov",                                     // no id
            "snappet-\(id)",                                    // no extension
            "snappet-\(id).",
            "snappet-\(id).mov.partial",
            "snappet-\(id)-copy.mov",
            "snappet-\(id.dropLast()).mov",                     // 35 characters
            "snappet-\(id)0.mov",
            "snappet-\(id).mp4",                                // the camera writes .mov only
            "snappet-studio-\(id).mov",
            "snappet-racket-\(id).mp4",
            "racket-\(id).mov",
            "snappet-reel-\(id).mp4",                           // a kept reel (Application Support)
            "snappet-other-\(id).mov",
            "vault-\(id).toolong",
            "vault-\(id).a b",
            "Snappet-\(id).mov",                                // the prefix is matched exactly
            "racket-frames-\(id).zip",
            "",
            ".",
        ]
        for name in files {
            XCTAssertFalse(Planner.isOwnTempName(name, isDirectory: false), name)
        }
        let folders = [
            "uitest-files", "uitest-mediavault", "uitest-cloud-vault", "uitest-kilter",
            "studio-self-check", "studio-hr-timing", "reel-debug", "studio-golden-\(id)",
            ".LINKS", "TemporaryItems", "NSIRD_Snappet_a1B2c3", "com.apple.dyld", "WebKit",
            "racket-frames-", "racket-frames-\(id)-old", "racket-frames-abc", "frames-\(id)",
        ]
        for name in folders {
            XCTAssertFalse(Planner.isOwnTempName(name, isDirectory: true), name)
        }
    }

    func testAFileShapeNeverMatchesAFolderAndAFolderShapeNeverAFile() {
        XCTAssertFalse(Planner.isOwnTempName("snappet-\(id).mov", isDirectory: true))
        XCTAssertFalse(Planner.isOwnTempName("vault-\(id).mov", isDirectory: true))
        XCTAssertFalse(Planner.isOwnTempName("racket-frames-\(id)", isDirectory: false))
    }

    // MARK: - The plan

    func testPlanDeletesOnlyOldRecognisedEntriesAndAddsTheirSizes() {
        let entries = [
            entry("snappet-\(id).mov", size: 400),
            entry("uitest-files", directory: true, size: 64),
            entry("vault-\(id).mov", size: 2_000),
            entry("TemporaryItems", directory: true),
            entry("racket-frames-\(id)", directory: true, size: 96),
            entry("highlight-feedback.jsonl", size: 5),
        ]
        let plan = Planner.plan(entries, now: now)
        XCTAssertEqual(plan.names, ["snappet-\(id).mov", "vault-\(id).mov", "racket-frames-\(id)"])
        XCTAssertEqual(plan.bytes, 2_496)
    }

    func testAgeBoundaryIsStrictlyOlderThanADay() {
        XCTAssertEqual(Planner.minimumAge, 24 * 60 * 60)
        let name = "snappet-studio-\(id).mp4"
        func planned(_ age: TimeInterval) -> Bool {
            !Planner.plan([entry(name, modifiedAt: now.addingTimeInterval(-age))], now: now).names.isEmpty
        }
        XCTAssertFalse(planned(0))
        XCTAssertFalse(planned(60 * 60))
        XCTAssertFalse(planned(24 * 60 * 60 - 1))
        XCTAssertFalse(planned(24 * 60 * 60), "exactly a day old is kept")
        XCTAssertTrue(planned(24 * 60 * 60 + 1))
        XCTAssertTrue(planned(30 * 24 * 60 * 60))
    }

    func testAnEntryWithNoDateOrADateInTheFutureIsKept() {
        let name = "snappet-\(id).mov"
        XCTAssertTrue(Planner.plan([entry(name, noDate: true)], now: now).names.isEmpty)
        XCTAssertTrue(Planner.plan([entry(name, modifiedAt: now.addingTimeInterval(7 * 24 * 60 * 60))],
                                   now: now).names.isEmpty)
    }

    func testAShorterAgeCanBeAsked() {
        let recent = entry("gpick-\(id).mp4", modifiedAt: now.addingTimeInterval(-120))
        XCTAssertTrue(Planner.plan([recent], now: now).names.isEmpty)
        XCTAssertEqual(Planner.plan([recent], now: now, minimumAge: 60).names, ["gpick-\(id).mp4"])
    }

    /// A recording the launch rescue could not save is the only copy of a whole match (prompt 350): 30 days.
    func testARecordingTheRescueCouldNotSaveIsKeptForThirtyDays() {
        let name = "snappet-racket-\(id).mov"
        func planned(days: Double, unsaved: Set<String>) -> [String] {
            Planner.plan([entry(name, modifiedAt: now.addingTimeInterval(-days * 24 * 60 * 60))], now: now,
                         unsaved: unsaved).names
        }
        XCTAssertEqual(planned(days: 2, unsaved: []), [name])
        XCTAssertEqual(planned(days: 2, unsaved: [name]), [])
        XCTAssertEqual(planned(days: 29, unsaved: [name]), [])
        XCTAssertEqual(planned(days: 31, unsaved: [name]), [name])
        XCTAssertEqual(planned(days: 2, unsaved: ["snappet-racket-other.mov"]), [name])
    }

    func testAnEmptyListingPlansNothing() {
        XCTAssertEqual(Planner.plan([], now: now), Planner.Plan())
    }

    // MARK: - When it runs

    func testItDoesNotRunOnATestLaunchOrInTheUnitTestHost() {
        XCTAssertTrue(Planner.runsAtLaunch(isTestLaunch: false, isUnitTestHost: false))
        XCTAssertFalse(Planner.runsAtLaunch(isTestLaunch: true, isUnitTestHost: false))
        XCTAssertFalse(Planner.runsAtLaunch(isTestLaunch: false, isUnitTestHost: true))
        XCTAssertFalse(Planner.runsAtLaunch(isTestLaunch: true, isUnitTestHost: true))
    }

    // MARK: - The edge, on a scratch folder

    private func makeScratch() throws -> URL {
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("uitest-temp-sweep-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: scratch) }
        return scratch
    }

    private func write(_ name: String, in scratch: URL, modifiedAt: Date, folder: Bool = false) throws {
        let url = scratch.appendingPathComponent(name)
        if folder {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try Data("jpeg".utf8).write(to: url.appendingPathComponent("frame-0001.0s.jpg"))
        } else {
            try Data("video".utf8).write(to: url)
        }
        try FileManager.default.setAttributes([.modificationDate: modifiedAt], ofItemAtPath: url.path)
    }

    func testSweepDeletesOldLeftoversAndLeavesEverythingElse() throws {
        let scratch = try makeScratch()
        let other = UUID().uuidString
        try write("snappet-\(id).mov", in: scratch, modifiedAt: old)
        try write("vault-\(id).mov", in: scratch, modifiedAt: old)
        try write("racket-frames-\(id)", in: scratch, modifiedAt: old, folder: true)
        try write("snappet-\(other).mov", in: scratch, modifiedAt: now.addingTimeInterval(-60))   // just made
        try write("uitest-share-a.mp4", in: scratch, modifiedAt: old)
        try write("reel-debug", in: scratch, modifiedAt: old, folder: true)
        try write("TemporaryItems", in: scratch, modifiedAt: old, folder: true)

        let result = TempFileSweeper.sweep(directory: scratch, now: now)

        XCTAssertEqual(result.removed, 3)
        XCTAssertEqual(result.bytes, 10, "the two files' bytes; a folder's contents are not measured")
        let left = try FileManager.default.contentsOfDirectory(atPath: scratch.path).sorted()
        XCTAssertEqual(left, ["TemporaryItems", "reel-debug", "snappet-\(other).mov", "uitest-share-a.mp4"])
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: scratch.appendingPathComponent("reel-debug/frame-0001.0s.jpg").path))
    }

    /// A link named like a leftover: the link goes, what it points at stays.
    func testSweepRemovesALinkNamedLikeALeftoverAndNotItsTarget() throws {
        let scratch = try makeScratch()
        try write("keep.mov", in: scratch, modifiedAt: old)
        let link = scratch.appendingPathComponent("snappet-\(id).mov")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: scratch.appendingPathComponent("keep.mov"))
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: scratch.appendingPathComponent("keep.mov").path)

        // The link's own date is "now" (it was just made), so ask for no minimum age.
        TempFileSweeper.sweep(directory: scratch, now: now.addingTimeInterval(10 * 365 * 24 * 60 * 60))

        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: scratch.path), ["keep.mov"])
        XCTAssertEqual(try Data(contentsOf: scratch.appendingPathComponent("keep.mov")), Data("video".utf8))
    }

    func testSweepOfAMissingFolderDoesNothing() {
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent("uitest-temp-sweep-missing-\(UUID().uuidString)", isDirectory: true)
        let result = TempFileSweeper.sweep(directory: missing, now: now)
        XCTAssertEqual(result.removed, 0)
        XCTAssertEqual(result.bytes, 0)
    }
}
