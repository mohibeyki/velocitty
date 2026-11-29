// swift-tools-version: 6.0
import PackageDescription

// Private configuration model and tests used by the AppKit application.
let package = Package(
    name: "VelocittyConfiguration",
    platforms: [.macOS(.v13)],
    products: [.library(name: "VelocittyConfiguration", targets: ["VelocittyConfiguration"])],
    dependencies: [.package(url: "https://github.com/dduan/TOMLDecoder.git", exact: "0.4.5")],
    targets: [
        .target(name: "VelocittyConfiguration", dependencies: ["TOMLDecoder"], path: "Configuration", resources: [.process("Themes")]),
        .testTarget(name: "VelocittyConfigurationTests", dependencies: ["VelocittyConfiguration"], path: "Tests"),
        // The settings window's SwiftUI views and model. The application compiles these same files into its own
        // module; this target exists so they can be unit-tested and rendered offscreen without launching the app.
        .target(name: "VelocittySettingsUI", dependencies: ["VelocittyConfiguration"], path: "Velocitty/Settings",
                swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "VelocittySettingsUITests", dependencies: ["VelocittySettingsUI", "VelocittyConfiguration"], path: "SettingsUITests",
                    swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
