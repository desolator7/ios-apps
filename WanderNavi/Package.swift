// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "WanderCore",
    platforms: [.macOS(.v13), .iOS(.v17)],
    targets: [
        .target(name: "WanderCore", path: "App",
                exclude: ["UI", "Recording/Recorder.swift", "Offline/OfflineStore.swift",
                          "Server/WanderServer.swift", "Server/ServerSettings.swift"]),
        .testTarget(name: "WanderCoreTests", dependencies: ["WanderCore"], path: "Tests")
    ]
)
