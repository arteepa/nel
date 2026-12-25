// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NelCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "NelCore", targets: ["NelCore"])],
    targets: [
        .target(name: "NelCore", resources: [.process("Resources")]),
        // Maintainer's tool, macOS only. Not part of the library product, so the app never builds it.
        .executableTarget(name: "nel-filters", dependencies: ["NelCore"]),
        .testTarget(name: "NelCoreTests", dependencies: ["NelCore"]),
        .testTarget(name: "NelFiltersTests", dependencies: ["nel-filters", "NelCore"]),
        .testTarget(name: "FilterTests", dependencies: ["NelCore"], resources: [.copy("Fixtures")]),
    ],
    swiftLanguageModes: [.v5]
)
