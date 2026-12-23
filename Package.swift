// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Wallplayer",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Wallplayer", targets: ["Wallplayer"])],
    targets: [
        .executableTarget(name: "Wallplayer"),
        .testTarget(name: "WallplayerTests", dependencies: ["Wallplayer"])
    ],
    swiftLanguageVersions: [.v5]
)
