// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "SwiftKeyCore",
    platforms: [
        .macOS(.v15),
    ],
    products: [
        .library(name: "SwiftKeyLauncher", targets: ["SwiftKeyLauncher"]),
        .library(name: "SwiftKeyCore", targets: ["SwiftKeyCore"]),
        .library(name: "SwiftKeyRuntime", targets: ["SwiftKeyRuntime"]),
        .executable(name: "swiftkey-micro", targets: ["swiftkey-micro"]),
    ],
    dependencies: [
        .package(path: "Vendor/BobukKit"),
        .package(url: "https://github.com/jpsim/Yams.git", exact: "5.1.3"),
    ],
    targets: [
        .target(name: "SwiftKeyLauncher", dependencies: [
            "SwiftKeyCore", "SwiftKeyRuntime",
            .product(name: "BobukCore", package: "BobukKit"),
            .product(name: "BobukSystem", package: "BobukKit"),
        ], swiftSettings: [.swiftLanguageMode(.v5)]),

        // Pure logic: keys, leader state machine, launcha search, calculator, approvals, micro-apps. No AppKit.
        .target(
            name: "SwiftKeyCore",
            dependencies: [.product(name: "BobukCore", package: "BobukKit")],
            swiftSettings: [.swiftLanguageMode(.v5)]),
        // Runs micro-apps: child processes, HTTP, keychain. Shared by the app and the console tool.
        .target(
            name: "SwiftKeyRuntime",
            dependencies: ["SwiftKeyCore", "Yams", .product(name: "BobukCore", package: "BobukKit")],
            swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(
            name: "swiftkey-micro",
            dependencies: ["SwiftKeyRuntime"],
            swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(
            name: "SwiftKeyLauncherTests",
            dependencies: ["SwiftKeyCore", "SwiftKeyRuntime", "SwiftKeyLauncher"],
            swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(
            name: "SwiftKeyCoreTests",
            dependencies: ["SwiftKeyCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(
            name: "SwiftKeyRuntimeTests",
            dependencies: ["SwiftKeyCore", "SwiftKeyRuntime"],
            swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
