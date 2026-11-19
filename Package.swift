// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "RomanescoCore",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [.library(name: "RomanescoKit", targets: ["RomanescoKit"])],
    targets: [
        .binaryTarget(name: "Ensembles", path: "Vendor/Ensembles3/3.1.0/Ensembles.xcframework"),
        .binaryTarget(name: "EnsemblesCloudKit", path: "Vendor/Ensembles3/3.1.0/EnsemblesCloudKit.xcframework"),
        .binaryTarget(name: "EnsemblesLocalFile", path: "Vendor/Ensembles3/3.1.0/EnsemblesLocalFile.xcframework"),
        .target(
            name: "RomanescoKit",
            dependencies: ["Ensembles", "EnsemblesCloudKit"],
            path: "Sources/RomanescoKit",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .testTarget(name: "RomanescoKitTests", dependencies: ["RomanescoKit", "EnsemblesLocalFile", "Ensembles"], path: "Tests/RomanescoKitTests")
    ]
)

