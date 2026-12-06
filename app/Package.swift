// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "FreeVeloApp",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        // For the iPhone recorder in iOS/.
        .library(name: "VeloCore", targets: ["VeloCore"]),
        // For the iPad app in iOS/.
        .library(name: "FreeVeloUI", targets: ["FreeVeloUI"]),
    ],
    targets: [
        // Platform-independent logic: workouts, FIT import, FTMS protocol, ride physics.
        .target(name: "VeloCore"),
        // The SwiftUI views, the app model and the CoreBluetooth connections, shared by the apps.
        .target(name: "FreeVeloUI", dependencies: ["VeloCore"]),
        // The Mac app: only starts `FreeVeloMacApp`.
        .executableTarget(name: "FreeVeloApp", dependencies: ["FreeVeloUI"]),
        .testTarget(name: "VeloCoreTests", dependencies: ["VeloCore"]),
    ]
)
