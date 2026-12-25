// swift-tools-version: 6.0
import Foundation
import PackageDescription

// xtool 1.26 uses this SwiftPM artifact bundle on Linux. Apple-runner builds
// provide the actual device or simulator SDK via xcrun. Do not guess an SDK version.
let environment = ProcessInfo.processInfo.environment
#if os(Linux)
    let swiftPMDirectory =
        environment["XDG_CONFIG_HOME"].map {
            URL(fileURLWithPath: $0).appendingPathComponent("swiftpm")
        } ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".swiftpm")
    let installedSDK = swiftPMDirectory.appendingPathComponent(
        "swift-sdks/darwin.artifactbundle/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk"
    )
    let sdkRoot: String? = environment["MUSIC_PLAYER_SDK_ROOT"] ?? installedSDK.path
#else
    let sdkRoot = environment["MUSIC_PLAYER_SDK_ROOT"]
#endif
// Forward the real SDK root to Clang: https://github.com/xtool-org/xtool/issues/351
let sdkLinkerSettings: [LinkerSetting] =
    sdkRoot.map {
        [.unsafeFlags(["-Xclang-linker", "-isysroot", "-Xclang-linker", $0], .when(platforms: [.iOS]))]
    } ?? []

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
            ],
            linkerSettings: sdkLinkerSettings
        )
    ]
)
