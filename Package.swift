// swift-tools-version: 5.10
import PackageDescription
import Foundation

let packageDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let publicEdition = FileManager.default.fileExists(atPath: packageDirectory.appendingPathComponent("Resources/PublicEdition.json").path)
if publicEdition {
    let source = packageDirectory.appendingPathComponent("Sources/Plaude")
    let files = try FileManager.default.contentsOfDirectory(atPath: source.path)
    guard !files.contains(where: { $0.hasPrefix("Mobile") && $0.hasSuffix(".swift") && $0 != "MobileLANPairingSheet.swift" }),
          files.contains("DesktopTranscriptSupport.swift") else {
        fatalError("Public builds require the desktop-only source export.")
    }
}

let package = Package(
    name: "Plaude",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Plaude", targets: ["Plaude"]),
        .executable(name: "PiProbe", targets: ["PiProbe"]),
        .executable(name: "NativeDesktopHelper", targets: ["NativeDesktopHelper"])
    ],
    targets: [
        .target(name: "PiKit"),
        .target(name: "PiriAssistant", dependencies: ["PiKit", "PlaudeAudioTap"]),
        .target(name: "PlaudeAudioTap", linkerSettings: [.linkedFramework("AVFAudio")]),
        .target(name: "OrbSelection", path: "Resources/Companion/OrbCordis/Source", exclude: ["transcript-model.js", "lasso-geometry.ts", "overlay-geometry.ts", "selection-controller.ts"], sources: ["macos-selection.swift"]),
        .target(name: "PointTakenInk", path: "Resources/Companion/PointTaken/Source", sources: ["Ink.swift"]),
        .executableTarget(name: "Plaude", dependencies: ["PiKit", "PiriAssistant", "OrbSelection", "PointTakenInk", "PlaudeAudioTap"], path: "Sources/Plaude", swiftSettings: publicEdition ? [.define("PLAUDE_PUBLIC")] : []),
        .executableTarget(name: "PiProbe", dependencies: ["PiKit"]),
        .executableTarget(name: "NativeDesktopHelper", path: "Runtime/PiriNative/Helper"),
        .executableTarget(name: "ProtocolChecks", dependencies: ["PiKit"], path: "Tests/PiKitTests")
    ]
)
