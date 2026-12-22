// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Risacca",
    defaultLocalization: "en",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [
        .library(name: "RisaccaKit", targets: ["RisaccaKit"]),
        .library(name: "RisaccaUI", targets: ["RisaccaUI"]),
    ],
    targets: [
        .target(name: "RisaccaKit"),
        .target(
            name: "RisaccaUI",
            dependencies: ["RisaccaKit"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "risacca-snapshots",
            dependencies: ["RisaccaUI"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "RisaccaKitTests",
            dependencies: ["RisaccaKit"]
        ),
    ]
)
