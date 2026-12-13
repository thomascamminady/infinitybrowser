// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CanvasCore",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "CanvasCore", targets: ["CanvasCore"]),
    ],
    targets: [
        .target(name: "CanvasCore"),
        .testTarget(name: "CanvasCoreTests", dependencies: ["CanvasCore"]),
    ]
)
