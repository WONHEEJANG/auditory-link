// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "AuditoryLink",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "AuditoryLinkCore", targets: ["AuditoryLinkCore"]),
        .executable(name: "auditory-link-mcp", targets: ["auditory-link-mcp"]),
        .executable(name: "AuditoryLink", targets: ["AuditoryLinkApp"]),
    ],
    targets: [
        .target(
            name: "AuditoryLinkCore",
            path: "Sources/AuditoryLinkCore",
            linkerSettings: [
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreText"),
                .linkedFramework("ImageIO"),
                .linkedFramework("Network"),
                .linkedFramework("AppKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("AudioToolbox"),
            ]
        ),
        .executableTarget(
            name: "auditory-link-mcp",
            dependencies: ["AuditoryLinkCore"],
            path: "Sources/auditory-link-mcp"
        ),
        .executableTarget(
            name: "AuditoryLinkApp",
            dependencies: ["AuditoryLinkCore"],
            path: "Sources/AuditoryLinkApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
            ]
        ),
        .testTarget(
            name: "AuditoryLinkCoreTests",
            dependencies: ["AuditoryLinkCore", "auditory-link-mcp"],
            path: "Tests/AuditoryLinkCoreTests"
        ),
    ],
    swiftLanguageVersions: [.v5]
)
