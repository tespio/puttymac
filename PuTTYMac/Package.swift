// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PuTTYMac",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "PuTTYMacCore", targets: ["PuTTYMacCore"]),
        .executable(name: "PuTTYMac", targets: ["PuTTYMac"]),
        .executable(name: "puttymac-cli", targets: ["PuTTYMacCLI"])
    ],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", from: "1.99.4")
    ],
    targets: [
        .target(
            name: "PuTTYMacCore"
        ),
        .executableTarget(
            name: "PuTTYMacCLI",
            dependencies: ["PuTTYMacCore"]
        ),
        .executableTarget(
            name: "PuTTYMac",
            dependencies: [
                "PuTTYMacCore",
                .product(name: "SwiftTerm", package: "SwiftTerm")
            ],
            resources: [
                .copy("Resources/puttygen"),
                .copy("Resources/PUTTY-LICENCE"),
                .copy("Resources/AppIcon.icns"),
                .copy("Resources/Fonts")
            ]
        ),
        .testTarget(
            name: "PuTTYMacCoreTests",
            dependencies: ["PuTTYMacCore"]
        )
    ]
)
