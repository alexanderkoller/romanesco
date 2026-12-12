// swift-tools-version: 5.9
import PackageDescription

// Ensembles 3 (https://github.com/mentalfaculty/Ensembles3) is proprietary
// software under its own licence, not under Romanesco's Apache License.
//
// This package declares only the free Ensembles modules Romanesco uses.
// Depending on the upstream package instead would make Swift Package Manager
// download every binary it declares, paid modules included.
//
// To update: set `version`, then copy the three checksums from the upstream
// Package.swift at that tag. Swift Package Manager rejects a download whose
// checksum does not match.
let version = "3.1.4"
let base = "https://github.com/mentalfaculty/Ensembles3/releases/download/\(version)"

let package = Package(
    name: "Ensembles3",
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [
        .library(name: "Ensembles", targets: ["Ensembles"]),
        .library(name: "EnsemblesCloudKit", targets: ["EnsemblesCloudKit"]),
        .library(name: "EnsemblesLocalFile", targets: ["EnsemblesLocalFile"]),
    ],
    targets: [
        .binaryTarget(
            name: "Ensembles",
            url: "\(base)/Ensembles.xcframework.zip",
            checksum: "92a0228de0f3bc2434aee97050afd79d26d29f7920d39d1a6c363ff03acf7e59"
        ),
        .binaryTarget(
            name: "EnsemblesCloudKit",
            url: "\(base)/EnsemblesCloudKit.xcframework.zip",
            checksum: "39133532864b7c8682eb35e7e6b6941fa22d19adbb629456d8ffb64fdb20e48d"
        ),
        .binaryTarget(
            name: "EnsemblesLocalFile",
            url: "\(base)/EnsemblesLocalFile.xcframework.zip",
            checksum: "7c16511597d718a136312f1b4693905568786a2d8d1433e07de58ba616e26baf"
        ),
    ]
)
