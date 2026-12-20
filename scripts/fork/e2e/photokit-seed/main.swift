import Foundation
import Photos
import UIKit

struct SeedPlan: Decodable {
  struct Album: Decodable {
    let name: String
    let files: [String]
  }

  struct Photo: Decodable {
    let file: String
    let taken: String
  }

  let photos: [Photo]
  let albums: [Album]
  let hide: [String]
}

struct AssetReport: Encodable {
  let file: String
  let localId: String
  let isHidden: Bool
  let burstIdentifier: String?
  let representsBurst: Bool
  let burstSelection: UInt
  let sourceType: UInt
  let createdAt: Double?
}

struct CollectionReport: Encodable {
  let title: String
  let type: Int
  let subtype: Int
  let count: Int
}

struct SeedReport: Encodable {
  let assets: [AssetReport]
  let collections: [CollectionReport]
}

enum SeedError: Error, CustomStringConvertible {
  case notAuthorised(PHAuthorizationStatus)
  case missingPlan
  case missingAsset(String)

  var description: String {
    switch self {
    case .notAuthorised(let status): return "photo library access is \(status.rawValue), not authorised"
    case .missingPlan: return "no seed plan was passed as the first launch argument"
    case .missingAsset(let file): return "no asset in the photo library is named \(file)"
    }
  }
}

enum Seeder {
  static func emit(_ line: String) {
    FileHandle.standardOutput.write(Data((line + "\n").utf8))
  }

  static func authorise() throws {
    var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    emit(
      "E2E-SEED-STATUS authorisation \(status.rawValue) legacy \(PHPhotoLibrary.authorizationStatus().rawValue) "
        + "addOnly \(PHPhotoLibrary.authorizationStatus(for: .addOnly).rawValue) bundle \(Bundle.main.bundleIdentifier ?? "none")"
    )
    if status == .notDetermined {
      let done = DispatchSemaphore(value: 0)
      PHPhotoLibrary.requestAuthorization(for: .readWrite) { newStatus in
        status = newStatus
        done.signal()
      }
      if done.wait(timeout: .now() + 20) == .timedOut {
        emit("E2E-SEED-STATUS the authorisation request was never answered")
      }
    }
    guard status == .authorized else { throw SeedError.notAuthorised(status) }
  }

  static func libraryOptions() -> PHFetchOptions {
    let options = PHFetchOptions()
    options.includeHiddenAssets = true
    options.includeAllBurstAssets = true
    return options
  }

  static func assetsByFile() -> [String: PHAsset] {
    var byFile: [String: PHAsset] = [:]
    PHAsset.fetchAssets(with: libraryOptions()).enumerateObjects { asset, _, _ in
      if let name = PHAssetResource.assetResources(for: asset).first?.originalFilename {
        byFile[name] = asset
      }
    }
    return byFile
  }

  static func lookup(_ files: [String], in byFile: [String: PHAsset]) throws -> [PHAsset] {
    return try files.map { file in
      guard let asset = byFile[file] else { throw SeedError.missingAsset(file) }
      return asset
    }
  }

  static func takenDate(of file: String, in plan: SeedPlan) -> Date? {
    guard let taken = plan.photos.first(where: { $0.file == file })?.taken else { return nil }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "UTC")
    formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
    return formatter.date(from: taken)
  }

  static func fetch(_ id: String) -> PHAsset? {
    return PHAsset.fetchAssets(withLocalIdentifiers: [id], options: libraryOptions()).firstObject
  }

  static func hiddenAlbumCount() -> Int {
    let hidden = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumAllHidden, options: nil)
    guard let album = hidden.firstObject else { return -1 }
    return PHAsset.fetchAssets(in: album, options: libraryOptions()).count
  }

  static func createHidden(_ plan: SeedPlan) throws -> [String: PHAsset] {
    let documents = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    var created: [String: PHAsset] = [:]
    for file in plan.hide {
      emit("E2E-SEED-STATUS creating \(file) as hidden; the Hidden album holds \(hiddenAlbumCount())")
      var localId: String?
      try PHPhotoLibrary.shared().performChangesAndWait {
        let request = PHAssetCreationRequest.forAsset()
        let options = PHAssetResourceCreationOptions()
        options.originalFilename = file
        request.addResource(with: .photo, fileURL: documents.appendingPathComponent(file), options: options)
        request.creationDate = takenDate(of: file, in: plan)
        request.isHidden = true
        localId = request.placeholderForCreatedAsset?.localIdentifier
      }
      let asset = localId.flatMap(fetch)
      emit(
        "E2E-SEED-STATUS created \(file) as \(localId ?? "nil"): fetchable \(asset != nil), "
          + "hidden \(asset?.isHidden ?? false); the Hidden album holds \(hiddenAlbumCount())"
      )
      if let asset {
        created[file] = asset
      }
    }
    return created
  }

  static func apply(_ plan: SeedPlan) throws {
    let hidden = try createHidden(plan)
    let byFile = assetsByFile().merging(hidden) { _, created in created }
    for album in plan.albums {
      let assets = try lookup(album.files.filter { byFile[$0] != nil || !plan.hide.contains($0) }, in: byFile)
      emit("E2E-SEED-STATUS creating album \(album.name) with \(assets.count) assets")
      try PHPhotoLibrary.shared().performChangesAndWait {
        let request = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: album.name)
        request.addAssets(assets as NSArray)
      }
    }
  }

  static func report() -> SeedReport {
    var assets: [AssetReport] = []
    PHAsset.fetchAssets(with: libraryOptions()).enumerateObjects { asset, _, _ in
      assets.append(
        AssetReport(
          file: PHAssetResource.assetResources(for: asset).first?.originalFilename ?? "",
          localId: asset.localIdentifier,
          isHidden: asset.isHidden,
          burstIdentifier: asset.burstIdentifier,
          representsBurst: asset.representsBurst,
          burstSelection: asset.burstSelectionTypes.rawValue,
          sourceType: asset.sourceType.rawValue,
          createdAt: asset.creationDate?.timeIntervalSince1970
        ))
    }
    var collections: [CollectionReport] = []
    for type in [PHAssetCollectionType.album, .smartAlbum] {
      PHAssetCollection.fetchAssetCollections(with: type, subtype: .any, options: nil).enumerateObjects { collection, _, _ in
        let count = PHAsset.fetchAssets(in: collection, options: libraryOptions()).count
        collections.append(
          CollectionReport(
            title: collection.localizedTitle ?? "",
            type: collection.assetCollectionType.rawValue,
            subtype: collection.assetCollectionSubtype.rawValue,
            count: count
          ))
      }
    }
    return SeedReport(assets: assets.sorted { $0.file < $1.file }, collections: collections)
  }

  static func run() {
    do {
      guard CommandLine.arguments.count > 1, let data = CommandLine.arguments[1].data(using: .utf8) else {
        throw SeedError.missingPlan
      }
      let plan = try JSONDecoder().decode(SeedPlan.self, from: data)
      try authorise()
      emit("E2E-SEED-STATUS found \(assetsByFile().keys.sorted())")
      try apply(plan)
      emit("E2E-SEED-STATUS changes applied")
      let encoded = try JSONEncoder().encode(report())
      emit("E2E-SEED-REPORT " + encoded.base64EncodedString())
      exit(0)
    } catch {
      emit("E2E-SEED-ERROR \(error)")
      exit(1)
    }
  }
}

final class AppDelegate: UIResponder, UIApplicationDelegate {
  var window: UIWindow?

  func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    window = UIWindow(frame: UIScreen.main.bounds)
    window?.rootViewController = UIViewController()
    window?.makeKeyAndVisible()
    DispatchQueue.global(qos: .userInitiated).async { Seeder.run() }
    return true
  }
}

UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, NSStringFromClass(AppDelegate.self))
