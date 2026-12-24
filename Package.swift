// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "SimpleSnapshotTesting",
    platforms: [.iOS(.v17)],
    products: [
        .library(name: "SimpleSnapshotTesting", targets: ["SimpleSnapshotTesting"])
    ],
    targets: [
        .target(name: "SimpleSnapshotTesting"),
        .testTarget(name: "SimpleSnapshotTestingTests", dependencies: ["SimpleSnapshotTesting"])
    ]
)
