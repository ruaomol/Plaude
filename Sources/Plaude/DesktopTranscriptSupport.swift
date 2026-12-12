import Foundation
import PiKit

enum DesktopTranscriptSupport {
    static func text(_ value: String, maxBytes: Int) -> String {
        let scalars = String(decoding: value.utf8.prefix(maxBytes), as: UTF8.self).unicodeScalars
        return String(String.UnicodeScalarView(scalars.filter {
            $0 == "\n" || $0 == "\t" || ($0.value >= 32 && !(127...159).contains($0.value))
        }))
    }

    static let imageGenerationToolNames: Set<String> = ["image_generate", "codex_image_generation", "generate_image"]

    static func isImageGenerationTool(_ item: TranscriptItem) -> Bool {
        guard item.kind == .tool else { return false }
        if imageGenerationToolNames.contains(item.toolName) { return true }
        if AntigravityImageArtifacts.isImageGeneratorSubagent(item) { return true }
        if let ag = item.antigravityTool {
            let normalized = ag.name.lowercased().replacingOccurrences(of: "-", with: "_")
            return ["generate_image", "image_generate", "create_image"].contains(normalized)
        }
        return false
    }

    static func imageGenerationPath(_ item: TranscriptItem, native: JSON) -> String {
        if !native["path"].string.isEmpty { return native["path"].string }
        if !item.input["path"].string.isEmpty { return item.input["path"].string }
        if !item.toolFilePath.isEmpty { return item.toolFilePath }
        if let path = item.antigravityTool?.locations?.first(where: { location in
            let ext = URL(fileURLWithPath: location.path).pathExtension.lowercased()
            return ["png", "jpg", "jpeg", "webp", "gif"].contains(ext)
        })?.path {
            return path
        }
        return ""
    }

    static func trustedImageRoots(workspace: String) -> [URL] {
        var candidates: [String] = []
        if workspace.hasPrefix("/") { candidates.append(workspace) }
        let home = FileManager.default.homeDirectoryForCurrentUser
        candidates.append(home.appendingPathComponent(".codex/generated_images").path)
        var seen = Set<String>()
        return candidates.compactMap { raw in
            guard let root = outputRoot(raw),
                  PiRuntime.isExistingDirectory(root.path),
                  seen.insert(root.path).inserted else { return nil }
            return root
        }
    }

    static func requestedAspectRatio(from input: JSON, override: String? = nil) -> Double {
        let raw = [override ?? "", input["AspectRatio"].string, input["aspect_ratio"].string, input["aspectRatio"].string, input["size"].string]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .first { !$0.isEmpty } ?? ""
        let aliases = ["landscape": "16:9", "square": "1:1", "portrait": "9:16"]
        let normalized = (aliases[raw] ?? raw).replacingOccurrences(of: "×", with: ":").replacingOccurrences(of: "x", with: ":")
        let ratio = normalized.split(separator: ":").compactMap { Double($0) }
        let requested = ratio.count == 2 && ratio.allSatisfy { $0.isFinite && $0 > 0 } ? ratio[0] / ratio[1] : 4.0 / 3.0
        return max(0.25, min(4, requested))
    }

    static func outputRoot(_ workspace: String) -> URL? {
        guard workspace.hasPrefix("/") else { return nil }
        let registered = URL(fileURLWithPath: workspace).standardizedFileURL.path
        let canonical = SessionProjectPath.canonical(registered)
        guard canonical != "/", canonical == registered || canonical == systemPath(registered) else { return nil }
        return URL(fileURLWithPath: canonical, isDirectory: true)
    }

    static func systemPath(_ path: String) -> String {
        let alias = ["/var", "/tmp", "/etc"].contains { path == $0 || path.hasPrefix($0 + "/") }
        return alias ? "/private" + path : path
    }

}
