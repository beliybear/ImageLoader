// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ImageLoader",
    platforms: [
        .iOS(.v15),
        .macOS(.v12)
    ],
    products: [
        .library(name: "ImageLoader", targets: ["ImageLoader"])
    ],
    targets: [
        .target(name: "ImageLoader", path: "Sources")
    ]
)
