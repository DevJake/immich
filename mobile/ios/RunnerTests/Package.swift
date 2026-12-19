// swift-tools-version:5.9
import PackageDescription

let package = Package(
  name: "RunnerTests",
  platforms: [.macOS(.v13)],
  targets: [
    .target(name: "SyncClassification", path: "Sources/SyncClassification"),
    .testTarget(name: "RunnerTests", dependencies: ["SyncClassification"], path: "Tests/RunnerTests"),
  ]
)
