// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "RailroamKit",
    platforms: [.macOS(.v26), .iOS(.v26)],
    products: [
        .library(name: "RailroamUI", targets: ["RailroamUI", "RailroamCore"]),
        .library(name: "PhonePort", targets: ["PhonePort"]),
    ],
    targets: [
        .target(name: "RailroamCore"),
        .target(name: "RailroamUI", dependencies: ["RailroamCore"], resources: [.copy("Trains")]),
        .target(name: "PhonePort"),
        .testTarget(name: "RailroamCoreTests", dependencies: ["RailroamCore", "PhonePort"]),
    ]
)
