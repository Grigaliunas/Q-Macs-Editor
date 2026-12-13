// swift-tools-version: 5.9

import Foundation
import PackageDescription

let packageDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
let rustReleaseLibraryPath = "\(packageDirectory)/CoreRust/target/release"

let package = Package(
    name: "QMacsEditor",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "QMacsEditor", targets: ["QMacsEditor"])
    ],
    targets: [
        .target(
            name: "CQMacsCore",
            path: "Sources/CQMacsCore",
            publicHeadersPath: "include"
        ),
        .executableTarget(
            name: "QMacsEditor",
            dependencies: ["CQMacsCore"],
            path: "Sources/QMacsEditor",
            resources: [
                .copy("Resources")
            ],
            linkerSettings: [
                .unsafeFlags([
                    "-L", rustReleaseLibraryPath,
                    "-lqmacs_core",
                    "-Xlinker", "-rpath",
                    "-Xlinker", "@executable_path/../Frameworks"
                ])
            ]
        ),
        .testTarget(
            name: "QMacsEditorTests",
            dependencies: ["QMacsEditor"],
            path: "Tests/QMacsEditorTests",
            linkerSettings: [.unsafeFlags([
                "-L", rustReleaseLibraryPath, "-lqmacs_core",
                "-Xlinker", "-rpath", "-Xlinker", rustReleaseLibraryPath
            ])]
        )
    ]
)
