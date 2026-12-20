// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "NotchKu",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "NotchKu",
            path: "Sources/NotchKu",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("EventKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("ServiceManagement"),
            ]
        ),
        .testTarget(name: "NotchKuTests", dependencies: ["NotchKu"], path: "Tests/NotchKuTests"),
    ]
)
