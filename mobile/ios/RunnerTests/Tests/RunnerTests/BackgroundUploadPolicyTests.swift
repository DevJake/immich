import XCTest
@testable import BackgroundUploadPolicy

final class BackgroundUploadPolicyTests: XCTestCase {
  private let permitted = [
    "app.alextran.immich.background.refreshUpload",
    "app.alextran.immich.background.processingUpload",
    "app.alextran.immich.backupNow.*",
  ]

  func testContinuedTaskIdentifierFillsTheWildcard() {
    XCTAssertEqual(
      BackgroundUploadPolicy.continuedTaskIdentifier(in: permitted, uniqueId: "1234"),
      "app.alextran.immich.backupNow.1234"
    )
  }

  func testNoContinuedTaskWithoutAWildcardIdentifier() {
    XCTAssertNil(BackgroundUploadPolicy.continuedTaskIdentifier(in: Array(permitted.prefix(2)), uniqueId: "1234"))
  }

  func testProgressCountsOnlyWhatDartReports() {
    let units = BackgroundUploadPolicy.progressUnits(completed: 3, total: 8)
    XCTAssertEqual(units.completed, 3)
    XCTAssertEqual(units.total, 8)
  }

  func testProgressNeverRunsPastItsTotal() {
    let units = BackgroundUploadPolicy.progressUnits(completed: 9, total: 8)
    XCTAssertEqual(units.completed, 8)
  }

  func testProgressWithNothingVisibleShowsNoCount() {
    let units = BackgroundUploadPolicy.progressUnits(completed: 0, total: 0)
    XCTAssertEqual(units.total, 1)
    XCTAssertEqual(units.completed, 0)
  }

  func testBackgroundRunDoesNothingWhileTheForegroundOwnsTheBackup() {
    let ownership = BackupOwnership()
    XCTAssertTrue(ownership.claimForeground())

    XCTAssertFalse(ownership.claimBackground())
  }

  func testBackgroundRunStartsOnceTheForegroundLetsGo() {
    let ownership = BackupOwnership()
    XCTAssertTrue(ownership.claimForeground())
    ownership.releaseForeground()

    XCTAssertTrue(ownership.claimBackground())
  }

  func testForegroundWaitsWhileABackgroundRunOwnsTheBackup() {
    let ownership = BackupOwnership()
    XCTAssertTrue(ownership.claimBackground())

    XCTAssertFalse(ownership.claimForeground())
    ownership.releaseBackground()
    XCTAssertTrue(ownership.claimForeground())
  }
}
