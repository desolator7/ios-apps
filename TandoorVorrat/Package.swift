// swift-tools-version: 5.9
import PackageDescription

let package = Package(name: "VorratCore", platforms: [.macOS(.v13), .iOS(.v17)], targets: [
    .target(name: "VorratCore", path: "Core"),
    .testTarget(name: "VorratTests", dependencies: ["VorratCore"], path: "Tests")
])
