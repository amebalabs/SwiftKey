// swift-tools-version: 6.2
import PackageDescription

// Every module uses Swift 5 language mode, like the apps that vendor this package.
let v5: [SwiftSetting] = [.swiftLanguageMode(.v5)]

let package = Package(
    name: "BobukKit",
    platforms: [.macOS(.v14)],
    products: [
        // Foundation only: safe for command-line companions and *Core targets without AppKit.
        .library(name: "BobukCore", targets: ["BobukCore"]),
        // AppKit, Carbon, Security and ServiceManagement services.
        .library(name: "BobukSystem", targets: ["BobukSystem"]),
    ],
    targets: [
        .target(name: "BobukCore", swiftSettings: v5),
        .target(name: "BobukSystem", dependencies: ["BobukCore"], swiftSettings: v5),
    ]
)
