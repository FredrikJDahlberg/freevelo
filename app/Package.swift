// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "FreeVeloApp",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        // For the iPhone recorder in iOS/.
        .library(name: "VeloCore", targets: ["VeloCore"]),
    ],
    targets: [
        // Platform-independent logic: workouts, FIT import, FTMS protocol, ride physics.
        .target(name: "VeloCore"),
        // The SwiftUI Mac app and the CoreBluetooth connection.
        .executableTarget(name: "FreeVeloApp", dependencies: ["VeloCore"]),
        .testTarget(name: "VeloCoreTests", dependencies: ["VeloCore"]),
    ]
)
