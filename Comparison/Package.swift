// swift-tools-version: 6.2
import PackageDescription
let package = Package(
    name: "KitBench",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(url: "https://github.com/argmaxinc/argmax-oss-swift.git", exact: "1.2.0")
    ],
    targets: [
        .executableTarget(name: "KitBench", dependencies: [
            .product(name: "WhisperKit", package: "argmax-oss-swift")
        ])
    ],
    swiftLanguageModes: [.v5]
)
