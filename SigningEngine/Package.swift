// swift-tools-version: 5.9
// SPDX-License-Identifier: GPL-3.0-only
import PackageDescription

let package = Package(
    name: "SigningEngine",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [.library(name: "SigningEngine", targets: ["SigningEngine"])],
    dependencies: [
        .package(url: "https://github.com/krzyzanowskim/OpenSSL.git",
                 revision: "0a6149bff4fb00921ce0ec1811f726b166638095")
    ],
    targets: [
        .target(name: "ZSignBridge", dependencies: [.product(name: "OpenSSL", package: "OpenSSL")],
                cxxSettings: [.headerSearchPath("upstream"), .headerSearchPath("upstream/common")],
                linkerSettings: [.linkedFramework("Foundation"), .linkedFramework("OpenSSL")]),
        .target(name: "SigningEngine", dependencies: ["ZSignBridge"]),
        .testTarget(name: "SigningEngineTests", dependencies: ["SigningEngine"])
    ],
    cxxLanguageStandard: .cxx17
)
