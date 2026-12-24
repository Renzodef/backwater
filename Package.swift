// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Backwater",
    defaultLocalization: "en",
    platforms: [.iOS("26.0"), .macOS("26.0"), .watchOS("26.0")],
    products: [
        .library(name: "BackwaterKit", targets: ["BackwaterKit"]),
        .library(name: "BackwaterUI", targets: ["BackwaterUI"]),
        .library(name: "BackwaterGlance", targets: ["BackwaterGlance"]),
        .library(name: "BackwaterWatch", targets: ["BackwaterWatch"]),
    ],
    targets: [
        .target(name: "BackwaterKit"),
        .target(name: "BackwaterGlance", swiftSettings: [.swiftLanguageMode(.v5)]),
        .target(name: "BackwaterWatch", dependencies: ["BackwaterKit", "BackwaterGlance"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .target(name: "CarPlayGuard"),
        .target(
            name: "BackwaterUI",
            dependencies: ["BackwaterKit", "BackwaterGlance", .target(name: "CarPlayGuard", condition: .when(platforms: [.iOS]))],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "backwater-snapshots",
            dependencies: ["BackwaterUI", "BackwaterGlance", "BackwaterWatch"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "BackwaterKitTests",
            dependencies: ["BackwaterKit"]
        ),
        .testTarget(
            name: "BackwaterUITests",
            dependencies: ["BackwaterUI", "BackwaterWatch"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
