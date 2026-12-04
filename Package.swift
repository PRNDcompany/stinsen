// swift-tools-version: 5.9

import PackageDescription
import CompilerPluginSupport

let package = Package(
    name: "Stinsen",
    platforms: [
        .iOS(.v15),
        .macOS(.v10_15)
    ],
    products: [
        .library(name: "Stinsen", targets: ["Stinsen"]),
        .library(name: "StinsenRecord", targets: ["StinsenRecord"])
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-syntax.git", "602.0.0"..<"605.0.0")
    ],
    targets: [
        .target(name: "Stinsen", path: "Sources"),
        .macro(
            name: "StinsenRecordMacros",
            dependencies: [
                .product(name: "SwiftSyntaxMacros", package: "swift-syntax"),
                .product(name: "SwiftCompilerPlugin", package: "swift-syntax")
            ],
            path: "Macros/StinsenRecordMacros"
        ),
        .target(
            name: "StinsenRecord",
            dependencies: ["Stinsen", "StinsenRecordMacros"],
            path: "Macros/StinsenRecord"
        ),
        .testTarget(
            name: "StinsenTests",
            dependencies: ["Stinsen", "StinsenRecord"],
            path: "Tests/StinsenTests"
        ),
        .testTarget(
            name: "StinsenRecordMacrosTests",
            // The macro runs on the build machine, so its tests build for macOS only; on iOS the
            // test file compiles empty (`canImport`).
            dependencies: [
                .target(name: "StinsenRecordMacros", condition: .when(platforms: [.macOS])),
                .product(name: "SwiftSyntaxMacrosTestSupport", package: "swift-syntax",
                         condition: .when(platforms: [.macOS]))
            ],
            path: "Tests/StinsenRecordMacrosTests"
        )
    ]
)
