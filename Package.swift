// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "MyClipCore",
    platforms: [.macOS(.v13)],
    products: [.library(name: "MyClipCore", targets: ["MyClipCore"]), .executable(name: "myclip-mcp", targets: ["MyClipMCP"])],
    targets: [
        .target(
            name: "MyClipPrompts",
            path: "Prompts",
            resources: [.copy("generation"), .copy("handoff"), .copy("recall"), .copy("shared")]
        ),
        .target(name: "MyClipCore", dependencies: ["MyClipPrompts"], path: "MyClip/Core", resources: [.copy("Resources")]),
        .executableTarget(name: "MyClipMCP", dependencies: ["MyClipCore"], path: "Sources/MyClipMCP"),
        .testTarget(name: "MyClipCoreTests", dependencies: ["MyClipCore"], path: "Tests/MyClipCoreTests", resources: [.copy("Fixtures")])
    ]
)
