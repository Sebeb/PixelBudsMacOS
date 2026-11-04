// swift-tools-version: 5.10
import Foundation
import PackageDescription

// Run Scripts/bootstrap-libmdr.sh first: it stages the pinned libmdr headers and
// universal static libraries here. Nothing under .vendor is committed.
let stage = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent(".vendor/stage").path

// Local development resolves the extension SDK from this repository. When the SDK is
// published, replace it with `.package(url: "<sdk repository>", exact: "<sdk tag>")`.
let package = Package(
    name: "SonyHeadphonesExtension",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "SonyHeadphonesExtension", targets: ["SonyHeadphonesExtension"]),
    ],
    dependencies: [
        .package(name: "PixelBudsMacOS", path: "../.."),
    ],
    targets: [
        .target(
            name: "CMDR",
            cSettings: [.unsafeFlags(["-I", stage + "/include"])],
            linkerSettings: [
                .unsafeFlags(["-L", stage + "/lib"]),
                .linkedLibrary("mdr"), .linkedLibrary("fmt"), .linkedLibrary("c++"),
            ]
        ),
        .target(
            name: "SonyProvider",
            dependencies: ["CMDR", .product(name: "ManufacturerSDK", package: "PixelBudsMacOS")],
            swiftSettings: [.unsafeFlags(["-Xcc", "-I", "-Xcc", stage + "/include"])]
        ),
        .executableTarget(name: "SonyHeadphonesExtension", dependencies: ["SonyProvider"],
                          swiftSettings: [.unsafeFlags(["-Xcc", "-I", "-Xcc", stage + "/include"])]),
        .testTarget(
            name: "SonyProviderTests",
            dependencies: ["SonyProvider", "SonyHeadphonesExtension",
                           .product(name: "ExtensionRuntime", package: "PixelBudsMacOS")],
            swiftSettings: [.unsafeFlags(["-Xcc", "-I", "-Xcc", stage + "/include"])]
        ),
    ]
)
