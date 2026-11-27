// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "mouse-keeper",
    platforms: [
        .macOS(.v13),
    ],
    products: [
        .executable(name: "mouse-keeper", targets: ["MouseKeeperCLI"]),
    ],
    targets: [
        .target(name: "MouseKeeperCore"),
        .executableTarget(
            name: "MouseKeeperCLI",
            dependencies: ["MouseKeeperCore"]
        ),
    ]
)
