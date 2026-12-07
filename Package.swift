// swift-tools-version: 6.2
import Foundation
import PackageDescription

// Command Line Tools only: with Swift Build, a test file that imports Foundation or AppKit next to
// Testing loses the swift-testing macro plugin ("plugin for module 'TestingMacros' not found").
// Adding the plugin directory explicitly fixes it. Every test target must use `testSwiftSettings`.
let testingPluginPath = "/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing"
let testSwiftSettings: [SwiftSetting] = FileManager.default.fileExists(atPath: testingPluginPath)
    ? [.unsafeFlags(["-plugin-path", testingPluginPath])]
    : []

let package = Package(
    name: "Ablage",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "Ablage", targets: ["Ablage"]),
        .library(name: "AblageCore", targets: ["AblageCore"]),
        .library(name: "AblageUI", targets: ["AblageUI"]),
    ],
    targets: [
        .target(
            name: "AblageCore",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .target(
            name: "AblageUI",
            dependencies: ["AblageCore"]
        ),
        .executableTarget(
            name: "Ablage",
            dependencies: ["AblageCore", "AblageUI"]
        ),
        .testTarget(
            name: "AblageCoreTests",
            dependencies: ["AblageCore"],
            swiftSettings: testSwiftSettings
        ),
        .testTarget(
            name: "AblageUITests",
            dependencies: ["AblageCore", "AblageUI"],
            swiftSettings: testSwiftSettings
        ),
    ],
    swiftLanguageModes: [.v6]
)
