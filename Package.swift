// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "RomanescoCore",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [.library(name: "RomanescoKit", targets: ["RomanescoKit"])],
    dependencies: [
        // Only the free Ensembles 3 modules; see Packages/Ensembles3/Package.swift.
        .package(path: "Packages/Ensembles3")
    ],
    targets: [
        .target(
            name: "RomanescoKit",
            dependencies: [
                .product(name: "Ensembles", package: "Ensembles3"),
                .product(name: "EnsemblesCloudKit", package: "Ensembles3")
            ],
            path: "Sources/RomanescoKit",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .testTarget(
            name: "RomanescoKitTests",
            dependencies: [
                "RomanescoKit",
                .product(name: "Ensembles", package: "Ensembles3"),
                .product(name: "EnsemblesLocalFile", package: "Ensembles3")
            ],
            path: "Tests/RomanescoKitTests"
        )
    ]
)

