// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "RomanescoCore",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [.library(name: "RomanescoKit", targets: ["RomanescoKit"])],
    targets: [
        .target(
            name: "RomanescoKit",
            path: "Sources/RomanescoKit",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .testTarget(name: "RomanescoKitTests", dependencies: ["RomanescoKit"], path: "Tests/RomanescoKitTests")
    ]
)

