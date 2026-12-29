// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "FlClashRuleManager",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "FlClashRuleManagerCore", targets: ["FlClashRuleManagerCore"]),
        .executable(name: "FlClashRuleManager", targets: ["FlClashRuleManager"])
    ],
    targets: [
        .target(
            name: "FlClashRuleManagerCore",
            path: "Sources/FlClashRuleManagerCore"
        ),
        .executableTarget(
            name: "FlClashRuleManager",
            dependencies: ["FlClashRuleManagerCore"],
            path: "Sources/FlClashRuleManager"
        ),
        .testTarget(
            name: "FlClashRuleManagerCoreTests",
            dependencies: ["FlClashRuleManagerCore"],
            path: "Tests/FlClashRuleManagerCoreTests"
        )
    ]
)
