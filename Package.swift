// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Starwell",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "StarCore", targets: ["StarCore"]),
        .library(name: "StarAI", targets: ["StarAI"]),
        .executable(name: "StarTrain", targets: ["StarTrain"]),
    ],
    targets: [
        .target(
            name: "StarCore",
            resources: [.copy("rules-v1.json")]
        ),
        .target(
            name: "StarAI",
            dependencies: ["StarCore"]
        ),
        .executableTarget(
            name: "StarTrain",
            dependencies: ["StarCore", "StarAI"]
        ),
        .testTarget(name: "StarCoreTests", dependencies: ["StarCore"]),
        .testTarget(name: "StarAITests", dependencies: ["StarCore", "StarAI"]),
        .testTarget(name: "StarTrainTests", dependencies: ["StarTrain"]),
    ]
)
