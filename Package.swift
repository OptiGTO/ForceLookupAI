// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "ForceLookupAI",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "ForceLookupAI", targets: ["ForceLookupAI"])
    ],
    dependencies: [
        .package(url: "https://github.com/mgriebling/SwiftMath.git", exact: "1.8.0")
    ],
    targets: [
        .executableTarget(
            name: "ForceLookupAI",
            dependencies: ["SwiftMath"],
            path: "Sources/ForceLookupAI",
            linkerSettings: [
                .linkedFramework("Cocoa"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Carbon"),
                .linkedFramework("NaturalLanguage"),
                .linkedFramework("Vision"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .testTarget(
            name: "ForceLookupAITests",
            dependencies: ["ForceLookupAI"],
            path: "Tests/ForceLookupAITests"
        )
    ]
)
