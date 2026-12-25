// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SieveCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "SieveCore", targets: ["SieveCore"])],
    targets: [
        .target(name: "SieveCore", resources: [.process("Resources")]),
        .testTarget(name: "SieveCoreTests", dependencies: ["SieveCore"]),
        .testTarget(name: "FilterTests", dependencies: ["SieveCore"], resources: [.copy("Fixtures")]),
    ],
    swiftLanguageModes: [.v5]
)
