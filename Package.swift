// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "DevDock",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "DevDock", targets: ["DevDock"])],
    dependencies: [.package(url: "https://github.com/sparkle-project/Sparkle.git", exact: "2.11.0")],
    targets: [
        .executableTarget(name: "DevDock", dependencies: ["Sparkle"])
    ]
)
