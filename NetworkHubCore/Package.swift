// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "NetworkHubCore",
    platforms: [.iOS("26.0")],
    products: [.library(name: "NetworkHubCore", targets: ["NetworkHubCore"])],
    dependencies: [.package(url: "https://github.com/jpsim/Yams.git", exact: "6.2.2")],
    targets: [
        .target(name: "NetworkHubCore", dependencies: [.product(name: "Yams", package: "Yams")]),
        .testTarget(name: "NetworkHubCoreTests", dependencies: ["NetworkHubCore"])
    ]
)
