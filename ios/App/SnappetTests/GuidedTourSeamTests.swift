#if DEBUG
import AVFoundation
import UIKit
import XCTest
@testable import Snappet

/// What the third guided phone tour (prompt 336, `StudioPhotosDeviceUITests.testGuidedFollowUpsTour…`)
/// relies on and the simulator can prove without a phone:
///
/// - the three QR codes the person points the phone at are made by the app's own encoders, in the https
///   form the share sheets draw, and the app's own decoders read them (`TourCodes` below is the same text
///   as the constants in the UI test, which cannot import the app);
/// - the seed's landscape clip and its code photo can be made;
/// - the shared-video preview shows only on the test store with its own argument, and reads a file's facts.
///
/// `testWritesTheCodePictures` also writes the three codes as PNGs (the app's `QRCodeImage`, a white
/// margin) into the temporary folder and prints where: that is how the pictures for the Mac's screen
/// are made again.
final class GuidedTourSeamTests: XCTestCase {

    // MARK: The codes (keep in step with `StudioPhotosDeviceUITests.TourCodes`)

    enum TourCodes {
        static let routine = "https://harshal2802.github.io/Snappet/open/routine/v1/q1bKU7JSCskvLVLwSU1XcEmsVNJRSlWyiq5WqgBKOOWnVJanZqZnlMQHF5YmlgAli4DChkZARomSlZmBjlKxkpVxrQ5EeUBpcUZpQTFMlQGaqthaAA"
        static let festival = "https://harshal2802.github.io/Snappet/open/festival/v1/bZBNa8MwDED_itHZATfp2izXjl5GGVvGLqMH4SjDLLGHrQ5GyH-fnPZQSm_SQ09fEzA08B5OUe2jI9-pPSUGDd_Q9Dgk0vADzQRDsMgueCk-oFWtjUReysR4QibBpSm3hdkWKyPYdUJG56lgaV1U1Uagx5HuDzuxfen7RNySDb5L0BgNHf5J8DlBYvyic3hpcUCXh4twxhjZpXxIa9GrZ5musxUF1dXmsXoojVl2veR1bcysr7zXN7ULw0CW3S_dyLn4Sl6Xa5GP8zFveHt5pot77yl9iCPyB8W0PHI1z_8"
        static let kilter = "https://harshal2802.github.io/Snappet/open/kilter/climb/0336C0DE0336C0DE0336C0DE0336C0DE?angle=40"
    }

    /// The routine in `TourCodes.routine`: two catalog exercises, so the preview has nothing to warn about.
    static func routine() -> SharedRoutine {
        SharedRoutine(name: "Tour Leg Day", detail: nil, exercises: [
            RoutineExercise(exerciseId: "Bodyweight_Squat", sets: 3, reps: "12", restSeconds: 60),
            RoutineExercise(exerciseId: "Pushups", sets: 3, reps: "10", restSeconds: 60),
        ])
    }

    /// The lineup in `TourCodes.festival`: a whole lineup (not a plan) of a festival no seed installs,
    /// so the import confirm reads "Add a lineup". The `mine-` id keeps it a payload (no install link).
    static func lineup() -> SharedLineup {
        func at(_ hour: Int) -> Date { Date(timeIntervalSince1970: 1_815_177_600 + Double(hour) * 3600) }   // 2027-07-10 UTC
        let pack = FestivalPack(
            id: "mine-tour-336", name: "Tour Friend Fest", location: "Mac Screen",
            startDate: "2027-07-10", endDate: "2027-07-10", utcOffsetSeconds: 0,
            days: [FestivalDay(date: "2027-07-10", stages: [
                FestivalStage(name: "Main", sets: [
                    FestivalSet(artist: "Scan Kid", start: at(18), end: at(19)),
                    FestivalSet(artist: "QR Collective", start: at(19), end: at(20)),
                ]),
            ])])
        return SharedLineup.lineup(from: pack, title: "Tour Friend Fest")
    }

    /// The climb in `TourCodes.kilter`: an id no catalog has, so the landing is "not in your catalog".
    static func climb() -> KilterClimbLink {
        KilterClimbLink(uuid: "0336C0DE0336C0DE0336C0DE0336C0DE", angle: 40)
    }

    func testTheRoutineCodeIsTheAppsOwnAndReadsBack() throws {
        let value = Self.routine()
        let fresh = SnappetWebLink.webForm(value.encoded)
        print("TOURCODE routine \(fresh)")
        XCTAssertTrue(value.fitsInScannableQR)
        XCTAssertEqual(SharedRoutine(decoding: fresh), value)
        XCTAssertEqual(SharedRoutine(decoding: TourCodes.routine), value, "the tour's routine code reads as its routine")
        XCTAssertTrue(TourCodes.routine.hasPrefix("https://"), "a share sheet's code carries the https form")
        XCTAssertLessThan(TourCodes.routine.utf8.count, 400, "small enough to scan off a screen")
    }

    func testTheFestivalCodeIsTheAppsOwnAndReadsBack() throws {
        let value = Self.lineup()
        let fresh = SnappetWebLink.webForm(value.encoded)
        print("TOURCODE festival \(fresh)")
        XCTAssertTrue(value.fitsInScannableQR)
        XCTAssertEqual(value.scannableForm(), value, "it stays a payload: nothing is fetched on import")
        let read = try XCTUnwrap(SharedLineup(decoding: TourCodes.festival))
        XCTAssertEqual(read.title, "Tour Friend Fest")
        XCTAssertFalse(read.isPlan)
        XCTAssertEqual(read.carriedPack, value.carriedPack)
        XCTAssertEqual(read.receiveAction(installedPackIDs: ["snappet-test-festival"]), .installLineup(packID: "mine-tour-336"))
        XCTAssertNoThrow(try FestivalPackValidator.validate(XCTUnwrap(read.carriedPack)))
        XCTAssertTrue(TourCodes.festival.hasPrefix("https://"))
        XCTAssertLessThan(TourCodes.festival.utf8.count, 600, "small enough to scan off a screen")
    }

    func testTheKilterCodeIsTheAppsOwnAndReadsBack() throws {
        let value = Self.climb()
        let fresh = SnappetWebLink.webForm(value.encoded)
        print("TOURCODE kilter \(fresh)")
        XCTAssertEqual(TourCodes.kilter, fresh)
        XCTAssertEqual(KilterClimbLink(decoding: TourCodes.kilter), value)
        // With no catalog (a test launch's scratch folder is empty) the scanner's landing is the explanation.
        XCTAssertEqual(KilterDeepLinkRouting.destination(for: value, climbInstalled: false, availableAngles: []),
                       .explainMissing(uuid: value.uuid))
    }

    /// A scanner of another kind hands a code on instead of calling it foreign (prompt 201), so each
    /// code must be read by its own decoder only: the tour's three stops then cannot pass on the wrong picture.
    func testEachCodeIsReadByItsOwnDecoderOnly() {
        XCTAssertNil(SharedRoutine(decoding: TourCodes.festival))
        XCTAssertNil(SharedRoutine(decoding: TourCodes.kilter))
        XCTAssertNil(SharedLineup(decoding: TourCodes.routine))
        XCTAssertNil(SharedLineup(decoding: TourCodes.kilter))
        XCTAssertNil(KilterClimbLink(decoding: TourCodes.routine))
        XCTAssertNil(KilterClimbLink(decoding: TourCodes.festival))
    }

    /// The UI test holds the same three strings (it cannot import the app). On the simulator the test
    /// reads its source next to this file; on a phone there is no source to read.
    func testTheUITestHoldsTheSameCodes() throws {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("SnappetUITests/StudioPhotosDeviceUITests.swift")
        guard let text = try? String(contentsOf: source, encoding: .utf8) else {
            throw XCTSkip("the UI test's source is not readable here")
        }
        for (name, code) in [("routine", TourCodes.routine), ("festival", TourCodes.festival), ("kilter", TourCodes.kilter)] {
            XCTAssertTrue(text.contains("\"\(code)\""), "StudioPhotosDeviceUITests.TourCodes.\(name) is this test's")
        }
    }

    /// The pictures for the Mac's screen: each code through the app's `QRCodeImage`, 20 px a module, on a
    /// white margin of 5 modules, read back by the app's `QRImageDecoder`. Printed: `TOURCODE png <path>`.
    func testWritesTheCodePictures() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tour-qr", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, code) in [("routine", TourCodes.routine), ("festival", TourCodes.festival), ("kilter", TourCodes.kilter)] {
            let qr = try XCTUnwrap(QRCodeImage.make(for: code, scale: 20))
            let margin: CGFloat = 100
            let size = CGSize(width: qr.size.width + 2 * margin, height: qr.size.height + 2 * margin)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let png = UIGraphicsImageRenderer(size: size, format: format).pngData { context in
                UIColor.white.setFill()
                context.fill(CGRect(origin: .zero, size: size))
                qr.draw(at: CGPoint(x: margin, y: margin))
            }
            let read = await QRImageDecoder.payloads(in: png)
            XCTAssertEqual(read, [code], "the \(name) picture reads back as its code")
            XCTAssertGreaterThanOrEqual(size.width, 800, "the \(name) picture is at least 800 px")
            let file = folder.appendingPathComponent("\(name).png")
            try png.write(to: file, options: .atomic)
            print("TOURCODE png \(file.path) \(Int(size.width)) px, \(code.utf8.count) bytes")
        }
    }

    // MARK: The seed's extras

    func testTheLandscapeClipCanBeMade() async throws {
        let url = try await StudioDevicePhotosSeed.makeVideo(seconds: 3, source: .landscape)
        defer { try? FileManager.default.removeItem(at: url) }
        let facts = await ClipSharePreviewSeam.facts(of: url)
        XCTAssertEqual(facts, "320 × 180 px · 3.0 s · no sound")
    }

    func testTheCodePhotoReadsAsItsRoutine() async throws {
        let png = try XCTUnwrap(StudioDevicePhotosSeed.codePhotoPNG())
        let read = await QRImageDecoder.payloads(in: png)
        XCTAssertEqual(read.count, 1)
        XCTAssertEqual(read.first.flatMap { SharedRoutine(decoding: $0) }, StudioDevicePhotosSeed.codePhotoRoutine)
        XCTAssertEqual(StudioDevicePhotosSeed.codePhotoRoutine.name, "Tour Photo Routine")
    }

    /// The extras ask for nothing by themselves: without the seed argument neither is on.
    func testTheSeedsExtrasNeedTheSeedArgument() {
        XCTAssertFalse(StudioDevicePhotosSeed.isTour)
        XCTAssertFalse(StudioDevicePhotosSeed.wantsCodePhoto)
    }

    // MARK: The shared-video preview

    func testThePreviewShowsOnlyOnTheTestStoreWithItsArgument() {
        let own = ClipSharePreviewSeam.argument
        XCTAssertFalse(ClipSharePreviewSeam.isOn([]))
        XCTAssertFalse(ClipSharePreviewSeam.isOn(["Snappet", own]), "the argument alone, on the real store")
        XCTAssertFalse(ClipSharePreviewSeam.isOn(["Snappet", "-uiTestFreshStore"]))
        XCTAssertTrue(ClipSharePreviewSeam.isOn(["Snappet", "-uiTestFreshStore", own]))
        XCTAssertTrue(ClipSharePreviewSeam.isOn(["Snappet", StudioDevicePhotosSeed.argument, own]))
    }

    func testThePreviewSaysWhenAFileHasNoVideo() async {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("no-such-\(UUID().uuidString).mp4")
        let facts = await ClipSharePreviewSeam.facts(of: missing)
        XCTAssertEqual(facts, "no video track")
    }
}
#endif
