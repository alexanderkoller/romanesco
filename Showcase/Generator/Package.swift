// swift-tools-version: 6.2
// Host-only tool that writes the showcase library into a fresh Romanesco store,
// which Scripts/showcase-simulator.sh copies into a simulator. Not part of the app.
import PackageDescription

let package = Package(
    name: "ShowcaseGenerator",
    platforms: [.macOS(.v15)],
    dependencies: [.package(name: "RomanescoCore", path: "../..")],
    targets: [
        .executableTarget(
            name: "ShowcaseGenerator",
            dependencies: [.product(name: "RomanescoKit", package: "RomanescoCore")]
        )
    ]
)
