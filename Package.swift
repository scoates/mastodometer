// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "mastodometer",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "MastodometerLambda", targets: ["MastodometerLambda"]),
        .executable(name: "MastodometerServer", targets: ["MastodometerServer"]),
    ],
    dependencies: [
        .package(url: "https://github.com/hummingbird-project/hummingbird.git", from: "2.0.0"),
        .package(url: "https://github.com/hummingbird-project/hummingbird-lambda.git", from: "2.1.0"),
        .package(url: "https://github.com/awslabs/swift-aws-lambda-events.git", from: "1.4.0"),
        .package(url: "https://github.com/sloatescoan/hummingbird-macrorouting.git", from: "0.3.0"),
        .package(url: "https://github.com/hummingbird-community/hummingbird-elementary.git", from: "0.6.0"),
        .package(url: "https://github.com/elementary-swift/elementary.git", from: "0.9.0"),
        .package(url: "https://github.com/apple/swift-configuration.git", from: "1.0.0"),
        .package(url: "https://github.com/swift-server/async-http-client.git", from: "1.20.0"),
        .package(url: "https://github.com/soto-project/soto.git", from: "7.0.0"),
        .package(url: "https://github.com/apple/swift-log.git", from: "1.5.0"),
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.60.0"),
        .package(url: "https://github.com/apple/swift-http-types.git", from: "1.0.0"),
        .package(url: "https://github.com/apple/swift-crypto.git", from: "3.0.0"),
    ],
    targets: [
        .target(
            name: "MastodometerCore",
            dependencies: [
                .product(name: "AsyncHTTPClient", package: "async-http-client"),
                .product(name: "Logging", package: "swift-log"),
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOHTTP1", package: "swift-nio"),
                .product(name: "Crypto", package: "swift-crypto"),
                .product(name: "_CryptoExtras", package: "swift-crypto"),
            ]
        ),
        .target(
            name: "MastodometerWeb",
            dependencies: [
                "MastodometerCore",
                .product(name: "Hummingbird", package: "hummingbird"),
                .product(name: "HummingbirdMacroRouting", package: "hummingbird-macrorouting"),
                .product(name: "HummingbirdElementary", package: "hummingbird-elementary"),
                .product(name: "Elementary", package: "elementary"),
                .product(name: "Configuration", package: "swift-configuration"),
                .product(name: "SotoDynamoDB", package: "soto"),
                .product(name: "SotoSSM", package: "soto"),
                .product(name: "Crypto", package: "swift-crypto"),
                .product(name: "HTTPTypes", package: "swift-http-types"),
                .product(name: "AsyncHTTPClient", package: "async-http-client"),
                .product(name: "Logging", package: "swift-log"),
            ]
        ),
        .executableTarget(
            name: "MastodometerLambda",
            dependencies: [
                "MastodometerWeb",
                .product(name: "HummingbirdLambda", package: "hummingbird-lambda"),
                .product(name: "AWSLambdaEvents", package: "swift-aws-lambda-events"),
            ]
        ),
        .executableTarget(
            name: "MastodometerServer",
            dependencies: [
                "MastodometerWeb",
                .product(name: "Hummingbird", package: "hummingbird"),
                .product(name: "Configuration", package: "swift-configuration"),
            ]
        ),
        .testTarget(
            name: "MastodometerCoreTests",
            dependencies: ["MastodometerCore"]
        ),
        .testTarget(
            name: "MastodometerLambdaTests",
            dependencies: [
                "MastodometerWeb",
                .product(name: "HummingbirdLambda", package: "hummingbird-lambda"),
                .product(name: "HummingbirdLambdaTesting", package: "hummingbird-lambda"),
                .product(name: "AWSLambdaEvents", package: "swift-aws-lambda-events"),
            ]
        ),
        .testTarget(
            name: "MastodometerWebTests",
            dependencies: [
                "MastodometerWeb",
                .product(name: "HummingbirdTesting", package: "hummingbird"),
                .product(name: "Configuration", package: "swift-configuration"),
                .product(name: "Crypto", package: "swift-crypto"),
            ]
        ),
    ]
)
