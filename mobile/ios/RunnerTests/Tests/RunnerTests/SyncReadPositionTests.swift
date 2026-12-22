import XCTest
@testable import SyncClassification

final class SyncReadPositionTests: XCTestCase {
  func testTheNextScanStartsWhereThisOneBeganReading() {
    var position = SyncReadPosition<Int>()

    position.beginScan(at: 4)

    XCTAssertEqual(position.finishScan(now: 6), 4)
  }

  func testAnAbandonedScanDoesNotHoldBackALaterOne() {
    var position = SyncReadPosition<Int>()
    position.beginScan(at: 4)

    position.beginScan(at: 7)

    XCTAssertEqual(position.finishScan(now: 9), 7)
  }

  func testACheckpointWithoutAScanUsesThePresentPosition() {
    var position = SyncReadPosition<Int>()
    position.beginScan(at: 4)
    _ = position.finishScan(now: 5)

    XCTAssertEqual(position.finishScan(now: 8), 8)
  }
}
