// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Starwell",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "StarCore", targets: ["StarCore"]),
        .library(name: "StarAI", targets: ["StarAI"]),
        .library(name: "StarLearning", targets: ["StarLearning"]),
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
        .target(
            name: "StarLearning",
            dependencies: ["StarCore", "StarAI"]
        ),
        .executableTarget(
            name: "StarTrain",
            dependencies: ["StarCore", "StarAI", "StarLearning"]
        ),
        .testTarget(name: "StarCoreTests", dependencies: ["StarCore"]),
        .testTarget(name: "StarAITests", dependencies: ["StarCore", "StarAI"]),
        .testTarget(name: "StarTrainTests", dependencies: ["StarTrain"]),
        .testTarget(name: "StarLearningTests", dependencies: ["StarLearning", "StarAI", "StarCore"]),
    ]
)
