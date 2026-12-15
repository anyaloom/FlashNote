// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FlashNote",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "FlashNote", targets: ["FlashNote"]),
        .executable(name: "FlashNoteCLI", targets: ["FlashNoteCLI"])
    ],
    targets: [
        .target(
            name: "FlashNoteCore",
            path: "Sources/FlashNoteCore"
        ),
        .executableTarget(
            name: "FlashNote",
            dependencies: ["FlashNoteCore"],
            path: "Sources/FlashNote",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon"),
                .linkedFramework("CryptoKit"),
                .linkedFramework("Security"),
                .linkedFramework("LocalAuthentication")
            ]
        ),
        .executableTarget(
            name: "FlashNoteCLI",
            dependencies: ["FlashNoteCore"],
            path: "Sources/FlashNoteCLI"
        ),
        .testTarget(
            name: "FlashNoteCoreTests",
            dependencies: ["FlashNoteCore"],
            path: "Tests/FlashNoteCoreTests"
        )
    ]
)
