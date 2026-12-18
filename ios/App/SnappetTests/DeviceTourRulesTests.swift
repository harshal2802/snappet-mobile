#if DEBUG
import UIKit
import XCTest
@testable import Snappet

/// The pure rules of the device tests and guided tours (prompt 338), after the third tour's first run on
/// a phone (2026-12-13): which system alert a device test answers, which stops a resumed tour leaves
/// out, what a scanner stop found, and which leftover assets the clean-up launch may delete.
/// `DeviceTourRules` is the UI test target's own file, compiled into this target too (`project.yml`).
final class DeviceTourRulesTests: XCTestCase {

    // MARK: The system alert a device test may answer

    func testSnappetsDeletePromptsAreAnswered() {
        for title in [
            "Allow “Snappet” to delete 4 videos?",
            "Allow “Snappet” to delete this video?",
            "Allow “Snappet” to delete this photo?",
            "Allow “Snappet” to delete 2 photos?",
            // Videos and a photo together (the 2026-12-13 run: four test videos and the code photo).
            "Allow “Snappet” to delete 5 items?",
            "Allow “Snappet” to delete 12 items?",
            "Allow “Snappet” to delete this item?",
            "Allow \"Snappet\" to delete 5 items?",
            "  Allow “Snappet” to delete 5 items?\n",
        ] {
            XCTAssertTrue(DeviceTourRules.isSnappetsPhotosPrompt(title), title)
        }
    }

    func testSnappetsOtherPhotosPromptsAreStillAnswered() {
        for title in [
            "Allow “Snappet” to modify this video?",
            "Allow “Snappet” to modify 2 videos?",
            "“Snappet” Would Like to Access Your Photo Library",
            "“Snappet” Would Like to Add to your Photos",
        ] {
            XCTAssertTrue(DeviceTourRules.isSnappetsPhotosPrompt(title), title)
        }
    }

    func testAnyOtherAlertIsRefused() {
        for title in [
            "",
            "Delete",
            "Allow “Files” to delete 5 items?",
            "Allow “Mail” to delete this video?",
            "Delete 5 items?",
            "“Snappet” Would Like to Send You Notifications",
            "“Snappet” Would Like to Access the Camera",
            "“Snappet” Would Like to Use Bluetooth",
            "“Snappet” would like to find and connect to devices on your local network.",
            "Allow “Snappet” to use your location?",
            "Software Update",
            "Apple Account Verification",
            // "items" must be the whole of Snappet's own delete prompt, not a word somewhere in an alert.
            "Allow “Snappet” to delete 5 items from iCloud Drive?",
            "“Snappet” wants to delete 5 items",
            "Allow “Snappet” to share 5 items?",
            "Allow “Snappet” to delete all items?",
            "Allow “Other” to delete 5 items? (opened from Snappet)",
        ] {
            XCTAssertFalse(DeviceTourRules.isSnappetsPhotosPrompt(title), title)
        }
    }

    // MARK: A resumed tour

    func testTheFirstStopComesFromTheEnvironment() {
        XCTAssertEqual(DeviceTourRules.firstStop(nil), 1)
        XCTAssertEqual(DeviceTourRules.firstStop(""), 1)
        XCTAssertEqual(DeviceTourRules.firstStop("six"), 1)
        XCTAssertEqual(DeviceTourRules.firstStop("0"), 1)
        XCTAssertEqual(DeviceTourRules.firstStop("-3"), 1)
        XCTAssertEqual(DeviceTourRules.firstStop("1"), 1)
        XCTAssertEqual(DeviceTourRules.firstStop("6"), 6)
        XCTAssertEqual(DeviceTourRules.firstStop(" 7 "), 7)
    }

    func testAResumedTourLeavesOutTheStopsAnsweredBefore() {
        // `FROM=6` on the scans part (the 2026-12-13 run): stop 5 is answered, 6 and 7 run.
        XCTAssertTrue(DeviceTourRules.isAnswered(stop: 5, from: 6))
        XCTAssertFalse(DeviceTourRules.isAnswered(stop: 6, from: 6))
        XCTAssertFalse(DeviceTourRules.isAnswered(stop: 7, from: 6))
        // No resume: every stop runs.
        for stop in 1 ... 7 { XCTAssertFalse(DeviceTourRules.isAnswered(stop: stop, from: 1), "stop \(stop)") }
        // Past the last stop: all answered.
        for stop in 1 ... 7 { XCTAssertTrue(DeviceTourRules.isAnswered(stop: stop, from: 8), "stop \(stop)") }
    }

    func testAPartIsSkippedOnlyWhenAllItsStopsWereAnswered() {
        XCTAssertFalse(DeviceTourRules.isAnswered(part: 1 ... 4, from: 1))
        XCTAssertFalse(DeviceTourRules.isAnswered(part: 1 ... 4, from: 4))
        XCTAssertTrue(DeviceTourRules.isAnswered(part: 1 ... 4, from: 5))
        XCTAssertTrue(DeviceTourRules.isAnswered(part: 1 ... 4, from: 6))
        XCTAssertFalse(DeviceTourRules.isAnswered(part: 5 ... 7, from: 6))
    }

    // MARK: A scanner stop

    func testACodeReadAtOnceIsToldFromAScannerThatIsUp() {
        XCTAssertEqual(DeviceTourRules.arrival(scannerUp: false, landingUp: false), .waiting)
        XCTAssertEqual(DeviceTourRules.arrival(scannerUp: true, landingUp: false), .scanner)
        XCTAssertEqual(DeviceTourRules.arrival(scannerUp: false, landingUp: true), .readAtOnce)
        // The sheet is still closing over its landing: the code was read.
        XCTAssertEqual(DeviceTourRules.arrival(scannerUp: true, landingUp: true), .readAtOnce)
    }

    // MARK: The clean-up's result

    func testTheCleanUpsWordIsReadTheWayTheAppWritesIt() {
        XCTAssertEqual(DeviceTourRules.earlierRunWords, StudioDevicePhotosSeed.earlierRunWords)
        let clean = StudioDevicePhotosSeed.cleanedWord(deleted: 5, earlier: 0)
        XCTAssertEqual(clean, "cleaned 5")
        XCTAssertFalse(DeviceTourRules.namesAnEarlierRun(clean))
        XCTAssertEqual(DeviceTourRules.cleanedCount(clean), 5)

        let earlier = StudioDevicePhotosSeed.cleanedWord(deleted: 4, earlier: 5)
        XCTAssertTrue(earlier.hasPrefix("cleaned 4"), "the test's `hasPrefix(\"cleaned\")` still holds: \(earlier)")
        XCTAssertTrue(DeviceTourRules.namesAnEarlierRun(earlier))
        XCTAssertEqual(DeviceTourRules.cleanedCount(earlier), 4)

        XCTAssertEqual(DeviceTourRules.cleanedCount("cleaned 12, left ABC/L0/001"), 12)
        XCTAssertFalse(DeviceTourRules.namesAnEarlierRun("cleaned 12, left ABC/L0/001"))
        for word in ["", "cleaning", "waiting", "failed: recorded by an earlier run", "no marker"] {
            XCTAssertNil(DeviceTourRules.cleanedCount(word), word)
            XCTAssertFalse(DeviceTourRules.namesAnEarlierRun(word), word)
        }
    }

    // MARK: Which leftover assets the clean-up launch may delete

    private let now = Date(timeIntervalSince1970: 1_797_000_000)   // December 2026

    func testARecordedAssetWithTheSeedsDateIsDeleted() {
        let seed = StudioDevicePhotosSeed.self
        let offsets: [Double] = [0, 60, 200, 86_460, 172_860]
        for offset in offsets {
            XCTAssertTrue(seed.mayDeleteLeftover(recorded: true, creationDate: seed.sessionStart.addingTimeInterval(offset),
                                                 readsAsTheSeedsCode: false, now: now), "+\(offset) s")
        }
    }

    func testARecordedAssetMadeInTheLastDayIsDeleted() {
        let seed = StudioDevicePhotosSeed.self
        XCTAssertTrue(seed.mayDeleteLeftover(recorded: true, creationDate: now.addingTimeInterval(-3600),
                                             readsAsTheSeedsCode: false, now: now))
        XCTAssertTrue(seed.mayDeleteLeftover(recorded: true, creationDate: now.addingTimeInterval(-86_000),
                                             readsAsTheSeedsCode: false, now: now))
    }

    /// The code photo is dated "now" when it is made, not 2001: a day later only its content says whose it is.
    func testTheCodePhotoIsDeletedWhateverItsAge() {
        let seed = StudioDevicePhotosSeed.self
        let lastWeek = now.addingTimeInterval(-7 * 86_400)
        XCTAssertFalse(seed.mayDeleteLeftover(recorded: true, creationDate: lastWeek, readsAsTheSeedsCode: false, now: now),
                       "an old recorded asset that shows nothing of the seed is left")
        XCTAssertTrue(seed.mayDeleteLeftover(recorded: true, creationDate: lastWeek, readsAsTheSeedsCode: true, now: now))
        XCTAssertTrue(seed.mayDeleteLeftover(recorded: true, creationDate: nil, readsAsTheSeedsCode: true, now: now))
    }

    func testNothingOutsideTheRecordIsEverDeleted() {
        let seed = StudioDevicePhotosSeed.self
        for date in [seed.sessionStart.addingTimeInterval(60), now.addingTimeInterval(-60), nil] {
            for code in [false, true] {
                XCTAssertFalse(seed.mayDeleteLeftover(recorded: false, creationDate: date, readsAsTheSeedsCode: code, now: now),
                               "\(String(describing: date)) code \(code)")
            }
        }
    }

    func testARecordedAssetThatShowsNothingOfTheSeedIsLeft() {
        let seed = StudioDevicePhotosSeed.self
        XCTAssertFalse(seed.mayDeleteLeftover(recorded: true, creationDate: nil, readsAsTheSeedsCode: false, now: now))
        XCTAssertFalse(seed.mayDeleteLeftover(recorded: true, creationDate: now.addingTimeInterval(-2 * 86_400),
                                              readsAsTheSeedsCode: false, now: now))
        XCTAssertFalse(seed.mayDeleteLeftover(recorded: true, creationDate: now.addingTimeInterval(3600),
                                              readsAsTheSeedsCode: false, now: now), "dated in the future")
        XCTAssertFalse(seed.mayDeleteLeftover(recorded: true, creationDate: seed.sessionStart.addingTimeInterval(-60),
                                              readsAsTheSeedsCode: false, now: now), "just before the seed's window")
        XCTAssertFalse(seed.mayDeleteLeftover(recorded: true, creationDate: seed.seedWindow.end.addingTimeInterval(60),
                                              readsAsTheSeedsCode: false, now: now), "just after the seed's window")
    }

    func testOnlyTheSeedsOwnCodeReadsAsTheSeedsCode() async throws {
        let own = try XCTUnwrap(StudioDevicePhotosSeed.codePhotoPNG())
        let isOwn = await StudioDevicePhotosSeed.isTheSeedsCode(own)
        XCTAssertTrue(isOwn, "the code photo the seed writes")

        // Another routine's code, a code of another kind, a picture with no code, and bytes that are no picture.
        let otherRoutine = SharedRoutine(
            name: "Someone's Routine", detail: nil,
            exercises: [RoutineExercise(exerciseId: "Bodyweight_Squat", sets: 3, reps: "12", restSeconds: 60)])
        for (name, text) in [("another routine", SnappetWebLink.webForm(otherRoutine.encoded)),
                             ("the tour's routine code", GuidedTourSeamTests.TourCodes.routine),
                             ("a Kilter code", GuidedTourSeamTests.TourCodes.kilter),
                             ("a web address", "https://example.com/")] {
            let png = try XCTUnwrap(Self.png(of: text))
            let read = await StudioDevicePhotosSeed.isTheSeedsCode(png)
            XCTAssertFalse(read, name)
        }
        let blank = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 300)).pngData { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 300, height: 300))
        }
        let blankRead = await StudioDevicePhotosSeed.isTheSeedsCode(blank)
        XCTAssertFalse(blankRead, "a picture with no code")
        let noPicture = await StudioDevicePhotosSeed.isTheSeedsCode(Data("not a picture".utf8))
        XCTAssertFalse(noPicture, "bytes that are no picture")
    }

    /// Prompt 341: the captioned Kilter and Household pictures read back as exactly their own code (the caption
    /// does not disturb the reading), parse in their own scanner, and count as the seed's own for the clean-up.
    func testTheKilterAndHouseholdCodePicturesReadBackAndAreTheSeedsOwn() async throws {
        let kilter = try XCTUnwrap(StudioDevicePhotosSeed.codePhotoPNG(.kilter))
        let household = try XCTUnwrap(StudioDevicePhotosSeed.codePhotoPNG(.household))
        let kilterRead = await QRImageDecoder.payloads(in: kilter)
        let householdRead = await QRImageDecoder.payloads(in: household)
        XCTAssertEqual(kilterRead, [StudioDevicePhotosSeed.CodeKind.kilter.text])
        XCTAssertEqual(householdRead, [StudioDevicePhotosSeed.CodeKind.household.text])
        guard case .value(let climb) = SnappetCodeImport.pick(kilterRead, decode: { KilterClimbLink(decoding: $0) }),
              case .value(let invite) = SnappetCodeImport.pick(householdRead, decode: { HouseholdInvite(string: $0) })
        else { return XCTFail("each scanner takes its own picture") }
        XCTAssertEqual(climb, StudioDevicePhotosSeed.codePhotoClimb)
        XCTAssertEqual(invite, StudioDevicePhotosSeed.codePhotoInvite)
        XCTAssertFalse(invite.isExpired())
        for (name, png) in [("kilter", kilter), ("household", household)] {
            let own = await StudioDevicePhotosSeed.isTheSeedsCode(png)
            XCTAssertTrue(own, name)
        }
        // The routine's picture is still prompt 336's: no caption, the same size rule.
        let routine = try XCTUnwrap(StudioDevicePhotosSeed.codePhotoPNG())
        let image = try XCTUnwrap(UIImage(data: routine))
        XCTAssertEqual(image.size.width, image.size.height)
        // Another invite and another climb are not the seed's.
        let otherInvite = HouseholdInvite(householdID: UUID(), name: "Tour House", token: Data(repeating: 0x41, count: 32),
                                          expires: Date(timeIntervalSince1970: 4_102_444_800))
        for text in [otherInvite.url.absoluteString,
                     SnappetWebLink.webForm(KilterClimbLink(uuid: "0341C0DE0341C0DE0341C0DE0341C0DF", angle: 40).encoded)] {
            let read = await StudioDevicePhotosSeed.isTheSeedsCode(try XCTUnwrap(Self.png(of: text)))
            XCTAssertFalse(read, text)
        }
    }

    private static func png(of text: String) -> Data? {
        guard let qr = QRCodeImage.make(for: text, scale: 12) else { return nil }
        let margin: CGFloat = 60
        let size = CGSize(width: qr.size.width + 2 * margin, height: qr.size.height + 2 * margin)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            qr.draw(at: CGPoint(x: margin, y: margin))
        }
    }
}
#endif
