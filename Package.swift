// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Debuggah",
    platforms: [.iOS(.v17)],
    products: [.library(name: "Debuggah", targets: ["Debuggah"])],
    targets: [
        .target(name: "Debuggah"),
        .testTarget(name: "DebuggahTests", dependencies: ["Debuggah"])
    ]
)
