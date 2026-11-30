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
    targets: [
        .executableTarget(
            name: "ForceLookupAI",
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
