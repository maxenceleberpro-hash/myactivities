// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "MyactivitiesCore",
    defaultLocalization: "fr",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "MyactivitiesCore", targets: ["MyactivitiesCore"]),
        .executable(name: "myactivities", targets: ["MyactivitiesCLI"]),
    ],
    targets: [
        // Textes en français et en anglais : la table anglaise est dans le code (Localization/EnglishText.swift).
        .target(name: "MyactivitiesCore"),
        // Commandes et serveur MCP. Séparés du programme pour être testés.
        .target(name: "MyactivitiesTools", dependencies: ["MyactivitiesCore"]),
        .executableTarget(name: "MyactivitiesCLI", dependencies: ["MyactivitiesTools"]),
        .testTarget(name: "MyactivitiesCoreTests", dependencies: ["MyactivitiesCore"]),
        .testTarget(name: "MyactivitiesToolsTests", dependencies: ["MyactivitiesTools"]),
    ]
)
