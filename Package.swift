// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Clamped",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "clamped", targets: ["clamped"]),
        .executable(name: "clamped-helper", targets: ["clamped-helper"]),
        .executable(name: "ClampedMenu", targets: ["ClampedMenu"]),
    ],
    targets: [
        // Pure rules shared with the root helper. No I/O. Keep it tiny and easy to audit.
        .target(name: "ClampedSafety"),
        // Thin wrappers over macOS: sensors, power assertion, unix sockets, running pmset.
        .target(name: "ClampedSystem", dependencies: ["ClampedSafety"]),
        // Pure app logic: settings, hook events, run tracking, policy, messages, hook installer.
        .target(name: "ClampedCore", dependencies: ["ClampedSafety"]),
        // CLI + hook + background service.
        .executableTarget(name: "clamped", dependencies: ["ClampedCore", "ClampedSystem", "ClampedSafety"]),
        // Root helper: only switches lid sleep and runs the watchdog.
        .executableTarget(name: "clamped-helper", dependencies: ["ClampedSafety", "ClampedSystem"]),
        // The Mac app: menu bar, setup, settings. Ships the two programs above inside it.
        .executableTarget(name: "ClampedMenu", dependencies: ["ClampedCore", "ClampedSystem", "ClampedSafety"]),
        .testTarget(name: "ClampedCoreTests", dependencies: ["ClampedCore", "ClampedSafety"]),
    ],
    swiftLanguageModes: [.v5]
)
