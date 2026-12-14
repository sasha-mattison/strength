// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "StrengthCore",
    platforms: [.iOS(.v18), .macOS(.v14)],
    products: [.library(name: "StrengthCore", targets: ["StrengthCore"])],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.0.0"),
    ],
    targets: [
        .target(
            name: "StrengthCore",
            dependencies: [.product(name: "GRDB", package: "GRDB.swift")],
            resources: [.copy("Resources/exercises.json"), .copy("Resources/usda-foods.json")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "StrengthCoreTests",
            dependencies: ["StrengthCore"],
            resources: [.copy("Fixtures")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
