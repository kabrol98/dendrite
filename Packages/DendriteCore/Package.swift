// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DendriteCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "DendriteCore", targets: ["DendriteCore"]),
        .library(name: "DendriteStoreSQLite", targets: ["DendriteStoreSQLite"]),
        .library(name: "DendriteAppCore", targets: ["DendriteAppCore"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.9.0"),
    ],
    targets: [
        .target(name: "DendriteCore"),
        .target(
            name: "DendriteStoreSQLite",
            dependencies: ["DendriteCore", .product(name: "GRDB", package: "GRDB.swift")]
        ),
        .target(
            name: "DendriteAppCore",
            dependencies: ["DendriteCore", "DendriteStoreSQLite"]
        ),
        .executableTarget(
            name: "DendriteEval",
            dependencies: ["DendriteAppCore", "DendriteCore"]
        ),
        .testTarget(
            name: "DendriteCoreTests",
            dependencies: [
                "DendriteCore", "DendriteStoreSQLite", .product(name: "GRDB", package: "GRDB.swift"),
            ]
        ),
        .testTarget(
            name: "DendriteAppCoreTests",
            dependencies: ["DendriteAppCore", "DendriteCore", "DendriteStoreSQLite"]
        ),
    ]
)
