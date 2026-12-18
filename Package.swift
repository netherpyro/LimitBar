// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "LimitBar",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "LimitBar", targets: ["LimitBar"])
    ],
    targets: [
        .executableTarget(
            name: "LimitBar",
            path: "Sources/LimitBar"
        ),
        .testTarget(
            name: "LimitBarTests",
            dependencies: ["LimitBar"],
            path: "Tests/LimitBarTests"
        )
    ],
    swiftLanguageModes: [.v5]
)
