// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Backwater",
    defaultLocalization: "en",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [
        .library(name: "BackwaterKit", targets: ["BackwaterKit"]),
        .library(name: "BackwaterUI", targets: ["BackwaterUI"]),
    ],
    targets: [
        .target(name: "BackwaterKit"),
        .target(name: "CarPlayGuard"),
        .target(
            name: "BackwaterUI",
            dependencies: ["BackwaterKit", .target(name: "CarPlayGuard", condition: .when(platforms: [.iOS]))],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "backwater-snapshots",
            dependencies: ["BackwaterUI"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "BackwaterKitTests",
            dependencies: ["BackwaterKit"]
        ),
        .testTarget(
            name: "BackwaterUITests",
            dependencies: ["BackwaterUI"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
