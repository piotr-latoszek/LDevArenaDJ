// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "LDevArenaDJ",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "ArenaObjC", path: "Sources/ArenaObjC"),
        .target(name: "ArenaCore", dependencies: ["ArenaObjC"], path: "Sources/ArenaCore"),
        .executableTarget(name: "LDevArenaDJ", dependencies: ["ArenaCore"], path: "Sources/LDevArenaDJ"),
        .executableTarget(name: "ArenaStress", dependencies: ["ArenaCore"], path: "Sources/ArenaStress"),
    ],
    swiftLanguageModes: [.v5]
)
