// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Portas",
    platforms: [.macOS(.v15)],
    targets: [.executableTarget(name: "Portas")],
    swiftLanguageModes: [.v5]
)
