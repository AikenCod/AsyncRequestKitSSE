// swift-tools-version: 6.3
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "AsyncRequestKitSSE",
    platforms: [
        .macOS(.v13),
        .iOS(.v16),
        .tvOS(.v16),
        .watchOS(.v9)
    ],
    products: [
        .library(
            name: "AsyncRequestKitSSE",
            targets: ["AsyncRequestKitSSE"]
        ),
        .library(
            name: "AsyncRequestKitSSESwiftUI",
            targets: ["AsyncRequestKitSSESwiftUI"]
        ),
    ],
    dependencies: [
        .package(url: "https://github.com/AikenCod/AsyncRequestKit.git", from: "0.3.0")
    ],
    targets: [
        .target(
            name: "AsyncRequestKitSSE",
            dependencies: [
                .product(name: "AsyncRequestKit", package: "AsyncRequestKit")
            ],
            path: "Sources/AsyncRequestKitSSE"
        ),
        .target(
            name: "AsyncRequestKitSSESwiftUI",
            dependencies: ["AsyncRequestKitSSE"],
            path: "Sources/AsyncRequestKitSSESwiftUI"
        ),
        .testTarget(
            name: "AsyncRequestKitSSETests",
            dependencies: ["AsyncRequestKitSSE"],
            path: "Tests/AsyncRequestKitSSETests"
        ),
    ],
    swiftLanguageModes: [.v6]
)
