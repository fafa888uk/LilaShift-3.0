// swift-tools-version: 5.9
// SPDX-License-Identifier: GPL-3.0-only
import PackageDescription

let package = Package(
    name: "SigningEngine",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [.library(name: "SigningEngine", targets: ["SigningEngine"])],
    targets: [
        .binaryTarget(name: "OpenSSL",
                      url: "https://github.com/krzyzanowskim/OpenSSL/releases/download/3.6.5000/OpenSSL.xcframework.zip",
                      checksum: "f50188506490c643715489217d32e458d06cee5579399ff616f0ce2038169fea"),
        .target(name: "ZSignBridge", dependencies: ["OpenSSL"],
                cxxSettings: [.headerSearchPath("upstream"), .headerSearchPath("upstream/common")],
                linkerSettings: [.linkedFramework("Foundation"), .linkedFramework("OpenSSL")]),
        .target(name: "SigningEngine", dependencies: ["ZSignBridge"]),
        .testTarget(name: "SigningEngineTests", dependencies: ["SigningEngine"])
    ],
    cxxLanguageStandard: .cxx17
)
