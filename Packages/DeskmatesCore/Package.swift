// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DeskmatesCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "DeskmatesCore", targets: ["DeskmatesCore"]),
    ],
    targets: [
        .target(name: "DeskmatesCore"),
        .testTarget(name: "DeskmatesCoreTests", dependencies: ["DeskmatesCore"]),
    ]
)
