// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Kiri",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Kiri"),
        .testTarget(name: "KiriTests", dependencies: ["Kiri"])
    ]
)
