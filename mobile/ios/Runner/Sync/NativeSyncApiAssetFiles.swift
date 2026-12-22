import Photos

extension PHAssetResource: AssetResourceTraits {
  var resourceKind: AssetResourceKind {
    switch type {
    case .pairedVideo: return .pairedVideo
    case .fullSizePairedVideo: return .fullSizePairedVideo
    default: return .other
    }
  }
}

extension NativeSyncApiImpl {
  func getAssetFiles(assetId: String, allowNetworkAccess: Bool, completion: @escaping (Result<PlatformAssetFiles?, Error>) -> Void) {
    Task { [weak self] in
      let result: Result<PlatformAssetFiles?, Error>
      do {
        result = .success(try await NativeSyncApiImpl.exportAssetFiles(assetId: assetId, allowNetworkAccess: allowNetworkAccess))
      } catch {
        result = .failure(error)
      }
      self?.completeWhenActive(for: completion, with: result)
    }
  }

  func getAssetUploadSize(assetId: String) throws -> Int64? {
    let fetched = PHAsset.fetchAssets(withLocalIdentifiers: [assetId], options: PHFetchOptions(policy: AssetFileSelection.fetchPolicy))
    guard let asset = fetched.firstObject, let primary = asset.getResource() else {
      return nil
    }
    var resources = [primary]
    if asset.mediaSubtypes.contains(.photoLive),
       let motion = AssetFileSelection.motionResource(of: PHAssetResource.assetResources(for: asset)) {
      resources.append(motion)
    }
    return AssetFileSelection.uploadBytes(resources.map { ($0.value(forKey: "fileSize") as? NSNumber)?.int64Value })
  }

  private static func exportAssetFiles(assetId: String, allowNetworkAccess: Bool) async throws -> PlatformAssetFiles? {
    let fetched = PHAsset.fetchAssets(withLocalIdentifiers: [assetId], options: PHFetchOptions(policy: AssetFileSelection.fetchPolicy))
    guard let asset = fetched.firstObject, let primary = asset.getResource() else {
      return nil
    }

    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("immich-asset-files", isDirectory: true)
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

    do {
      return try await exportFiles(of: asset, primary: primary, into: directory, allowNetworkAccess: allowNetworkAccess)
    } catch {
      try? FileManager.default.removeItem(at: directory)
      throw error
    }
  }

  private static func exportFiles(
    of asset: PHAsset,
    primary: PHAssetResource,
    into directory: URL,
    allowNetworkAccess: Bool
  ) async throws -> PlatformAssetFiles {
    let file = try await write(primary, of: asset, into: directory, allowNetworkAccess: allowNetworkAccess)

    var motionFile: URL?
    if asset.mediaSubtypes.contains(.photoLive),
       let motion = AssetFileSelection.motionResource(of: PHAssetResource.assetResources(for: asset)) {
      let motionDirectory = directory.appendingPathComponent("motion", isDirectory: true)
      try FileManager.default.createDirectory(at: motionDirectory, withIntermediateDirectories: true)
      motionFile = try await write(motion, of: asset, into: motionDirectory, allowNetworkAccess: allowNetworkAccess)
    }

    return PlatformAssetFiles(filePath: file.path, motionFilePath: motionFile?.path)
  }

  private static func write(
    _ resource: PHAssetResource,
    of asset: PHAsset,
    into directory: URL,
    allowNetworkAccess: Bool
  ) async throws -> URL {
    let name = AssetFileSelection.uploadFileName(originalFilename: resource.originalFilename, fallbackId: asset.localIdentifier)
    let url = directory.appendingPathComponent(name)
    let options = PHAssetResourceRequestOptions()
    options.isNetworkAccessAllowed = allowNetworkAccess

    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
      PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: options) { error in
        if let error {
          continuation.resume(throwing: error)
        } else {
          continuation.resume()
        }
      }
    }
    return url
  }
}
