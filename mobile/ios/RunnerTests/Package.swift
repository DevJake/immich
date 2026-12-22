// swift-tools-version:5.9
import PackageDescription

let package = Package(
  name: "RunnerTests",
  platforms: [.macOS(.v13)],
  targets: [
    .target(name: "SyncClassification", path: "Sources/SyncClassification"),
    .target(name: "BackgroundUploadPolicy", path: "Sources/BackgroundUploadPolicy"),
    .target(name: "SharedAppGroup", path: "Sources/SharedAppGroup"),
    .testTarget(
      name: "RunnerTests",
      dependencies: ["SyncClassification", "BackgroundUploadPolicy", "SharedAppGroup"],
      path: "Tests/RunnerTests"
    ),
  ]
)
