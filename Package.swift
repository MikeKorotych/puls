// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Puls",
    platforms: [.macOS(.v26)],
    targets: [
        // What is measured and what it means. No interface here.
        .target(name: "PulsCore", path: "Sources/PulsCore"),
        .executableTarget(name: "Puls", dependencies: ["PulsCore"], path: "Sources/Puls"),
        .testTarget(name: "PulsCoreTests", dependencies: ["PulsCore"], path: "Tests/PulsCoreTests"),
    ],
    swiftLanguageModes: [.v5]
)
