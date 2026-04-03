// swift-tools-version: 6.2
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "Benchmarks",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(path: ".."),
        .package(url: "https://github.com/apple/swift-collections-benchmark", from: "0.0.4"),
        .package(url: "https://github.com/ordo-one/package-benchmark", from: "1.0.0"),
    ],
    targets: [
        .target(
            name: "BenchmarkSupport"
        ),
        .target(
            name: "FuzzBenchmarkCodegen"
        ),
        .executableTarget(
            name: "Benchmarks",
            dependencies: [
                .product(name: "Differentiation", package: "swift-differentiation"),
                .product(name: "CollectionsBenchmark", package: "swift-collections-benchmark"),
            ]
        ),
        .executableTarget(
            name: "FuzzBenchmarks",
            dependencies: [
                .product(name: "Differentiation", package: "swift-differentiation"),
                .product(name: "Benchmark", package: "package-benchmark"),
                "BenchmarkSupport",
            ],
            path: "Benchmarks/FuzzBenchmarks",
            plugins: [
                .plugin(name: "BenchmarkPlugin", package: "package-benchmark"),
            ]
        ),
        .executableTarget(
            name: "FuzzBenchmarkEmit",
            dependencies: [
                "FuzzBenchmarkCodegen",
            ]
        ),
        .testTarget(
            name: "BenchmarkTests",
            dependencies: [
                "Benchmarks",
            ]
        ),
    ]
)
