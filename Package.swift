// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "LumaDial",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .library(name: "LumaDialDDC", targets: ["LumaDialDDC"]),
        .library(name: "LumaDialDisplay", targets: ["LumaDialDisplay"]),
        .executable(name: "LumaDial", targets: ["LumaDialApp"]),
        .executable(name: "lumadial-cli", targets: ["LumaDialCLI"])
    ],
    targets: [
        .target(
            name: "LumaDialDDC",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("CoreGraphics")
            ]
        ),
        .target(
            name: "LumaDialDisplay",
            dependencies: ["LumaDialDDC"],
            linkerSettings: [
                .linkedFramework("CoreGraphics"),
                .linkedFramework("AppKit"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("ApplicationServices")
            ]
        ),
        .executableTarget(
            name: "LumaDialApp",
            dependencies: ["LumaDialDDC", "LumaDialDisplay"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI")
            ]
        ),
        .executableTarget(
            name: "LumaDialCLI",
            dependencies: ["LumaDialDDC", "LumaDialDisplay"]
        ),
        .testTarget(
            name: "LumaDialTests",
            dependencies: ["LumaDialDDC", "LumaDialDisplay", "LumaDialCLI"]
        )
    ]
)
