// swift-tools-version: 6.1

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
        .library(name: "StinsenRouteLine", targets: ["StinsenRouteLine"])
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-syntax.git", "602.0.0"..<"605.0.0")
    ],
    targets: [
        .target(name: "Stinsen", path: "Sources"),
        .macro(
            name: "StinsenRouteLineMacros",
            dependencies: [
                .product(name: "SwiftSyntaxMacros", package: "swift-syntax"),
                .product(name: "SwiftCompilerPlugin", package: "swift-syntax")
            ],
            path: "Macros/StinsenRouteLineMacros"
        ),
        .target(
            name: "StinsenRouteLine",
            dependencies: ["Stinsen", "StinsenRouteLineMacros"],
            path: "Macros/StinsenRouteLine"
        ),
        .testTarget(
            name: "StinsenTests",
            dependencies: ["Stinsen"],
            path: "Tests/StinsenTests"
        ),
        .testTarget(
            name: "StinsenSwift5ConsumerTests",
            dependencies: ["Stinsen"],
            path: "Tests/StinsenSwift5ConsumerTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "StinsenSwift6ConsumerTests",
            dependencies: ["Stinsen"],
            path: "Tests/StinsenSwift6ConsumerTests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "StinsenRouteLineRuntimeTests",
            dependencies: ["Stinsen", "StinsenRouteLine"],
            path: "Tests/StinsenRouteLineRuntimeTests"
        ),
        .testTarget(
            name: "StinsenRouteLineMacrosTests",
            // The macro runs on the build machine, so its tests build for macOS only; on iOS the
            // test file compiles empty (`canImport`).
            dependencies: [
                .target(name: "StinsenRouteLineMacros", condition: .when(platforms: [.macOS])),
                .product(name: "SwiftSyntaxMacrosTestSupport", package: "swift-syntax",
                         condition: .when(platforms: [.macOS]))
            ],
            path: "Tests/StinsenRouteLineMacrosTests"
        )
    ],
    swiftLanguageModes: [.v5]
)
