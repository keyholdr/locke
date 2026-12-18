// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Locke",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "LockeCore", targets: ["LockeCore"]),
        .library(name: "LockeRuntime", targets: ["LockeRuntime"]),
        .executable(name: "Locke", targets: ["Locke"])
    ],
    targets: [
        .target(name: "LockeCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        .target(name: "LockeRuntime", dependencies: ["LockeCore"], resources: [.copy("Models.json")]),
        .executableTarget(name: "Locke", dependencies: ["LockeCore", "LockeRuntime"]),
        .testTarget(name: "LockeCoreTests", dependencies: ["LockeCore"]),
        .testTarget(name: "LockeRuntimeTests", dependencies: ["LockeRuntime", "LockeCore"])
    ]
)
