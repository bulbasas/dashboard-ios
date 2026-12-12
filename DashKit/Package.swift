// swift-tools-version: 5.10
import PackageDescription

// The logic that needs no iPhone: it is tested on Linux by `swift test`.
let package = Package(
    name: "DashKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "DashKit", targets: ["DashKit"])],
    targets: [
        .target(name: "DashKit"),
        .testTarget(name: "DashKitTests", dependencies: ["DashKit"]),
    ]
)
