// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MusicPlayer",
    platforms: [.iOS(.v18)],
    products: [
        .library(name: "MusicPlayer", targets: ["MusicPlayer"])
    ],
    dependencies: [
        .package(path: "Packages/PlayerCore")
    ],
    targets: [
        .target(
            name: "MusicPlayer",
            dependencies: [
                .product(name: "PlayerCore", package: "PlayerCore")
            ]
        )
    ]
)
