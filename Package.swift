// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "HindiOverlay",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "HindiOverlay", targets: ["HindiOverlay"])],
    targets: [.executableTarget(name: "HindiOverlay")]
)
