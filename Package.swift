// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "PixelBudsMacOS",
    defaultLocalization: "en",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "HeadphoneCore", targets: ["HeadphoneCore"]),
        .library(name: "ExtensionProtocol", targets: ["ExtensionProtocol"]),
        .library(name: "ExtensionRuntime", targets: ["ExtensionRuntime"]),
        .library(name: "ManufacturerSDK", targets: ["ManufacturerSDK"]),
        .library(name: "Maestro", targets: ["Maestro"]),
        .library(name: "MaestroIOBluetooth", targets: ["MaestroIOBluetooth"]),
        .executable(name: "GoogleExtension", targets: ["GoogleExtension"]),
        .executable(name: "BudsSpike", targets: ["BudsSpike"]),
        .executable(name: "BudsRead", targets: ["BudsRead"]),
        .executable(name: "PixelBudsBar", targets: ["PixelBudsBar"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-protobuf.git", from: "1.28.0"),
        .package(url: "https://github.com/sindresorhus/KeyboardShortcuts.git", from: "2.2.0"),
        .package(url: "https://github.com/sparkle-project/Sparkle.git", from: "2.6.0"),
    ],
    targets: [
        .target(name: "BluetoothIO", dependencies: ["ExtensionProtocol"], linkerSettings: [.linkedFramework("IOBluetooth")]),
        .target(name: "GoogleProvider", dependencies: ["Maestro", "ManufacturerSDK"], exclude: ["Resources"]),
        .executableTarget(name: "GoogleExtension", dependencies: ["GoogleProvider"]),
        .testTarget(name: "GoogleProviderTests", dependencies: ["GoogleProvider", "ExtensionRuntime", "GoogleExtension"]),
        .testTarget(name: "BluetoothIOTests", dependencies: ["BluetoothIO"]),
        .target(name: "HeadphoneCore"),
        .target(name: "ExtensionProtocol", dependencies: ["HeadphoneCore"]),
        .target(name: "ExtensionRuntime", dependencies: ["ExtensionProtocol"]),
        .target(name: "ManufacturerSDK", dependencies: ["ExtensionProtocol"]),
        .executableTarget(name: "ExtensionFixture", dependencies: ["ManufacturerSDK"]),
        .testTarget(name: "ExtensionFoundationTests", dependencies: ["ExtensionRuntime", "ManufacturerSDK", "ExtensionFixture"]),
        .target(
            name: "Maestro",
            dependencies: [
                .product(name: "SwiftProtobuf", package: "swift-protobuf"),
            ],
            path: "Sources/Maestro",
            // The SwiftProtobufPlugin reads this JSON via its own file walk
            // (and errors out if we exclude it), but SwiftPM still warns
            // "unhandled file" unless we declare it. Copying it as a resource
            // satisfies SwiftPM at the cost of a stray JSON inside the bundle.
            resources: [
                .copy("Protos/swift-protobuf-config.json"),
            ],
            plugins: [
                .plugin(name: "SwiftProtobufPlugin", package: "swift-protobuf"),
            ]
        ),
        .target(
            name: "MaestroIOBluetooth",
            dependencies: ["Maestro", "BluetoothIO"],
            path: "Sources/MaestroIOBluetooth",
            linkerSettings: [
                .linkedFramework("IOBluetooth"),
            ]
        ),
        .testTarget(
            name: "MaestroTests",
            dependencies: ["Maestro"],
            path: "Tests/MaestroTests"
        ),
        .testTarget(
            name: "PixelBudsBarTests",
            dependencies: ["PixelBudsBar", "GoogleProvider", "ExtensionFixture"],
            path: "Tests/PixelBudsBarTests"
        ),
        .executableTarget(
            name: "BudsSpike",
            path: "Sources/BudsSpike",
            linkerSettings: [
                .linkedFramework("IOBluetooth"),
                .linkedFramework("Foundation"),
            ]
        ),
        .executableTarget(
            name: "BudsRead",
            dependencies: ["MaestroIOBluetooth"],
            path: "Sources/BudsRead"
        ),
        .executableTarget(
            name: "PixelBudsBar",
            dependencies: [
                "BluetoothIO", "ExtensionRuntime", "HeadphoneCore",
                .product(name: "KeyboardShortcuts", package: "KeyboardShortcuts"),
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            path: "Sources/PixelBudsBar",
            resources: [
                .process("Resources"),
            ],
            linkerSettings: [
                .linkedFramework("CoreAudio"),
            ]
        ),
    ]
)
