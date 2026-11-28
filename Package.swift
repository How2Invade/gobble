// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Gobble",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0"),
    ],
    targets: [
        .executableTarget(name: "Gobble", dependencies: ["Sparkle"], path: "Sources/Gobble")
    ]
)
