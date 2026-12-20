import Foundation

enum SyncAlbumKind: Equatable {
  case user
  case smart
  case cloudShared
  case hidden
}

protocol SyncCollectionTraits {
  var isSmartCollection: Bool { get }
  var isCloudSharedCollection: Bool { get }
  var isAllHiddenCollection: Bool { get }
  var isUserLibraryCollection: Bool { get }
}

protocol SyncAssetTraits {
  var isHidden: Bool { get }
  var burstIdentifier: String? { get }
  var representsBurst: Bool { get }
  var isUserPickedBurstFrame: Bool { get }
  var isCloudSharedSource: Bool { get }
}

struct SyncFetchPolicy: Equatable {
  let includeHiddenAssets: Bool
  let includeAllBurstAssets: Bool
  let fetchesWholeLibrary: Bool

  static let regularAlbum = SyncFetchPolicy(includeHiddenAssets: false, includeAllBurstAssets: false, fetchesWholeLibrary: false)
}

struct SyncAssetFlags: Equatable {
  let isHidden: Bool
  let isSafetyNet: Bool
}

enum SyncClassification {
  static let changedAssetsPolicy = SyncFetchPolicy(includeHiddenAssets: true, includeAllBurstAssets: true, fetchesWholeLibrary: false)

  static let hashingPolicy = changedAssetsPolicy

  static func albumKind(of collection: SyncCollectionTraits) -> SyncAlbumKind {
    if collection.isSmartCollection {
      return collection.isAllHiddenCollection ? .hidden : .smart
    }
    return collection.isCloudSharedCollection ? .cloudShared : .user
  }

  static func fetchPolicy(for collection: SyncCollectionTraits) -> SyncFetchPolicy {
    if collection.isUserLibraryCollection {
      return SyncFetchPolicy(includeHiddenAssets: false, includeAllBurstAssets: true, fetchesWholeLibrary: true)
    }
    if albumKind(of: collection) == .hidden {
      return SyncFetchPolicy(includeHiddenAssets: true, includeAllBurstAssets: false, fetchesWholeLibrary: false)
    }
    return .regularAlbum
  }

  static func isNonPickedBurstFrame(_ asset: SyncAssetTraits) -> Bool {
    return asset.burstIdentifier != nil && !asset.representsBurst && !asset.isUserPickedBurstFrame
  }

  static func flags(for asset: SyncAssetTraits, inAlbumOf kind: SyncAlbumKind? = nil) -> SyncAssetFlags {
    let isSafetyNet = isNonPickedBurstFrame(asset) || asset.isCloudSharedSource || kind == .cloudShared
    return SyncAssetFlags(isHidden: asset.isHidden, isSafetyNet: isSafetyNet)
  }

  static func changedAssets<Asset>(
    in changedIdBatches: [Set<String>],
    id: (Asset) -> String,
    fetch: ([String], SyncFetchPolicy) throws -> [Asset]
  ) rethrows -> [Asset] {
    var seen: Set<String> = []
    var assets: [Asset] = []
    for batch in changedIdBatches where !batch.isEmpty {
      for asset in try fetch(Array(batch), changedAssetsPolicy) where seen.insert(id(asset)).inserted {
        assets.append(asset)
      }
    }
    return assets
  }
}
