// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MenuVeil",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "MenuVeilCore", targets: ["MenuVeilCore"]),
        .executable(name: "MenuVeil", targets: ["MenuVeil"])
    ],
    targets: [
        .target(
            name: "MenuVeilCore",
            path: "Sources/MenuVeilCore"
        ),
        .executableTarget(
            name: "MenuVeil",
            dependencies: ["MenuVeilCore"],
            path: "Sources/MenuVeil"
        ),
        .testTarget(
            name: "MenuVeilTests",
            dependencies: ["MenuVeilCore"],
            path: "Tests/MenuVeilTests"
        )
    ]
)
