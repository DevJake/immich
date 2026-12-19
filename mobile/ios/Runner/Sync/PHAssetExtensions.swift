import Photos

extension PHAsset {
  var platformPlaybackStyle: PlatformAssetPlaybackStyle {
    switch playbackStyle {
    case .image: return .image
    case .imageAnimated: return .imageAnimated
    case .livePhoto: return .livePhoto
    case .video: return .video
    case .videoLooping: return .videoLooping
    @unknown default: return .unknown
    }
  }

  func toPlatformAsset(inAlbumOf kind: SyncAlbumKind? = nil) -> PlatformAsset {
    let flags = SyncClassification.flags(for: self, inAlbumOf: kind)
    return PlatformAsset(
      id: localIdentifier,
      name: title,
      type: Int64(mediaType.rawValue),
      createdAt: creationDate.map { Int64($0.timeIntervalSince1970) },
      updatedAt: modificationDate.map { Int64($0.timeIntervalSince1970) },
      width: Int64(pixelWidth),
      height: Int64(pixelHeight),
      durationMs: Int64(duration * 1000),
      orientation: 0,
      isFavorite: isFavorite,
      adjustmentTime: adjustmentTimestamp,
      latitude: location?.coordinate.latitude,
      longitude: location?.coordinate.longitude,
      playbackStyle: platformPlaybackStyle,
      isHidden: flags.isHidden,
      isSafetyNet: flags.isSafetyNet
    )
  }

  var title: String {
    return filename ?? originalFilename ?? "<unknown>"
  }

  var filename: String? {
    return value(forKey: "filename") as? String
  }

  var adjustmentTimestamp: Int64? {
    if let date = value(forKey: "adjustmentTimestamp") as? Date {
      return Int64(date.timeIntervalSince1970)
    }
    return nil
  }

  // This method is expected to be slow as it goes through the asset resources to fetch the originalFilename
  var originalFilename: String? {
    return getResource()?.originalFilename
  }

  func getResource() -> PHAssetResource? {
    let resources = PHAssetResource.assetResources(for: self)

    let filteredResources = resources.filter { $0.isMediaResource && isValidResourceType($0.type) }

    guard !filteredResources.isEmpty else {
      return nil
    }

    if filteredResources.count == 1 {
      return filteredResources.first
    }

    if let currentResource = filteredResources.first(where: { $0.isCurrent }) {
      return currentResource
    }

    if let fullSizeResource = filteredResources.first(where: { isFullSizeResourceType($0.type) }) {
      return fullSizeResource
    }

    return nil
  }

  private func isValidResourceType(_ type: PHAssetResourceType) -> Bool {
    switch mediaType {
    case .image:
      return [.photo, .alternatePhoto, .fullSizePhoto].contains(type)
    case .video:
      return [.video, .fullSizeVideo, .fullSizePairedVideo].contains(type)
    default:
      return false
    }
  }

  private func isFullSizeResourceType(_ type: PHAssetResourceType) -> Bool {
    switch mediaType {
    case .image:
      return type == .fullSizePhoto
    case .video:
      return type == .fullSizeVideo
    default:
      return false
    }
  }
}

extension PHAsset: SyncAssetTraits {
  var isUserPickedBurstFrame: Bool {
    return burstSelectionTypes.contains(.userPick)
  }

  var isCloudSharedSource: Bool {
    return sourceType.contains(.typeCloudShared)
  }
}

extension PHAssetCollection: SyncCollectionTraits {
  var isSmartCollection: Bool {
    return assetCollectionType == .smartAlbum
  }

  var isCloudSharedCollection: Bool {
    return assetCollectionSubtype == .albumCloudShared || assetCollectionSubtype == .albumMyPhotoStream
  }

  var isAllHiddenCollection: Bool {
    return assetCollectionSubtype == .smartAlbumAllHidden
  }

  var isUserLibraryCollection: Bool {
    return assetCollectionSubtype == .smartAlbumUserLibrary
  }

  var syncAlbumKind: SyncAlbumKind {
    return SyncClassification.albumKind(of: self)
  }

  var syncFetchPolicy: SyncFetchPolicy {
    return SyncClassification.fetchPolicy(for: self)
  }
}

extension SyncAlbumKind {
  var platformAlbumKind: PlatformAlbumKind {
    switch self {
    case .user: return .user
    case .smart: return .smart
    case .cloudShared: return .cloudShared
    case .hidden: return .hidden
    }
  }
}

extension PHFetchOptions {
  convenience init(policy: SyncFetchPolicy) {
    self.init()
    includeHiddenAssets = policy.includeHiddenAssets
    includeAllBurstAssets = policy.includeAllBurstAssets
  }
}
