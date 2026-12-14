import XCTest
import UIKit
@testable import Snappet

/// Prompt 339: the codes of the two share sheets that had no read-back test. Each test draws exactly what the sheet
/// draws (`KilterShareView`, `HouseholdInviteSheet`), reads the picture with the app's decoder (Vision, the path
/// "Choose from Photos" uses), parses it with the scanner's own decoder, and routes it as the shell does.
final class KilterHouseholdQRTests: XCTestCase {

    /// A code inside a bigger, busier picture, like a screenshot of the share sheet.
    private func screenshot(with qr: UIImage, side: CGFloat = 720) -> Data {
        let size = CGSize(width: 1170, height: 2532)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).pngData { ctx in
            UIColor(white: 0.93, alpha: 1).setFill(); ctx.fill(CGRect(origin: .zero, size: size))
            UIColor.systemBlue.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: size.width, height: 260))
            let frame = CGRect(x: (size.width - side) / 2, y: 745, width: side, height: side)
            UIColor.white.setFill(); ctx.fill(frame.insetBy(dx: -45, dy: -45))
            ctx.cgContext.interpolationQuality = .none
            qr.draw(in: frame)
        }
    }

    // MARK: - Kilter

    private let climb = KilterClimbLink(uuid: "11111111-1111-4111-8111-111111111111", angle: 40)

    func testAClimbsCodeReadsBackAndRoutesToTheClimb() async throws {
        // `KilterShareView`: the https form since prompt 200.
        let text = SnappetWebLink.webForm(climb.encoded)
        let qr = try XCTUnwrap(QRCodeImage.make(for: text))
        for data in [try XCTUnwrap(qr.pngData()), screenshot(with: qr)] {
            let payloads = await QRImageDecoder.payloads(in: data)
            XCTAssertEqual(payloads, [text])
            guard case .value(let link) = SnappetCodeImport.pick(payloads, decode: { KilterClimbLink(decoding: $0) })
            else { return XCTFail("the climb scanner does not take its own code") }
            XCTAssertEqual(link, climb, "the climb and its angle")
            let url = try XCTUnwrap(URL(string: try XCTUnwrap(payloads.first)))
            XCTAssertEqual(SnappetDeepLink.route(for: SnappetWebLink.appForm(url)), .kilterClimb(climb),
                           "the phone's Camera opens the same climb")
        }
    }

    func testAClimbsCodeWithoutAnAngleReadsBack() async throws {
        let plain = KilterClimbLink(uuid: "22222222-2222-4222-8222-222222222222")
        let qr = try XCTUnwrap(QRCodeImage.make(for: SnappetWebLink.webForm(plain.encoded)))
        let payloads = await QRImageDecoder.payloads(in: screenshot(with: qr))
        guard case .value(let link) = SnappetCodeImport.pick(payloads, decode: { KilterClimbLink(decoding: $0) })
        else { return XCTFail("no climb") }
        XCTAssertEqual(link, plain)
        XCTAssertNil(link.angle)
    }

    func testTheKilterSeamsCodeIsTheTestCatalogsFirstClimb() {
        XCTAssertEqual(KilterClimbLink(decoding: KilterScannerView.uiTestSampleCode), climb)
        let own = KilterScannerView.uiTestScanSampleArgument
        XCTAssertTrue(KilterScannerView.showsScanSample(["Snappet", "-uiTestFreshStore", own]))
        XCTAssertFalse(KilterScannerView.showsScanSample(["Snappet", own]), "never on the real store")
        XCTAssertFalse(KilterScannerView.showsScanSample(["Snappet", "-uiTestFreshStore"]))
    }

    // MARK: - Household

    /// The longest invite the sheet can draw in practice: a long name with characters that are percent-encoded.
    private let invite = HouseholdInvite(
        householdID: UUID(uuidString: "5A3B1C00-0000-4000-8000-000000000339")!,
        name: "Flat 4B & co — the Château (Zoë’s) 🏡 household of many people",
        token: Data((0..<32).map { UInt8(($0 * 37 + 251) % 256) }),
        expires: Date(timeIntervalSince1970: 1_800_000_000))

    func testAnInvitesCodeReadsBackAndRoutesToTheJoin() async throws {
        // `HouseholdInviteSheet`: the snappet:// form.
        let text = invite.url.absoluteString
        let qr = try XCTUnwrap(QRCodeImage.make(for: text))
        // 480 px: the sheet shows the code at most 240 pt wide, so a 2x screenshot holds it at that size.
        for data in [try XCTUnwrap(qr.pngData()), screenshot(with: qr), screenshot(with: qr, side: 480)] {
            let payloads = await QRImageDecoder.payloads(in: data)
            XCTAssertEqual(payloads, [text])
            guard case .value(let read) = SnappetCodeImport.pick(payloads, decode: { HouseholdInvite(string: $0) })
            else { return XCTFail("the join scanner does not take its own code") }
            XCTAssertEqual(read, invite, "household, name, token and expiry")
            XCTAssertEqual(SnappetDeepLink.route(for: try XCTUnwrap(URL(string: text))), .householdJoin(invite),
                           "the phone's Camera opens the same join")
        }
    }

    func testAnInviteInItsWebFormReadsBackToo() async throws {
        let web = SnappetWebLink.webForm(invite.url)
        let qr = try XCTUnwrap(QRCodeImage.make(for: web.absoluteString))
        let payloads = await QRImageDecoder.payloads(in: screenshot(with: qr))
        guard case .value(let read) = SnappetCodeImport.pick(payloads, decode: { HouseholdInvite(string: $0) })
        else { return XCTFail("no invite") }
        XCTAssertEqual(read, invite)
    }

    func testOtherKindsOfCodeAreNotAnInviteOrAClimb() {
        let inviteText = invite.url.absoluteString, climbText = SnappetWebLink.webForm(climb.encoded)
        XCTAssertNil(KilterClimbLink(decoding: inviteText))
        XCTAssertNil(HouseholdInvite(string: climbText))
        // In the other scanner each is "another kind of Snappet code", handed on to where it belongs.
        guard case .otherLink(let a) = SnappetCodeImport.pick([inviteText], decode: { KilterClimbLink(decoding: $0) }),
              case .otherLink(let b) = SnappetCodeImport.pick([climbText], decode: { HouseholdInvite(string: $0) })
        else { return XCTFail("expected otherLink for both") }
        XCTAssertEqual(SnappetDeepLink.route(for: try! XCTUnwrap(URL(string: a))), .householdJoin(invite))
        XCTAssertEqual(SnappetDeepLink.route(for: try! XCTUnwrap(URL(string: b))), .kilterClimb(climb))
    }

    func testTheHouseholdSeamsCodeIsAnInvite() {
        let sample = HouseholdInvite(string: HouseholdInviteScanView.uiTestSampleCode)
        XCTAssertEqual(sample?.name, "Sample House")
        XCTAssertEqual(sample?.isExpired(), false)
        let own = HouseholdInviteScanView.uiTestScanSampleArgument
        XCTAssertTrue(HouseholdInviteScanView.showsScanSample(["Snappet", "-uiTestFreshStore", own]))
        XCTAssertFalse(HouseholdInviteScanView.showsScanSample(["Snappet", own]), "never on the real store")
        XCTAssertFalse(HouseholdInviteScanView.showsScanSample(["Snappet", "-uiTestFreshStore"]))
    }
}
