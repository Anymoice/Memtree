// swift-tools-version: 6.0
//
// MindAnkiCore — UI-agnostic domain core for the MindAnki (Memtree) app.
//
// Module graph (arrows = "depends on"):
//
//   MindAnkiCore (umbrella, re-exports everything)
//     ├── MindAnkiApkg ──► MindAnkiDatabase, MindAnkiSync, ZIPFoundation, zstd, GRDB
//     ├── MindAnkiSync ──► MindAnkiModels
//     ├── MindAnkiDatabase ──► MindAnkiModels, MindAnkiSync, MindAnkiFSRS, GRDB
//     ├── MindAnkiFSRS ──► MindAnkiModels (pure Swift, no third-party deps)
//     └── MindAnkiModels (pure Swift, zero dependencies)
//
// Every module compiles on macOS, iOS *and* Linux so the whole core can be
// unit-tested headlessly (CI / `swift test`) without Xcode or a simulator.

import PackageDescription

let commonSettings: [SwiftSetting] = [
    .enableUpcomingFeature("ExistentialAny"),
]

let package = Package(
    name: "MindAnkiCore",
    defaultLocalization: "zh-Hans",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(name: "MindAnkiCore", targets: ["MindAnkiCore"]),
        .library(name: "MindAnkiModels", targets: ["MindAnkiModels"]),
        .library(name: "MindAnkiFSRS", targets: ["MindAnkiFSRS"]),
        .library(name: "MindAnkiSync", targets: ["MindAnkiSync"]),
        .library(name: "MindAnkiDatabase", targets: ["MindAnkiDatabase"]),
        .library(name: "MindAnkiApkg", targets: ["MindAnkiApkg"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.0.0"),
        .package(url: "https://github.com/weichsel/ZIPFoundation.git", from: "0.9.19"),
        // Official zstd C library — decodes modern Anki packages (collection.anki21b, media).
        .package(url: "https://github.com/facebook/zstd.git", from: "1.5.6"),
    ],
    targets: [
        // MARK: Pure domain
        .target(
            name: "MindAnkiModels",
            swiftSettings: commonSettings
        ),
        .target(
            name: "MindAnkiFSRS",
            dependencies: ["MindAnkiModels"],
            swiftSettings: commonSettings
        ),
        .target(
            name: "MindAnkiSync",
            dependencies: ["MindAnkiModels"],
            swiftSettings: commonSettings
        ),

        // MARK: Persistence
        .target(
            name: "MindAnkiDatabase",
            dependencies: [
                "MindAnkiModels",
                "MindAnkiSync",
                "MindAnkiFSRS",
                .product(name: "GRDB", package: "GRDB.swift"),
            ],
            resources: [
                .copy("Resources/SchemaV1.sql"),
                .copy("Resources/SchemaV2.sql"),
                .copy("Resources/SchemaV3.sql"),
                .copy("Resources/SchemaV4.sql"),
                .copy("Resources/SchemaV5.sql"),
                .copy("Resources/SchemaV6.sql"),
                .copy("Resources/SchemaV7.sql"),
                .copy("Resources/SchemaV8.sql"),
                .copy("Resources/SchemaV9.sql"),
                .copy("Resources/SchemaV10.sql"),
                .copy("Resources/SchemaV11.sql"),
                .copy("Resources/SchemaV12.sql"),
            ],
            swiftSettings: commonSettings
        ),

        // MARK: Anki interop
        .target(
            name: "MindAnkiApkg",
            dependencies: [
                "MindAnkiModels",
                "MindAnkiSync",
                "MindAnkiDatabase",
                .product(name: "GRDB", package: "GRDB.swift"),
                .product(name: "ZIPFoundation", package: "ZIPFoundation"),
                .product(name: "libzstd", package: "zstd"),
            ],
            resources: [.copy("Resources/Templates")],
            swiftSettings: commonSettings
        ),

        // MARK: Umbrella
        .target(
            name: "MindAnkiCore",
            dependencies: [
                "MindAnkiModels",
                "MindAnkiFSRS",
                "MindAnkiSync",
                "MindAnkiDatabase",
                "MindAnkiApkg",
            ],
            swiftSettings: commonSettings
        ),

        // MARK: Tests (Swift Testing)
        .testTarget(name: "MindAnkiModelsTests", dependencies: ["MindAnkiModels"]),
        .testTarget(name: "MindAnkiFSRSTests", dependencies: ["MindAnkiFSRS", "MindAnkiModels"]),
        .testTarget(name: "MindAnkiSyncTests", dependencies: ["MindAnkiSync", "MindAnkiModels"]),
        .testTarget(
            name: "MindAnkiDatabaseTests",
            dependencies: [
                "MindAnkiDatabase",
                "MindAnkiFSRS",
                "MindAnkiSync",
                "MindAnkiModels",
                .product(name: "GRDB", package: "GRDB.swift"),
            ]
        ),
        .testTarget(
            name: "MindAnkiApkgTests",
            dependencies: [
                "MindAnkiApkg",
                "MindAnkiDatabase",
                "MindAnkiModels",
                .product(name: "GRDB", package: "GRDB.swift"),
                .product(name: "ZIPFoundation", package: "ZIPFoundation"),
                .product(name: "libzstd", package: "zstd"),
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)
