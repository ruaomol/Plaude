import AppKit
import PiKit
import SwiftUI
import WebKit

enum ClawdCallOutfit: String, CaseIterable {
    case casual = "shihuku"
    case uniform = "seihuku"

    var title: String { InterfaceLanguage.text(self == .casual ? "私服" : "校服") }
    var identifier: String { self == .casual ? "casual" : "uniform" }
}

struct ClawdCallStageAssets {
    let pageRoot: URL
    let assetRoot: URL

    static let current: Self = {
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("CallStage", isDirectory: true),
           FileManager.default.fileExists(atPath: bundled.appendingPathComponent("index.html").path) {
            return Self(pageRoot: bundled, assetRoot: bundled)
        }
        let workspace = PlaudeEdition.resourceRoot
        return Self(pageRoot: workspace.appendingPathComponent("Resources/CallStage", isDirectory: true),
                    assetRoot: workspace.appendingPathComponent("LocalAssets/CallStage", isDirectory: true))
    }()
    static let installed = current.available

    private static let pageFiles = ["index.html", "stage.css", "stage.js"]
    private static let vendorFiles = [
        "vendor/pixi.min.js", "vendor/pixi-unsafe-eval.min.js",
        "vendor/live2dcubismcore.min.js", "vendor/pixi-live2d-display.cubism4.min.js"
    ]
    private static let types = [
        "html": "text/html", "css": "text/css", "js": "text/javascript",
        "json": "application/json", "png": "image/png", "moc3": "application/octet-stream"
    ]
    static let scheme = "plaude-call-stage"
    static let entry = URL(string: "\(scheme)://surface/index.html")!

    var available: Bool {
        ([Self.entry] + Self.vendorFiles.map { Self.entry.deletingLastPathComponent().appendingPathComponent($0) })
            .allSatisfy { resource($0) != nil }
    }

    func supports(role: CompanionCallCharacter, outfit: ClawdCallOutfit) -> Bool {
        let name = role.rawValue
        let model = Self.entry.deletingLastPathComponent()
            .appendingPathComponent("models/\(name)/\(name)_\(outfit.rawValue).model3.json")
        return available && resource(model) != nil
    }

    func resource(_ url: URL) -> (file: URL, mime: String)? {
        guard url.scheme == Self.scheme, url.host == "surface",
              url.port == nil, url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        guard !parts.contains("."), !parts.contains(".."), let name = parts.last else { return nil }
        let relative = parts.joined(separator: "/")
        let root: URL
        if Self.pageFiles.contains(relative) {
            root = pageRoot
        } else if Self.vendorFiles.contains(relative) {
            root = assetRoot
        } else if parts.first == "models", parts.count >= 3, CompanionCallCharacter(rawValue: parts[1]) != nil,
                  ["json", "png", "moc3"].contains((name as NSString).pathExtension) {
            root = assetRoot
        } else { return nil }
        let folder = root.standardizedFileURL.resolvingSymlinksInPath()
        let file = folder.appendingPathComponent(relative).standardizedFileURL.resolvingSymlinksInPath()
        guard file.path.hasPrefix(folder.path + "/"), let mime = Self.types[(name as NSString).pathExtension],
              let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, (values.fileSize ?? .max) < 8 * 1024 * 1024 else { return nil }
        return (file, mime)
    }
}
