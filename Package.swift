// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "EdgeNotes",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "EdgeNotes", path: "Sources"),
        .testTarget(name: "EdgeNotesTests", dependencies: ["EdgeNotes"], path: "Tests"),
    ]
)
