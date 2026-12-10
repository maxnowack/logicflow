// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LogicFlowCore",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "LogicFlowCore", targets: ["LogicFlowCore"])
    ],
    targets: [
        .target(
            name: "LogicFlowCore",
            path: "LogicFlow",
            exclude: [
                "Views",
                "LogicFlowApp.swift",
                "Assets.xcassets",
                "AppIcon.icon",
                "Resources",
                "Services/XPC"
            ],
            sources: [
                "Models",
                "Services",
                "Support",
                "ViewModels"
            ]
        ),
        // The Quick Look extensions' reader and renderer; they do not link the app.
        .target(
            name: "LogicFlowPreview",
            path: "LogicFlowPreview"
        ),
        .testTarget(
            name: "LogicFlowCoreTests",
            dependencies: ["LogicFlowCore", "LogicFlowPreview"],
            path: "LogicFlowCoreTests"
        )
    ]
)
