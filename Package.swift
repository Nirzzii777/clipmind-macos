// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ClipMind",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "ClipMind", targets: ["ClipMind"])],
    targets: [
        .systemLibrary(name: "CSQLite"),
        .target(name: "ClipCore", dependencies: ["CSQLite"]),
        .executableTarget(name: "ClipMind", dependencies: ["ClipCore"],
                          linkerSettings: [.linkedFramework("Carbon"), .linkedFramework("Security"), .linkedFramework("ServiceManagement")]),
        .testTarget(name: "ClipCoreTests", dependencies: ["ClipCore"])
    ]
)
