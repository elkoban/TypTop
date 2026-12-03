// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "TypTop",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-markdown.git", from: "0.5.0"),
    ],
    targets: [
        // Platform-independent Markdown logic (parsing into styled spans). No AppKit here.
        .target(
            name: "TypTopCore",
            dependencies: [.product(name: "Markdown", package: "swift-markdown")],
            path: "Sources/TypTopCore"
        ),
        .executableTarget(
            name: "TypTop",
            dependencies: ["TypTopCore"],
            path: "Sources/TypTop"
        ),
        .testTarget(
            name: "TypTopCoreTests",
            dependencies: ["TypTopCore"],
            path: "Tests/TypTopCoreTests"
        ),
        // Drives the real AppKit editor (text view + layout) headlessly.
        .testTarget(
            name: "TypTopTests",
            dependencies: ["TypTop"],
            path: "Tests/TypTopTests",
            exclude: ["Fixtures"] // test documents, read from disk by path
        ),
    ]
)
