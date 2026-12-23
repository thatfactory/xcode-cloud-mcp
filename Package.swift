// swift-tools-version:6.4

import PackageDescription

let strictSwiftSettings: [SwiftSetting] = [
    .treatAllWarnings(as: .error),
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("InferIsolatedConformances"),
    .enableUpcomingFeature("InternalImportsByDefault"),
    .enableUpcomingFeature("MemberImportVisibility"),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
]
let package = Package(
    name: "XcodeCloudMCP",
    platforms: [.macOS(.v26)],
    products: [.executable(name: "xcode-cloud-mcp", targets: ["XcodeCloudMCP"])],
    dependencies: [
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk.git", exact: "1.0.0"),
        .package(url: "https://github.com/apple/swift-http-types.git", from: "1.8.0"),
        .package(url: "https://github.com/thatfactory/applogger.git", from: "1.1.2"),
    ],
    targets: [
        .systemLibrary(name: "CZlib"),
        .executableTarget(
            name: "XcodeCloudMCP",
            dependencies: [
                "CZlib",
                .product(name: "MCP", package: "swift-sdk"),
                .product(name: "HTTPTypes", package: "swift-http-types"),
                .product(name: "HTTPTypesFoundation", package: "swift-http-types"),
                .product(name: "AppLogger", package: "applogger"),
            ],
            resources: [.copy("Tools.json")],
            swiftSettings: strictSwiftSettings
        ),
        .testTarget(
            name: "XcodeCloudMCPTests",
            dependencies: [
                "XcodeCloudMCP", .product(name: "MCP", package: "swift-sdk"),
                .product(name: "HTTPTypes", package: "swift-http-types"),
                .product(name: "HTTPTypesFoundation", package: "swift-http-types"),
            ], resources: [.copy("Fixtures")], swiftSettings: strictSwiftSettings),
    ],
    swiftLanguageModes: [.v6]
)
