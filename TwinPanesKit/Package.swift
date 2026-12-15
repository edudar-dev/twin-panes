// swift-tools-version: 6.0
// TwinPanesKit: every library target of Twin Panes (D20). The app target lives in
// TwinPanes.xcodeproj at the repository root and links these products. Dependencies point
// strictly down (docs/spec/README.md#module-architecture-and-dependency-rules):
//
//   Twin Panes app (TwinPanes.xcodeproj, TwinPanes/)
//    ├─ BrowserKit ───────────────┐
//    ├─ EditorKit ─┬─ HexViewKit ─┤
//    │             └─ TextEditKit ┤
//    └─────────────────────────── WorkspaceKit ── TwinPanesCore
//
// SandboxProbe runs diagnostic sandbox capability probes
// (docs/spec/sandbox.md#boot-volume-capability-policy); only the app's Debug menu uses it.

import PackageDescription

let package = Package(
    name: "TwinPanesKit",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "TwinPanesCore", targets: ["TwinPanesCore"]),
        .library(name: "WorkspaceKit", targets: ["WorkspaceKit"]),
        .library(name: "HexViewKit", targets: ["HexViewKit"]),
        .library(name: "TextEditKit", targets: ["TextEditKit"]),
        .library(name: "EditorKit", targets: ["EditorKit"]),
        .library(name: "BrowserKit", targets: ["BrowserKit"]),
        .library(name: "SandboxProbe", targets: ["SandboxProbe"]),
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-markdown.git", exact: "0.7.1"),
        .package(url: "https://github.com/swiftlang/swift-cmark.git", exact: "0.9.0"),
    ],
    targets: [
        // No UI imports allowed here.
        .target(name: "TwinPanesCore"),
        .target(name: "WorkspaceKit", dependencies: ["TwinPanesCore"]),
        .target(name: "HexViewKit", dependencies: ["WorkspaceKit", "TwinPanesCore"]),
        .target(
            name: "TextEditKit",
            dependencies: [
                "WorkspaceKit", "TwinPanesCore",
                .product(name: "Markdown", package: "swift-markdown"),
                .product(name: "cmark-gfm", package: "swift-cmark"),
                .product(name: "cmark-gfm-extensions", package: "swift-cmark"),
            ],
            resources: [.process("Resources")]),
        .target(
            name: "EditorKit",
            dependencies: ["HexViewKit", "TextEditKit", "WorkspaceKit", "TwinPanesCore"]),
        .target(name: "BrowserKit", dependencies: ["WorkspaceKit", "TwinPanesCore"]),
        .target(name: "SandboxProbe"),

        .testTarget(name: "TwinPanesCoreTests", dependencies: ["TwinPanesCore"]),
        .testTarget(name: "WorkspaceKitTests", dependencies: ["WorkspaceKit", "TwinPanesCore"]),
        .testTarget(
            name: "HexViewKitTests",
            dependencies: ["HexViewKit", "WorkspaceKit", "TwinPanesCore"]),
        .testTarget(
            name: "TextEditKitTests",
            dependencies: ["TextEditKit", "WorkspaceKit", "TwinPanesCore"]),
        .testTarget(
            name: "EditorKitTests", dependencies: ["EditorKit", "TextEditKit", "TwinPanesCore"]),
        .testTarget(
            name: "BrowserKitTests", dependencies: ["BrowserKit", "WorkspaceKit", "TwinPanesCore"]),
        .testTarget(name: "SandboxProbeTests", dependencies: ["SandboxProbe"]),
    ]
)
