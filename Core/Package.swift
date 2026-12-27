// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "CairnCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "CairnCore", targets: ["CairnCore"])],
    targets: [
        .target(name: "CairnCore"),
        // Draws map tiles to an HTML page, so the map can be checked on any computer.
        .executableTarget(name: "preview", dependencies: ["CairnCore"]),
        .testTarget(name: "CairnCoreTests", dependencies: ["CairnCore"]),
    ]
)
