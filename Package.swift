// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "PatchDisplay",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "CGVirtualDisplayPrivate", path: "Sources/CGVirtualDisplayPrivate"),
        .executableTarget(
            name: "PatchDisplay",
            dependencies: ["CGVirtualDisplayPrivate"],
            path: "Sources/PatchDisplay",
            linkerSettings: [
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("ServiceManagement"),
            ]
        ),
    ]
)
