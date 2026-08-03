// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ToutEstLa",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "ToutEstLa",
            path: "Sources/ToutEstLa"
        )
    ]
)
