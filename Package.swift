// swift-tools-version: 6.2
import PackageDescription

// The core is Rust: scripts/build-core.sh makes build/lib/libswan.a first
// (scripts/build-app.sh does everything).
let package = Package(
    name: "MacSwan",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "macswan-mcp", targets: ["macswan-mcp"]),
        .executable(name: "MacSwan", targets: ["MacSwan"]),
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0"),
    ],
    targets: [
        .systemLibrary(name: "CSwan", path: "ffi/include"),
        .target(name: "SwanKit", dependencies: ["CSwan"], path: "Apps/SwanKit",
                linkerSettings: [.unsafeFlags(["-L\(Context.packageDirectory)/build/lib"])]),
        .target(name: "SwanAgent", dependencies: ["SwanKit"], path: "Tools/SwanAgent"),
        .executableTarget(name: "macswan-mcp", dependencies: ["SwanAgent"], path: "Tools/macswan-mcp"),
        .executableTarget(
            name: "MacSwan",
            dependencies: ["SwanKit", "SwanAgent", .product(name: "Sparkle", package: "Sparkle")],
            path: "Apps/MacSwan",
            exclude: ["Info.plist", "Resources"],
            // Sparkle.framework is embedded in Contents/Frameworks.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .testTarget(name: "SwanAgentTests", dependencies: ["SwanAgent"], path: "Tests/SwanAgentTests"),
    ],
    swiftLanguageModes: [.v5]
)
