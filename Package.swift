// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "HiDinosaur",
    // HiDinosaurCore and HiDinosaurAppShared are cross-platform; the executable tools below
    // remain macOS-only (AppKit / CLI). The iOS .app is built from HiDinosaurIOS.xcodeproj.
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [
        .library(name: "HiDinosaurCore", targets: ["HiDinosaurCore"]),
        .library(name: "HiDinosaurAppShared", targets: ["HiDinosaurAppShared"]),
        .library(name: "HiDinosaurIOSAdaptation", targets: ["HiDinosaurIOSAdaptation"]),
        .executable(name: "HiDinosaurApp", targets: ["HiDinosaurApp"]),
        .executable(name: "hidinosaur-e2e", targets: ["HiDinosaurE2E"]),
        .executable(name: "hidinosaur-ios-e2e", targets: ["HiDinosaurIOSE2E"]),
        .executable(name: "hidinosaur-probe", targets: ["HiDinosaurProbe"]),
        .executable(name: "hidinosaur-region-probe", targets: ["HiDinosaurRegionProbe"]),
        .executable(name: "hidinosaur-demo", targets: ["HiDinosaurDemo"]),
        .executable(name: "hidinosaur-face-probe", targets: ["HiDinosaurFaceProbe"]),
    ],
    targets: [
        // Objective-C shim: converts NSException into a return value so Swift call sites cannot
        // be killed by AVFoundation throwing (see AVSafety.h).
        .target(name: "HiDinosaurAVSafety"),
        .target(name: "HiDinosaurCore", dependencies: ["HiDinosaurAVSafety"], exclude: ["Resources"]),
        // SwiftUI view model + overlay payload shared by the macOS and iOS app targets.
        .target(name: "HiDinosaurAppShared", dependencies: ["HiDinosaurCore"]),
        .executableTarget(name: "HiDinosaurApp", dependencies: ["HiDinosaurCore", "HiDinosaurAppShared"]),
        .executableTarget(name: "HiDinosaurE2E", dependencies: ["HiDinosaurCore"]),
        // Headless runner for the iOS platform-adaptation and shared flow assertions.
        .executableTarget(name: "HiDinosaurIOSE2E", dependencies: ["HiDinosaurCore", "HiDinosaurAppShared", "HiDinosaurIOSAdaptation"]),
        .target(name: "HiDinosaurIOSAdaptation"),
        .executableTarget(name: "HiDinosaurProbe", dependencies: ["HiDinosaurCore"]),
        .executableTarget(name: "HiDinosaurRegionProbe", dependencies: ["HiDinosaurCore"]),
        .executableTarget(name: "HiDinosaurDemo", dependencies: ["HiDinosaurCore"]),
        .executableTarget(name: "HiDinosaurFaceProbe", dependencies: ["HiDinosaurCore"]),
        .testTarget(name: "HiDinosaurCoreTests", dependencies: ["HiDinosaurCore"]),
    ]
)
