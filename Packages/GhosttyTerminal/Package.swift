// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "GhosttyTerminal",
    // macOS so `swift test` runs on the Mac and in CI without a simulator.
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "GhosttyTerminal", targets: ["GhosttyTerminal"])
    ],
    targets: [
        // Ghostty's own signed release. Swift Package Manager refuses any other bytes. README.md
        // says how to move to another release and how to build without the network.
        .binaryTarget(
            name: "GhosttyVt",
            url: "https://release.files.ghostty.org/libghostty-vt/1.0.2/ghostty-vt-1.0.2.xcframework.zip",
            checksum: "15477209ce86ad1c944f217e925c84acf796ecc51aba7a935aaa1a7769890bd6"
        ),
        .target(
            name: "GhosttyTerminal", dependencies: ["GhosttyVt"], resources: [.copy("Licenses")]),
        .testTarget(name: "GhosttyTerminalTests", dependencies: ["GhosttyTerminal", "GhosttyVt"]),
    ]
)
