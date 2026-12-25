// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Plano",
    platforms: [.macOS(.v14)],
    dependencies: [
        // Downloads, verifies and installs updates in notarized builds.
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.1"),
    ],
    targets: [
        // Pure logic: rooms, matching, storage. No AppKit, fully testable.
        .target(name: "RoomsCore"),
        // The menu bar app.
        .executableTarget(
            name: "Rooms",
            dependencies: ["RoomsCore", .product(name: "Sparkle", package: "Sparkle")],
            linkerSettings: [
                .linkedFramework("Carbon"),
                // Sparkle.framework is copied into Plano.app/Contents/Frameworks by build-plano.sh.
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"]),
            ]
        ),
        .testTarget(name: "RoomsCoreTests", dependencies: ["RoomsCore"]),
    ]
)
