// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Strength",
    platforms: [.iOS(.v18), .macOS(.v14)],
    products: [.library(name: "Strength", targets: ["Strength"])],
    dependencies: [
        .package(path: "Packages/StrengthCore"),
    ],
    targets: [
        .target(
            name: "Strength",
            dependencies: ["StrengthCore"],
            resources: [.copy("Resources")],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                // Stamp the binary with the real SDK version (iOS 27.3). Without this it is marked
                // SDK 18.0 and iOS runs it in compatibility mode (old flat tab bar, no Liquid Glass).
                .unsafeFlags(["-Xlinker", "-platform_version", "-Xlinker", "ios", "-Xlinker", "18.0", "-Xlinker", "27.3"],
                             .when(platforms: [.iOS])),
            ]
        ),
    ]
)
