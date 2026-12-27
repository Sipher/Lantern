// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Lantern",
    platforms: [.macOS(.v14)],
    targets: [
        // gauthierpiarrette/highball v0.10.32 (GPL-3.0), locked. Every difference from it is listed in
        // docs/KIT_PATCHES.md, and scripts/check-kit.sh proves the list complete. Upgrade on purpose only.
        .target(name: "HighballKit"),
        .target(name: "LanternCore", dependencies: ["HighballKit"]),
        .executableTarget(name: "Lantern", dependencies: ["LanternCore"], path: "Sources/LanternApp"),
        .executableTarget(name: "lantern-check", dependencies: ["LanternCore"], path: "Sources/LanternCheck"),
        .testTarget(name: "LanternCoreTests", dependencies: ["LanternCore"]),
    ]
)
