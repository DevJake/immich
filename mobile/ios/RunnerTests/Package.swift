// swift-tools-version:5.9
import PackageDescription

let package = Package(
  name: "RunnerTests",
  platforms: [.macOS(.v13)],
  targets: [
    .testTarget(name: "RunnerTests", path: "Tests/RunnerTests")
  ]
)
