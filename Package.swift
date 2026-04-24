// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SoniqBridge",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "SoniqBridge",
            path: "Sources/SoniqBridge",
            exclude: ["SupportingFiles"],
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency")
            ]
        )
    ]
)
