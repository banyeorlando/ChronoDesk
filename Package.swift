// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "ChronoDesk",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "ChronoDeskCore", targets: ["ChronoDeskCore"]),
        .executable(name: "ChronoDeskApp", targets: ["ChronoDeskApp"]),
    ],
    targets: [
        .target(name: "ChronoDeskCore"),
        .executableTarget(
            name: "ChronoDeskApp",
            dependencies: ["ChronoDeskCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("ServiceManagement"),
            ]
        ),
        .testTarget(name: "ChronoDeskCoreTests", dependencies: ["ChronoDeskCore"]),
    ]
)
