// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Puls",
    platforms: [.macOS(.v26)],
    dependencies: [
        // Finds, checks and installs new versions.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.1"),
    ],
    targets: [
        // What is measured and what it means. No interface here.
        .target(name: "PulsCore", path: "Sources/PulsCore"),
        .executableTarget(name: "Puls", dependencies: ["PulsCore", .product(name: "Sparkle", package: "Sparkle")], path: "Sources/Puls"),
        .testTarget(name: "PulsCoreTests", dependencies: ["PulsCore"], path: "Tests/PulsCoreTests"),
        .testTarget(name: "PulsTests", dependencies: ["Puls"], path: "Tests/PulsTests"),
    ],
    swiftLanguageModes: [.v5]
)
