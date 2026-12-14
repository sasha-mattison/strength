// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Spike",
    platforms: [.iOS(.v18), .macOS(.v14)],
    products: [.library(name: "Spike", targets: ["Spike"])],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.0.0"),
    ],
    targets: [
        .target(name: "Spike", dependencies: [.product(name: "GRDB", package: "GRDB.swift")]),
    ]
)
