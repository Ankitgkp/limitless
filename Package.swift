// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "TrackpadProbe",
    platforms: [.macOS(.v26)],
    targets: [
        .target(
            name: "TrackpadBridge",
            linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("CoreFoundation")]
        ),
        .executableTarget(name: "TrackpadProbe", dependencies: ["TrackpadBridge"])
    ]
)
