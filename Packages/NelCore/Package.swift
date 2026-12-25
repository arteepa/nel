// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NelCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "NelCore", targets: ["NelCore"])],
    targets: [
        .target(name: "NelCore", resources: [.process("Resources")]),
        .testTarget(name: "NelCoreTests", dependencies: ["NelCore"]),
        .testTarget(name: "FilterTests", dependencies: ["NelCore"], resources: [.copy("Fixtures")]),
    ],
    swiftLanguageModes: [.v5]
)
