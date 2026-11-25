// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Gobble",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Gobble", path: "Sources/Gobble")
    ]
)
