import XCTest

final class SimpleBackupEnumerationTests: XCTestCase {
  func testHiddenAssetsAreEnumeratedWithIsHiddenTrue() throws {
    throw XCTSkip("ios: hidden assets are enumerated with isHidden true")
  }

  func testNonPickedBurstFramesAreEnumeratedWithIsSafetyNetTrue() throws {
    throw XCTSkip("ios: non-picked burst frames are enumerated with isSafetyNet true")
  }

  func testICloudSharedAlbumAssetsAreEnumeratedWithIsSafetyNetTrue() throws {
    throw XCTSkip("ios: iCloud shared album assets are enumerated with isSafetyNet true")
  }

  func testAlbumsReportKindUserSmartCloudSharedOrHidden() throws {
    throw XCTSkip("ios: albums report kind user, smart, cloudShared or hidden")
  }

  func testHidingAnAssetOnTheDeviceAppearsAsAChangeInGetMediaChanges() throws {
    throw XCTSkip("ios: hiding an asset on the device appears as a change in getMediaChanges")
  }
}
