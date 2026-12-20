import Foundation

enum AssetResourceKind: Equatable {
  case pairedVideo
  case fullSizePairedVideo
  case other
}

protocol AssetResourceTraits {
  var resourceKind: AssetResourceKind { get }
}

enum AssetFileSelection {
  static let fetchPolicy = SyncClassification.hashingPolicy

  static func motionResource<Resource: AssetResourceTraits>(of resources: [Resource]) -> Resource? {
    return resources.first { $0.resourceKind == .fullSizePairedVideo }
      ?? resources.first { $0.resourceKind == .pairedVideo }
  }

  static func uploadFileName(originalFilename: String, fallbackId: String) -> String {
    let lastComponent = (originalFilename as NSString).lastPathComponent
    if lastComponent.isEmpty || lastComponent == "." || lastComponent == ".." || lastComponent == "/" {
      return fallbackId.replacingOccurrences(of: "/", with: "_")
    }
    return lastComponent
  }

  static func uploadBytes(_ sizes: [Int64?]) -> Int64? {
    if sizes.isEmpty {
      return nil
    }
    var total: Int64 = 0
    for size in sizes {
      guard let size else {
        return nil
      }
      total += size
    }
    return total
  }
}
