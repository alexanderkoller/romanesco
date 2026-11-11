// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "SaffronCore",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [.library(name: "SaffronKit", targets: ["SaffronKit"])],
    targets: [
        .target(
            name: "SaffronKit",
            path: "Sources/SaffronKit",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .testTarget(name: "SaffronKitTests", dependencies: ["SaffronKit"], path: "Tests/SaffronKitTests")
    ]
)

