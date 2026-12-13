// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "MenuBarPlayer",
    platforms: [
        .macOS(.v26),
    ],
    products: [
        .executable(name: "MenuBarPlayer", targets: ["MenuBarPlayer"]),
    ],
    targets: [
        .executableTarget(
            name: "MenuBarPlayer",
            path: "MenuBarPlayer",
            exclude: ["Info.plist"],
            swiftSettings: []
        ),
        .testTarget(
            name: "MenuBarPlayerTests",
            dependencies: ["MenuBarPlayer"],
            path: "MenuBarPlayerTests"
        ),
    ],
    swiftLanguageModes: [.v5]
)
