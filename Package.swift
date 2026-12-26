// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CreditBar",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "CreditBarCore",
            targets: ["CreditBarCore"]
        )
    ],
    targets: [
        .target(
            name: "CreditBarCore",
            path: "Sources/CreditBarCore",
            resources: [
                .process("Resources")
            ]
        ),
        .testTarget(
            name: "CreditBarCoreTests",
            dependencies: ["CreditBarCore"],
            path: "Tests/CreditBarCoreTests"
        )
    ]
)
