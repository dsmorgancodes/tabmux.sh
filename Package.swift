// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "tabmux",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "tabmux", targets: ["tabmux"]),
        .executable(name: "TabmuxApp", targets: ["TabmuxApp"]),
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.11.1"),
    ],
    targets: [
        .target(name: "TabmuxCore"),
        .executableTarget(name: "tabmux", dependencies: ["TabmuxCore"]),
        .executableTarget(
            name: "TabmuxApp",
            dependencies: ["TabmuxCore", .product(name: "Sparkle", package: "Sparkle")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(name: "TabmuxCoreTests", dependencies: ["TabmuxCore"]),
    ]
)
