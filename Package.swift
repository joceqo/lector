// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Lector",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Lector",
            path: "Sources/Lector",
            linkerSettings: [
                .linkedFramework("ApplicationServices"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("Vision"),
            ]
        ),
    ]
)
