// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "AutoClicker",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "AutoClicker", targets: ["AutoClicker"]),
        .library(name: "AutoClickerCore", targets: ["AutoClickerCore"]),
    ],
    targets: [
        .target(name: "AutoClickerCore"),
        .executableTarget(
            name: "AutoClicker",
            dependencies: ["AutoClickerCore"]
        ),
        // A plain executable rather than a `.testTarget`: XCTest and swift-testing ship only
        // with full Xcode, and this package is meant to build and test with Command Line
        // Tools alone. Run it with `make test`.
        .executableTarget(
            name: "AutoClickerTests",
            dependencies: ["AutoClickerCore"]
        ),
    ]
)
