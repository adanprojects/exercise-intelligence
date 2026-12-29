// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ExerciseIntelligence",
    products: [.library(name: "ExerciseIntelligence", targets: ["ExerciseIntelligence"])],
    targets: [
        .target(name: "ExerciseIntelligence"),
        .testTarget(name: "ExerciseIntelligenceTests", dependencies: ["ExerciseIntelligence"])
    ]
)
