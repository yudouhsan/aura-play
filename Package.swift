// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AuraPlay",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "AuraPlay", targets: ["AuraPlay"])
    ],
    targets: [
        .executableTarget(
            name: "AuraPlay",
            path: "Sources/AuraPlay",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("WebKit"),
                .linkedFramework("MediaPlayer"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("Carbon")
            ]
        )
    ]
)
