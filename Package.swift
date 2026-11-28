// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "mouse-keeper",
    platforms: [
        .macOS(.v13),
    ],
    products: [
        .executable(name: "mouse-keeper", targets: ["MouseKeeperCLI"]),
        .executable(name: "mouse-keeper-bar", targets: ["MouseKeeperBar"]),
    ],
    dependencies: [
        .package(
            url: "https://github.com/sparkle-project/Sparkle",
            from: "2.10.1"
        ),
    ],
    targets: [
        .target(name: "MouseKeeperCore"),
        .executableTarget(
            name: "MouseKeeperCLI",
            dependencies: ["MouseKeeperCore"]
        ),
        // The menu bar app deliberately has no dependency on MouseKeeperCore:
        // it only executes the documented CLI and decodes its JSON.
        .executableTarget(
            name: "MouseKeeperBar",
            dependencies: [
                .product(name: "Sparkle", package: "Sparkle"),
            ]
        ),
    ]
)
