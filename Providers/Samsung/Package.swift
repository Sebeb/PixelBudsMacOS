// swift-tools-version: 5.10
import PackageDescription

// Local development resolves the extension SDK from this repository. When the
// SDK is published as its own package, replace the dependency with
// `.package(url: "<sdk repository>", exact: "<sdk tag>")` and keep the product
// names below. The host app never depends on this package.
let package = Package(
    name: "GalaxyBudsExtension",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "GalaxyBudsExtension", targets: ["GalaxyBudsExtension"]),
        .library(name: "GalaxyBudsProtocol", targets: ["GalaxyBudsProtocol"]),
    ],
    dependencies: [
        .package(name: "PixelBudsMacOS", path: "../.."),
    ],
    targets: [
        .target(name: "GalaxyBudsProtocol"),
        .target(name: "GalaxyBudsProvider", dependencies: [
            "GalaxyBudsProtocol",
            .product(name: "ManufacturerSDK", package: "PixelBudsMacOS"),
        ]),
        .executableTarget(name: "GalaxyBudsExtension", dependencies: ["GalaxyBudsProvider"]),
        .testTarget(name: "GalaxyBudsProtocolTests", dependencies: ["GalaxyBudsProtocol"]),
        .testTarget(name: "GalaxyBudsProviderTests", dependencies: [
            "GalaxyBudsProvider",
            "GalaxyBudsExtension",
            .product(name: "ExtensionRuntime", package: "PixelBudsMacOS"),
        ]),
    ]
)
