// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RepublicCore",
    platforms: [.macOS(.v13)],
    products: [.library(name: "RepublicCore", targets: ["RepublicCore"])],
    targets: [
        .target(name: "RepublicCore")
    ]
)
