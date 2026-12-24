// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "WatchAndRead",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(name: "CoreDesignSystem", targets: ["CoreDesignSystem"]),
        .library(name: "CoreStorage", targets: ["CoreStorage"]),
        .library(name: "CoreFileIO", targets: ["CoreFileIO"]),
        .library(name: "FeatureNovel", targets: ["FeatureNovel"]),
        .library(name: "FeatureComic", targets: ["FeatureComic"]),
        .library(name: "FeatureVideo", targets: ["FeatureVideo"]),
        .library(name: "FeatureMusic", targets: ["FeatureMusic"]),
        .library(name: "WatchAndReadApp", targets: ["WatchAndReadApp"])
    ],
    dependencies: [],
    targets: [
        // 1. Core Layer
        .target(
            name: "CoreDesignSystem",
            dependencies: [],
            path: "Sources/CoreDesignSystem"
        ),
        .target(
            name: "CoreStorage",
            dependencies: ["CoreDesignSystem"],
            path: "Sources/CoreStorage"
        ),
        .target(
            name: "CoreFileIO",
            dependencies: ["CoreStorage", "CoreDesignSystem"],
            path: "Sources/CoreFileIO"
        ),

        // 2. Features Layer (Strictly Isolated - No cross-feature dependencies)
        .target(
            name: "FeatureNovel",
            dependencies: ["CoreDesignSystem", "CoreStorage", "CoreFileIO"],
            path: "Sources/FeatureNovel"
        ),
        .target(
            name: "FeatureComic",
            dependencies: ["CoreDesignSystem", "CoreStorage", "CoreFileIO"],
            path: "Sources/FeatureComic"
        ),
        .target(
            name: "FeatureVideo",
            dependencies: ["CoreDesignSystem", "CoreStorage", "CoreFileIO"],
            path: "Sources/FeatureVideo"
        ),
        .target(
            name: "FeatureMusic",
            dependencies: ["CoreDesignSystem", "CoreStorage", "CoreFileIO"],
            path: "Sources/FeatureMusic"
        ),

        // 3. App Shell Target (Assembles Features)
        .target(
            name: "WatchAndReadApp",
            dependencies: [
                "CoreDesignSystem",
                "CoreStorage",
                "CoreFileIO",
                "FeatureNovel",
                "FeatureComic",
                "FeatureVideo",
                "FeatureMusic"
            ],
            path: "Sources/WatchAndReadApp"
        )
    ]
)
