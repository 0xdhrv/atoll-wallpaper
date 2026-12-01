// swift-tools-version: 6.0
// AtollCore holds the pure types and functions so they can be
// fixture-tested with `swift test` without building the app.
import PackageDescription

let package = Package(
    name: "AtollCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "AtollCore", targets: ["AtollCore"]),
    ],
    targets: [
        .target(
            name: "AtollCore",
            path: "Atoll/Core"
        ),
        .testTarget(
            name: "AtollTests",
            dependencies: ["AtollCore"],
            path: "AtollTests",
            exclude: ["Fixtures"]
        ),
    ]
)
