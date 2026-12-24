// swift-tools-version: 6.0
import Foundation
import PackageDescription

let libraries = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("target").path

let package = Package(
    name: "Tide",
    platforms: [.macOS(.v13)],
    targets: [
        .systemLibrary(name: "CTide"),
        .executableTarget(
            name: "Tide", dependencies: ["CTide"],
            linkerSettings: [
                .unsafeFlags(["-L", libraries + "/debug"], .when(configuration: .debug)),
                .unsafeFlags(["-L", libraries + "/release"], .when(configuration: .release)),
                .linkedLibrary("tide_engine"), .linkedLibrary("iconv"), .linkedFramework("Security"),
            ]),
        .testTarget(name: "TideTests", dependencies: ["Tide"]),
    ]
)
