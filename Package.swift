// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Wingmirror",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Wingmirror", targets: ["Wingmirror"]),
        .library(name: "WingmirrorBus", targets: ["WingmirrorBus"]),
        .library(name: "WingmirrorHooks", targets: ["WingmirrorHooks"]),
    ],
    targets: [
        .executableTarget(name: "Wingmirror", dependencies: ["WingmirrorBus", "WingmirrorHooks", "WingmirrorPanel", "WingmirrorTouch", "WingmirrorDisplay", "WingmirrorTerminal", "WingmirrorDiagnostics", "WingmirrorShopify"]),
        .target(name: "WingmirrorTouch"),
        .target(name: "WingmirrorDisplay", dependencies: ["WingmirrorBus"]),
        .target(name: "WingmirrorWidgets"),
        .target(name: "WingmirrorPanel", dependencies: ["WingmirrorWidgets"], resources: [.copy("Resources")]),
        .target(name: "WingmirrorBus", dependencies: ["WingmirrorWidgets"]),
        .target(name: "WingmirrorHooks", resources: [.copy("Resources")]),
        .target(name: "WingmirrorTerminal"),
        .target(name: "WingmirrorDiagnostics"),
        .target(name: "WingmirrorShopify"),
        // Shared with the installer script's standalone helper. Never linked into the app.
        .target(name: "WingmirrorInstall", path: "tools/install", exclude: ["main.swift"]),
        .testTarget(name: "WingmirrorBusTests", dependencies: ["WingmirrorBus"]),
        .testTarget(name: "WingmirrorHooksTests", dependencies: ["WingmirrorHooks", "WingmirrorBus"]),
        .testTarget(name: "WingmirrorPanelTests", dependencies: ["WingmirrorPanel", "WingmirrorBus"]),
        .testTarget(name: "WingmirrorTouchTests", dependencies: ["WingmirrorTouch"]),
        .testTarget(name: "WingmirrorDisplayTests", dependencies: ["WingmirrorDisplay", "WingmirrorBus"]),
        .testTarget(name: "WingmirrorTerminalTests", dependencies: ["WingmirrorTerminal"]),
        .testTarget(name: "WingmirrorDiagnosticsTests", dependencies: ["WingmirrorDiagnostics"]),
        .testTarget(name: "WingmirrorShopifyTests", dependencies: ["WingmirrorShopify"]),
        .testTarget(name: "WingmirrorAppTests", dependencies: ["Wingmirror", "WingmirrorBus", "WingmirrorShopify", "WingmirrorInstall"]),
    ]
)
