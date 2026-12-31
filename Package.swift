// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "agentsuitcase",
  platforms: [.macOS(.v14)],
  dependencies: [
    .package(url: "https://github.com/apple/swift-argument-parser", from: "1.5.0"),
    .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.11.2"),
  ],
  targets: [
    .target(
      name: "SuitcaseKit",
      resources: [
        .embedInCode("Resources/SKILL.md"),
        // A copy of the file that `Scripts/build-app.sh` puts in the app. After a change of
        // `Icon/AppIcon.icon`, copy it here again.
        .embedInCode("Resources/AppIcon.icns"),
      ]),
    .executableTarget(
      name: "suitcase",
      dependencies: [
        "SuitcaseKit",
        .product(name: "ArgumentParser", package: "swift-argument-parser"),
      ]),
    .executableTarget(
      name: "AgentSuitcase",
      dependencies: ["SuitcaseKit", .product(name: "Sparkle", package: "Sparkle")],
      // The place of Sparkle in the app.
      linkerSettings: [
        .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])
      ]),
    .testTarget(name: "SuitcaseKitTests", dependencies: ["SuitcaseKit"]),
  ]
)
