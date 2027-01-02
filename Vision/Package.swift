// swift-tools-version: 5.10
import PackageDescription
let package = Package(
    name: "DotmailHistory",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "History", path: "Sources/History"),
        .testTarget(name: "HistoryTests", dependencies: ["History"], path: "Tests")
    ]
)
