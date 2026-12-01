// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "AntigravityCore",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "AntigravityCore", targets: ["AntigravityCore"])
    ],
    targets: [
        .target(name: "AntigravityCore", path: "Sources/AntigravityCore"),
        .testTarget(
            name: "AntigravityCoreTests",
            dependencies: ["AntigravityCore"],
            path: "Tests/AntigravityCoreTests"
        )
    ]
)
