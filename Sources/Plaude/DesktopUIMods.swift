import SwiftUI
import AppKit
import CryptoKit
import PiKit

struct DesktopUIMod: Codable, Identifiable {
    var id: String, name: String, description: String, source: String
    var builtin = false
    var revision: String { SHA256.hash(data: Data(source.utf8)).map { String(format: "%02x", $0) }.joined() }
    static func read(_ folder: URL, builtin: Bool = false) throws -> Self {
        let root = folder.standardizedFileURL.resolvingSymlinksInPath()
        func file(_ path: String) throws -> Data {
            let url = root.appendingPathComponent(path).standardizedFileURL
            guard url.path.hasPrefix(root.path + "/"), url.resolvingSymlinksInPath() == url else { throw RPCError("模组文件路径无效。") }
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values.isRegularFile == true, (values.fileSize ?? .max) <= 256 * 1024 else { throw RPCError("模组文件过大或类型不受支持。") }
            return try Data(contentsOf: url)
        }
        let manifest = try JSONDecoder().decode(JSON.self, from: file(".claude-plugin/plugin.json"))
        let hooks = try JSONDecoder().decode(JSON.self, from: file("hooks/hooks.json"))
        guard hooks["modules"].array.count == 1 else { throw RPCError("界面模组需要一个独立的 JavaScript 入口。") }
        let module = hooks["modules"].array[0].string
        guard ["js", "mjs"].contains(URL(fileURLWithPath: module).pathExtension), !module.hasPrefix("/"), !module.split(separator: "/").contains("..") else { throw RPCError("请选择单文件 JavaScript 界面模组。") }
        let id = manifest["name"].string
        guard id.range(of: "^[a-z][a-z0-9-]{0,63}$", options: .regularExpression) != nil,
              let source = String(data: try file("hooks/" + module), encoding: .utf8), !source.isEmpty else { throw RPCError("模组名称或源码无效。") }
        let name = manifest["displayName"].string.isEmpty ? id:manifest["displayName"].string
        return .init(id: id, name: String(name.prefix(120)), description: String(manifest["description"].string.prefix(500)), source: source, builtin: builtin)
    }
    static var bundled: [Self] {
        let source = PlaudeEdition.resourceRoot.appendingPathComponent("Resources/DesktopMods")
        let packaged = Bundle.main.resourceURL!.appendingPathComponent("DesktopMods")
        let root = FileManager.default.fileExists(atPath: packaged.path) ? packaged:source
        return ["usage", "work-progress"].compactMap { try? read(root.appendingPathComponent($0), builtin: true) }
    }
    static func directory(profile: String) -> URL {
        let key = SHA256.hash(data: Data(profile.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        return PiRuntime.root.appendingPathComponent("UI-Mods/" + key)
    }
}

struct DesktopModsView: View {
    @EnvironmentObject var store: AppStore
    var manager = false
    private var snapshot: [String: Any] {
        let used = store.lastContextReport.map(ContextUsageSnapshot.init)?.used ?? store.transcript.usedTokens
        let maximum = store.lastContextReport.map(ContextUsageSnapshot.init)?.maximum ?? store.transcript.contextSize
        var result: [String: Any] = ["scene": "mods", "sessionID": store.sessionID ?? "", "profile": store.profile,
            "locale": store.interfaceLocale, "manager": manager, "workspace": store.workspace, "model": store.currentModelID,
            "running": store.isRunning || store.workSessionRunning(store.sessionID), "turns": store.transcript.items.filter(\.isDialogueBoundary).count,
            "usage": ["context": ["tokens": used, "window": maximum, "percent": maximum > 0 ? Double(used) / Double(maximum) * 100:0]],
            "mods": store.desktopUIMods.map { ["id": $0.id, "name": $0.builtin ? InterfaceLanguage.text($0.name, locale: store.interfaceLocale):$0.name, "description": $0.builtin ? InterfaceLanguage.text($0.description, locale: store.interfaceLocale):$0.description, "source": manager ? "":$0.source, "revision": $0.revision, "enabled": store.desktopModEnabled($0.id)] as [String: Any] }]
        result["agents"] = store.workSessions.filter { $0["parentID"].string == store.sessionID }.map { ["id": $0["sessionID"].string, "title": $0["title"].string, "status": $0["status"].string] }
        result["stores"] = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(store.desktopModStores))) ?? [:]
        result["acks"] = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(store.desktopModAcknowledgements))) ?? []
        result["error"] = store.desktopModError
        return result
    }
    var body: some View {
        let profile = store.profile, session = store.sessionID
        CodePanelWebSurface(snapshot: snapshot, onAction: { action, value in
            guard store.profile == profile, store.sessionID == session else { return }
            store.handleDesktopModAction(action, value: value, manager: manager)
        }, desktopReference: true, modsReference: true)
        .task(id: store.profile) { store.refreshDesktopMods() }
        .accessibilityIdentifier(manager ? "code.ui-mods-manager":"code.ui-mods-band")
    }
}
