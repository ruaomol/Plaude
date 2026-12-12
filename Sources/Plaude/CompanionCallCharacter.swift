import PiKit
import Foundation

enum CompanionCallCharacter: String, Codable, Sendable {
    case iroha, yukino, yui

    /// Kept only as a decoding shell for old records. New Pi calls expose no
    /// alternate personas and always resolve to the built-in little crab.
    static var allCases: [Self] { [] }
    init?(rawValue: String) { return nil }

    var displayName: String {
        switch self {
        case .iroha: "一色彩羽"
        case .yukino: "雪之下雪乃"
        case .yui: "由比滨结衣"
        }
    }

    func artwork(_ asset: String) -> URL {
        let directory: String
        switch self {
        case .iroha: directory = "IrohaUniform"
        case .yukino: directory = "YukinoUniform"
        case .yui: directory = "YuiUniform"
        }
        let source = PlaudeEdition.resourceRoot
            .appendingPathComponent("Design/ClawdSkins/\(directory)/assets")
        let bundled = Bundle.main.resourceURL?.appendingPathComponent("ClawdSkins/\(directory)/\(asset)")
        let urls = [bundled, source.appendingPathComponent(asset)].compactMap { $0 }
        return urls.first { FileManager.default.fileExists(atPath: $0.path) }
            ?? ClawdAssets.directory.appendingPathComponent(asset)
    }

    static var launchSelection: Self? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let flag = arguments.firstIndex(of: "--companion-call-character"),
              arguments.indices.contains(flag + 1) else { return nil }
        return Self(rawValue: arguments[flag + 1])
    }
}
