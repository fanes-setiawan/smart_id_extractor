// swift-tools-version: 5.9
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "smart_id_extractor",
    platforms: [
        .iOS("15.5")
    ],
    products: [
        .library(name: "smart-id-extractor", targets: ["smart_id_extractor"])
    ],
    dependencies: [],
    targets: [
        .target(
            name: "smart_id_extractor",
            dependencies: [],
            resources: []
        )
    ]
)
