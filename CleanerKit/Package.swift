// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CleanerKit",
    defaultLocalization: "tr",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "CleanerKit", targets: ["CleanerKit"]),
        .executable(name: "SoapidoApp", targets: ["SoapidoApp"]),
        .executable(name: "SoapidoHelper", targets: ["SoapidoHelper"])
    ],
    // Pinned exactly: the framework ships inside the app and its tools sign the update feed.
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.0")
    ],
    targets: [
        .target(name: "CleanerKit", dependencies: ["SoapidoHelperInterface"], resources: [.process("Resources")]),
        .target(name: "SoapidoHelperInterface"),
        // Runs as root, so it shares no code with the app.
        .executableTarget(name: "SoapidoHelper", dependencies: ["SoapidoHelperInterface"]),
        .executableTarget(
            name: "SoapidoApp",
            dependencies: ["CleanerKit", .product(name: "Sparkle", package: "Sparkle")],
            resources: [.process("Resources")]
        ),
        .testTarget(name: "CleanerKitTests", dependencies: ["CleanerKit"]),
        .testTarget(
            name: "SoapidoAppTests",
            dependencies: ["SoapidoApp", .product(name: "Sparkle", package: "Sparkle")]
        )
    ]
)
