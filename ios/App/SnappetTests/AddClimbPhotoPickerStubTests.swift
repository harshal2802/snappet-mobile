import XCTest
@testable import Snappet

/// Prompt 365: the stand-in for the Photos picker in the Add-a-climb sheet (`ClimbPhotoPickerStub`) is a UI-test
/// seam. It must never show on the person's real store, and the identifiers it hands back must be told apart
/// from real Photos assets (they are never looked up in Photos).
final class AddClimbPhotoPickerStubTests: XCTestCase {

    func testTheStandInShowsOnlyOnTheTestStoreWithItsOwnArgument() {
        let own = ClimbPhotoPickerStub.argument
        XCTAssertTrue(ClimbPhotoPickerStub.isShown(["Snappet", "-uiTestFreshStore", own]))
        XCTAssertFalse(ClimbPhotoPickerStub.isShown(["Snappet", own]), "never on the real store")
        XCTAssertFalse(ClimbPhotoPickerStub.isShown(["Snappet", "-uiTestFreshStore"]), "not without its argument")
        XCTAssertFalse(ClimbPhotoPickerStub.isShown(["Snappet"]))
    }

    func testOnlyTheStandInsIdentifiersAreSampleIdentifiers() {
        XCTAssertTrue(ClimbPhotoPickerStub.isSampleIdentifier(ClimbPhotoPickerStub.sampleIdentifierPrefix + "1"))
        // The shape of a real PHAsset local identifier.
        XCTAssertFalse(ClimbPhotoPickerStub.isSampleIdentifier("9F983DBA-EC35-42B8-8773-B597CF782EDD/L0/001"))
        XCTAssertFalse(ClimbPhotoPickerStub.isSampleIdentifier(""))
    }
}
