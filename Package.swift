// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Folio",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "FolioCore", targets: ["FolioCore"]),
        .executable(name: "Folio", targets: ["Folio"])
    ],
    targets: [
        .target(
            name: "FolioCore",
            path: "Sources/FolioCore",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Security"),
                .linkedFramework("CryptoKit"),
                .linkedFramework("ServiceManagement"),
                .linkedLibrary("sqlite3")
            ]
        ),
        .executableTarget(
            name: "Folio",
            dependencies: ["FolioCore"],
            path: "Sources/FolioApp"
        ),
        .executableTarget(name: "FolioRelaunch", path: "Sources/FolioRelaunch"),
        .testTarget(
            name: "FolioTests",
            dependencies: ["FolioCore"],
            path: "Tests/FolioTests"
        )
    ]
)
