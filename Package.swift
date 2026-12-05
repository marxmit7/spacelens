// swift-tools-version:5.7
import PackageDescription

let package = Package(
    name: "SpaceLens",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "SpaceLens", targets: ["SpaceLens"])
    ],
    targets: [
        .executableTarget(
            name: "SpaceLens",
            path: "Sources/SpaceLens"
        )
    ]
)
