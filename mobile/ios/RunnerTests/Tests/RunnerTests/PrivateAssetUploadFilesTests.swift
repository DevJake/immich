import XCTest
@testable import SyncClassification

private struct FakeResource: AssetResourceTraits {
  let name: String
  let resourceKind: AssetResourceKind
}

final class PrivateAssetUploadFilesTests: XCTestCase {
  func testUploadFetchIncludesHiddenAssetsAndEveryBurstFrame() {
    XCTAssertTrue(AssetFileSelection.fetchPolicy.includeHiddenAssets)
    XCTAssertTrue(AssetFileSelection.fetchPolicy.includeAllBurstAssets)
    XCTAssertEqual(AssetFileSelection.fetchPolicy, SyncClassification.hashingPolicy)
  }

  func testMotionPartPrefersTheFullSizePairedVideo() {
    let resources = [
      FakeResource(name: "still", resourceKind: .other),
      FakeResource(name: "paired", resourceKind: .pairedVideo),
      FakeResource(name: "full-size-paired", resourceKind: .fullSizePairedVideo),
    ]

    XCTAssertEqual(AssetFileSelection.motionResource(of: resources)?.name, "full-size-paired")
  }

  func testMotionPartFallsBackToThePairedVideo() {
    let resources = [
      FakeResource(name: "still", resourceKind: .other),
      FakeResource(name: "paired", resourceKind: .pairedVideo),
    ]

    XCTAssertEqual(AssetFileSelection.motionResource(of: resources)?.name, "paired")
  }

  func testAStillWithoutAPairedVideoHasNoMotionPart() {
    XCTAssertNil(AssetFileSelection.motionResource(of: [FakeResource(name: "still", resourceKind: .other)]))
  }

  func testUploadFileNameKeepsTheOriginalNameAndCannotEscapeTheExportDirectory() {
    XCTAssertEqual(AssetFileSelection.uploadFileName(originalFilename: "IMG_0001.HEIC", fallbackId: "A/L0/001"), "IMG_0001.HEIC")
    XCTAssertEqual(AssetFileSelection.uploadFileName(originalFilename: "../../IMG_0002.MOV", fallbackId: "A/L0/001"), "IMG_0002.MOV")
    XCTAssertEqual(AssetFileSelection.uploadFileName(originalFilename: "", fallbackId: "A/L0/001"), "A_L0_001")
    XCTAssertEqual(AssetFileSelection.uploadFileName(originalFilename: "..", fallbackId: "A/L0/001"), "A_L0_001")
  }

  func testUploadBytesAddEveryResourceSize() {
    XCTAssertEqual(AssetFileSelection.uploadBytes([2_000, 5_000]), 7_000)
  }

  func testUploadBytesAreUnknownWhenAnyResourceSizeIsMissing() {
    XCTAssertNil(AssetFileSelection.uploadBytes([2_000, nil]))
    XCTAssertNil(AssetFileSelection.uploadBytes([]))
  }
}
