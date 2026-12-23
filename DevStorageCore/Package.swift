// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DevStorageCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "DevStorageCore", targets: ["DevStorageCore"]),
        .executable(name: "scan-report", targets: ["scan-report"]),
    ],
    targets: [
        .target(name: "DevStorageCore"),
        .executableTarget(name: "scan-report", dependencies: ["DevStorageCore"]),
        .testTarget(name: "DevStorageCoreTests", dependencies: ["DevStorageCore"]),
    ]
)
