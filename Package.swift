// swift-tools-version: 6.0
import PackageDescription

// The library and example both build without an audio host.
let package = Package(
    name: "OrphneOpenUI",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(name: "OrphneOpenUI", targets: ["OrphneOpenUI"])
    ],
    dependencies: [
        .package(url: "https://github.com/thesysdev/openui", exact: "1.3.0")
    ],
    targets: [
        .target(
            name: "OrphneOpenUI",
            dependencies: [
                .product(name: "OpenUI", package: "openui"),
                .product(name: "OpenUILang", package: "openui")
            ],
            resources: [.process("Resources")]
        ),
        .executableTarget(
            name: "DelayDemo",
            dependencies: ["OrphneOpenUI"],
            path: "Examples/DelayDemo"
        ),
        .testTarget(name: "OrphneOpenUITests", dependencies: ["OrphneOpenUI"], exclude: ["Golden"])
    ]
)
