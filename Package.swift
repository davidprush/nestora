// swift-tools-version: 6.2
import PackageDescription

// NestoraCore and nestoractl also build on Linux, which is used only for quick checks away from a Mac.
// The app and its views need macOS.
var targets: [Target] = [
    .target(name: "CSystem", path: "Sources/CSystem", linkerSettings: [.linkedLibrary("sqlite3"), .linkedLibrary("z")]),
    .target(name: "NestoraCore", dependencies: ["CSystem"], path: "Sources/NestoraCore"),
    .executableTarget(name: "nestoractl", dependencies: ["NestoraCore"], path: "Sources/nestoractl"),
]
var products: [Product] = [
    .library(name: "NestoraCore", targets: ["NestoraCore"]),
    .executable(name: "nestoractl", targets: ["nestoractl"]),
]
#if os(macOS)
targets += [
    .target(name: "NestoraUI", dependencies: ["NestoraCore"], path: "Sources/NestoraUI"),
    .executableTarget(name: "NestoraApp", dependencies: ["NestoraUI", "NestoraCore"], path: "Sources/NestoraApp"),
    .testTarget(name: "NestoraTests", dependencies: ["NestoraCore"], path: "Tests/NestoraTests"),
    .testTarget(name: "NestoraUITests", dependencies: ["NestoraUI", "NestoraCore"], path: "Tests/NestoraUITests"),
]
products.append(.executable(name: "Nestora", targets: ["NestoraApp"]))
#else
targets.append(.testTarget(name: "NestoraTests", dependencies: ["NestoraCore"], path: "Tests/NestoraTests"))
#endif

let package = Package(
    name: "Nestora",
    platforms: [.macOS(.v15)],
    products: products,
    targets: targets,
    swiftLanguageModes: [.v5]
)
