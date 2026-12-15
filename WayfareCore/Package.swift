// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "WayfareCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "WayfareCore", targets: ["WayfareCore"]),
    ],
    targets: [
        .target(name: "WayfareCore"),
        .testTarget(name: "WayfareCoreTests", dependencies: ["WayfareCore"]),
    ],
    swiftLanguageModes: [.v6]
)
