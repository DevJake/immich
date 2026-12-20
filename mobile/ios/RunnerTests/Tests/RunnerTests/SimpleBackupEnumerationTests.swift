import XCTest
@testable import SyncClassification

private struct FakeAsset: SyncAssetTraits {
  var id: String
  var isHidden = false
  var burstIdentifier: String? = nil
  var representsBurst = false
  var isUserPickedBurstFrame = false
  var isCloudSharedSource = false
}

private struct FakeCollection: SyncCollectionTraits {
  var isSmartCollection = false
  var isCloudSharedCollection = false
  var isAllHiddenCollection = false
  var isUserLibraryCollection = false

  static let userAlbum = FakeCollection()
  static let cloudSharedAlbum = FakeCollection(isCloudSharedCollection: true)
  static let recents = FakeCollection(isSmartCollection: true, isUserLibraryCollection: true)
  static let favourites = FakeCollection(isSmartCollection: true)
  static let hiddenAlbum = FakeCollection(isSmartCollection: true, isAllHiddenCollection: true)
}

private struct FakeLibrary {
  let assets: [FakeAsset]

  func fetch(_ ids: [String], _ policy: SyncFetchPolicy) -> [FakeAsset] {
    assets.filter { asset in
      ids.contains(asset.id)
        && (policy.includeHiddenAssets || !asset.isHidden)
        && (policy.includeAllBurstAssets || asset.burstIdentifier == nil || asset.representsBurst)
    }
  }
}

final class SimpleBackupEnumerationTests: XCTestCase {
  func testHiddenAssetsAreEnumeratedWithIsHiddenTrue() {
    let title = "ios: hidden assets are enumerated with isHidden true"
    let hidden = FakeAsset(id: "h", isHidden: true)
    let visible = FakeAsset(id: "v")

    XCTAssertEqual(SyncClassification.flags(for: hidden).isHidden, true, title)
    XCTAssertEqual(SyncClassification.flags(for: hidden, inAlbumOf: .hidden).isHidden, true, title)
    XCTAssertEqual(SyncClassification.flags(for: visible).isHidden, false, title)
    XCTAssertTrue(SyncClassification.fetchPolicy(for: FakeCollection.hiddenAlbum).includeHiddenAssets, title)
    XCTAssertFalse(SyncClassification.fetchPolicy(for: FakeCollection.recents).includeHiddenAssets, title)
    XCTAssertFalse(SyncClassification.fetchPolicy(for: FakeCollection.userAlbum).includeHiddenAssets, title)
    XCTAssertTrue(SyncClassification.hashingPolicy.includeHiddenAssets, title)
  }

  func testNonPickedBurstFramesAreEnumeratedWithIsSafetyNetTrue() {
    let title = "ios: non-picked burst frames are enumerated with isSafetyNet true"
    let nonPicked = FakeAsset(id: "f2", burstIdentifier: "b")
    let representative = FakeAsset(id: "f1", burstIdentifier: "b", representsBurst: true)
    let userPicked = FakeAsset(id: "f3", burstIdentifier: "b", isUserPickedBurstFrame: true)
    let single = FakeAsset(id: "s")

    XCTAssertTrue(SyncClassification.flags(for: nonPicked).isSafetyNet, title)
    XCTAssertTrue(SyncClassification.flags(for: nonPicked, inAlbumOf: .smart).isSafetyNet, title)
    XCTAssertFalse(SyncClassification.flags(for: representative).isSafetyNet, title)
    XCTAssertFalse(SyncClassification.flags(for: userPicked).isSafetyNet, title)
    XCTAssertFalse(SyncClassification.flags(for: single).isSafetyNet, title)

    let recents = SyncClassification.fetchPolicy(for: FakeCollection.recents)
    XCTAssertTrue(recents.fetchesWholeLibrary, title)
    XCTAssertTrue(recents.includeAllBurstAssets, title)
    XCTAssertFalse(SyncClassification.fetchPolicy(for: FakeCollection.userAlbum).includeAllBurstAssets, title)
    XCTAssertFalse(SyncClassification.fetchPolicy(for: FakeCollection.favourites).includeAllBurstAssets, title)
    XCTAssertTrue(SyncClassification.changedAssetsPolicy.includeAllBurstAssets, title)
    XCTAssertTrue(SyncClassification.hashingPolicy.includeAllBurstAssets, title)

    let library = FakeLibrary(assets: [representative, nonPicked, userPicked])
    let recentsIds = library.fetch(["f1", "f2", "f3"], recents).map(\.id)
    XCTAssertEqual(recentsIds, ["f1", "f2", "f3"], title)
    XCTAssertEqual(Set(recentsIds).count, recentsIds.count, title)
  }

  func testICloudSharedAlbumAssetsAreEnumeratedWithIsSafetyNetTrue() {
    let title = "ios: iCloud shared album assets are enumerated with isSafetyNet true"
    let sharedSource = FakeAsset(id: "c", isCloudSharedSource: true)
    let plain = FakeAsset(id: "p")

    XCTAssertTrue(SyncClassification.flags(for: sharedSource).isSafetyNet, title)
    XCTAssertTrue(SyncClassification.flags(for: plain, inAlbumOf: .cloudShared).isSafetyNet, title)
    XCTAssertFalse(SyncClassification.flags(for: plain, inAlbumOf: .user).isSafetyNet, title)
    XCTAssertFalse(SyncClassification.flags(for: plain, inAlbumOf: .smart).isSafetyNet, title)
    XCTAssertFalse(SyncClassification.flags(for: plain).isSafetyNet, title)
    XCTAssertEqual(SyncClassification.fetchPolicy(for: FakeCollection.cloudSharedAlbum), .regularAlbum, title)
  }

  func testAlbumsReportKindUserSmartCloudSharedOrHidden() {
    let title = "ios: albums report kind user, smart, cloudShared or hidden"
    XCTAssertEqual(SyncClassification.albumKind(of: FakeCollection.userAlbum), .user, title)
    XCTAssertEqual(SyncClassification.albumKind(of: FakeCollection.cloudSharedAlbum), .cloudShared, title)
    XCTAssertEqual(SyncClassification.albumKind(of: FakeCollection.recents), .smart, title)
    XCTAssertEqual(SyncClassification.albumKind(of: FakeCollection.favourites), .smart, title)
    XCTAssertEqual(SyncClassification.albumKind(of: FakeCollection.hiddenAlbum), .hidden, title)
  }

  func testHidingAnAssetOnTheDeviceAppearsAsAChangeInGetMediaChanges() {
    let title = "ios: hiding an asset on the device appears as a change in getMediaChanges"
    let library = FakeLibrary(assets: [
      FakeAsset(id: "a"),
      FakeAsset(id: "h", isHidden: true),
    ])

    let changed = SyncClassification.changedAssets(in: [["h"], ["a", "h"], []], id: \.id, fetch: library.fetch)

    XCTAssertEqual(changed.map(\.id).sorted(), ["a", "h"], title)
    let hidden = changed.first { $0.id == "h" }
    XCTAssertEqual(hidden.map { SyncClassification.flags(for: $0).isHidden }, true, title)
  }
}
