import XCTest
@testable import SharedAppGroup

final class SharedAppGroupTests: XCTestCase {
  private let declared = "group.app.immich.share"

  private func usable(resigned: [String], granted: Set<String>) -> String? {
    SharedAppGroup.usable(declared: declared, resigned: resigned) { granted.contains($0) }
  }

  func testAppStoreStyleSigningKeepsTheDeclaredGroup() {
    XCTAssertEqual(usable(resigned: [], granted: [declared]), declared)
  }

  func testAltStoreRenamedGroupIsUsedWhenOnlyThatOneIsGranted() {
    let renamed = "\(declared).ABCDE12345"
    XCTAssertEqual(usable(resigned: ["group.other", renamed], granted: [renamed, "group.other"]), renamed)
  }

  func testNoGroupWhenTheSignatureGrantsNone() {
    XCTAssertNil(usable(resigned: [], granted: []))
  }
}
