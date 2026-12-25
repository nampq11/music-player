// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PlayerCore",
    platforms: [.iOS(.v18)],
    products: [
        .library(name: "PlayerCore", targets: ["PlayerCore"])
    ],
    targets: [
        .systemLibrary(name: "CSQLite", pkgConfig: "sqlite3", providers: [.apt(["libsqlite3-dev"])]),
        .target(name: "PlayerCore", dependencies: [.target(name: "CSQLite", condition: .when(platforms: [.linux]))]),
        .testTarget(name: "PlayerCoreTests", dependencies: ["PlayerCore"]),
    ]
)
