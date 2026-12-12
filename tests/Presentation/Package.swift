// swift-tools-version: 5.10
// SPDX-License-Identifier: GPL-3.0-only
import PackageDescription

// Staged by stage.py. Only an XCTest library, no product application.
let package = Package(
    name: "AuroraPresentation",
    defaultLocalization: "en",
    platforms: [.iOS("26.0")],
    products: [.library(name: "AuroraPresentation", targets: ["GestaltX"])],
    dependencies: [
        .package(path: "../NetworkHubCore"),
        .package(url: "https://github.com/weichsel/ZIPFoundation.git", exact: "0.9.21"),
    ],
    targets: [
        .target(name: "GestaltX", dependencies: [
            .product(name: "NetworkHubCore", package: "NetworkHubCore"),
            .product(name: "ZIPFoundation", package: "ZIPFoundation"),
        ], resources: [.process("Resources")]),
        .testTarget(name: "PresentationTests", dependencies: [
            "GestaltX", .product(name: "NetworkHubCore", package: "NetworkHubCore"),
            .product(name: "ZIPFoundation", package: "ZIPFoundation"),
        ]),
    ])
