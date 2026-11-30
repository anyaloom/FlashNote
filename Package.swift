// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FlashNote",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "FlashNote", targets: ["FlashNote"])
    ],
    targets: [
        .executableTarget(
            name: "FlashNote",
            path: "Sources/FlashNote",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon"),
                .linkedFramework("CryptoKit"),
                .linkedFramework("Security"),
                .linkedFramework("LocalAuthentication")
            ]
        )
    ]
)
