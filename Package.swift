// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "mScope",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "mScope",
            path: "Sources/mScope",
            swiftSettings: [.unsafeFlags(["-swift-version", "5"])]
        )
    ]
)
