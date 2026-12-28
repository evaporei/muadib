// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "muadib",
    platforms: [
        .macOS(.v13),
    ],
    products: [
        .executable(name: "muadib", targets: ["muadib"]),
        .library(name: "MuadibCore", targets: ["MuadibCore"]),
    ],
    targets: [
        .target(
            name: "MuadibCore",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("AppKit"),
            ]
        ),
        .executableTarget(
            name: "muadib",
            dependencies: ["MuadibCore"]
        ),
        .testTarget(
            name: "MuadibCoreTests",
            dependencies: ["MuadibCore"]
        ),
    ]
)
