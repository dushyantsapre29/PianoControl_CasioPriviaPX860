// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "PianoControl",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        // Executable product keeps the binary name `PianoControl`.
        .executable(name: "PianoControl", targets: ["PianoControlApp"])
    ],
    targets: [
        .target(
            name: "PianoControl",
            path: "Sources/PianoControl",
            linkerSettings: [
                .linkedFramework("CoreMIDI"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("AppKit")
            ]
        ),
        .executableTarget(
            name: "PianoControlApp",
            dependencies: ["PianoControl"],
            path: "Sources/PianoControlApp"
        ),
        .executableTarget(
            name: "PianoControlTests",
            dependencies: ["PianoControl"],
            path: "Tests/PianoControlTests"
        )
    ]
)