// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "QuickDrawCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "QuickDrawCore", targets: ["QuickDrawCore"])],
    targets: [
        .target(name: "QuickDrawCore"),
        .testTarget(name: "QuickDrawCoreTests", dependencies: ["QuickDrawCore"]),
    ],
    swiftLanguageModes: [.v5]
)
