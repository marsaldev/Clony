// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Clony",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "Clony", targets: ["Clony"]),
        .executable(name: "clony-cli", targets: ["clony-cli"]),
    ],
    targets: [
        .target(name: "ClonyCore"),
        .executableTarget(name: "Clony", dependencies: ["ClonyCore"]),
        .executableTarget(name: "clony-cli", dependencies: ["ClonyCore"]),
    ],
    swiftLanguageModes: [.v5]
)
