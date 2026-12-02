// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "Paopei",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "Paopei", targets: ["Paopei"])
    ],
    targets: [
        .executableTarget(
            name: "Paopei",
            linkerSettings: [.linkedFramework("Security")]
        ),
        .testTarget(
            name: "PaopeiTests",
            dependencies: ["Paopei"]
        )
    ]
)
