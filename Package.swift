// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Dictator",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.8", traits: [])
    ],
    targets: [
        .target(name: "LocalProtocol"),
        .target(name: "DictatorCore", dependencies: ["LocalProtocol"]),
        .executableTarget(name: "Dictator", dependencies: ["DictatorCore"], path: "Sources/Dictator"),
        .executableTarget(name: "DictatorASR", dependencies: ["LocalProtocol", .product(name: "FluidAudio", package: "FluidAudio")]),
        .executableTarget(name: "DictatorBench", dependencies: ["DictatorCore"]),
        .testTarget(name: "DictatorCoreTests", dependencies: ["DictatorCore"]),
        .testTarget(name: "DictatorTests", dependencies: ["Dictator", "DictatorCore"])
    ],
    swiftLanguageModes: [.v5]
)
