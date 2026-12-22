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

  func testARunThatNeverAnswersTheCancelStillEnds() {
    let ended = expectation(description: "run ended")
    let run = BackgroundRun { success in
      XCTAssertFalse(success)
      ended.fulfill()
    }

    DispatchQueue.global().async {
      run.close(graceSeconds: 0.1) { _ in }
    }

    wait(for: [ended], timeout: 5)
    XCTAssertTrue(run.hasEnded)
  }

  func testARunThatAnswersTheCancelEndsAtOnceAndOnlyOnce() {
    var ends = 0
    let run = BackgroundRun { _ in ends += 1 }

    run.close(graceSeconds: 0.05) { onCancelled in onCancelled() }
    XCTAssertEqual(ends, 1)

    run.end(success: true)
    let graceIsOver = expectation(description: "grace is over")
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { graceIsOver.fulfill() }
    wait(for: [graceIsOver], timeout: 5)
    XCTAssertEqual(ends, 1)
  }
}
