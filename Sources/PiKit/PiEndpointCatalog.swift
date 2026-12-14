import Foundation
import Darwin

/// Pi and direct Cuet connections use the same endpoint rules. Only models
/// created by this editor are offered for removal.
public enum PiEndpointCatalog {
    public enum Format: String, CaseIterable, Sendable {
        case chat = "openai-completions"
        case responses = "openai-responses"
        case messages = "anthropic-messages"
    }

    public struct CustomModel: Identifiable, Equatable, Sendable {
        public let id: String
        public let provider: String
        public let model: String
        public let baseURL: String
        public let format: Format
        public let supportsImages: Bool
        public let hasKey: Bool
    }

    public static func listCustomModels() -> [CustomModel] {
        let fm = FileManager.default
        let file = PiRuntime.agentDirectory.appendingPathComponent("models.json")
        guard fm.fileExists(atPath: file.path),
              file.resolvingSymlinksInPath().path == file.path,
              (try? fm.destinationOfSymbolicLink(atPath: file.path)) == nil,
              let data = try? Data(contentsOf: file),
              let document = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let providers = document["providers"] as? [String: Any] else { return [] }
        var items: [CustomModel] = []
        for provider in providers.keys.sorted() where provider.hasPrefix("custom-") {
            guard let entry = providers[provider] as? [String: Any],
                  let baseURL = entry["baseUrl"] as? String,
                  let rawAPI = entry["api"] as? String,
                  let format = Format(rawValue: rawAPI),
                  let models = entry["models"] as? [[String: Any]] else { continue }
            let rawKey = (entry["apiKey"] as? String) ?? ""
            let hasKey = !rawKey.isEmpty && rawKey != "local"
            for item in models {
                guard let modelID = item["id"] as? String, !modelID.isEmpty else { continue }
                let input = item["input"] as? [String] ?? []
                items.append(CustomModel(
                    id: provider + ":" + modelID,
                    provider: provider,
                    model: modelID,
                    baseURL: baseURL,
                    format: format,
                    supportsImages: input.contains("image"),
                    hasKey: hasKey
                ))
            }
        }
        var seen = Set<String>()
        return items.filter { seen.insert($0.id).inserted }
    }

    public static func isLocal(_ address: String) -> Bool {
        guard let host = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines))?.host else { return false }
        return ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host.lowercased())
    }

    public static func validated(format: Format, address: String, model: String, apiKey: String) throws
        -> (base: String, name: String, key: String, host: String) {
        var base = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let invalid = CharacterSet.controlCharacters.union(.whitespacesAndNewlines)
        guard !name.isEmpty, name != "unknown", name.count <= 256, name.rangeOfCharacter(from: invalid) == nil else {
            throw RPCError("请填写提供商给出的模型 ID。")
        }
        guard base.rangeOfCharacter(from: invalid) == nil, !base.contains("\\"),
              let url = URLComponents(string: base), let host = url.host?.lowercased(), !host.isEmpty,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              ["https", "http"].contains(url.scheme?.lowercased() ?? "") else {
            throw RPCError("请填写完整的接口地址，移除账号、查询参数和片段。")
        }
        let local = isLocal(base)
        guard url.scheme?.lowercased() == "https" || local else {
            throw RPCError("远程接口请使用 HTTPS。")
        }
        guard (!key.isEmpty || local), !key.hasPrefix("!"), key.rangeOfCharacter(from: invalid) == nil else {
            throw RPCError("请填写有效的 API Key，本机服务可留空。")
        }
        while base.hasSuffix("/") { base.removeLast() }
        let suffixes: [Format: String] = [.chat: "/chat/completions", .responses: "/responses", .messages: "/v1/messages"]
        for (kind, suffix) in suffixes where base.hasSuffix(suffix) {
            guard kind == format else { throw RPCError("接口地址与所选协议不匹配。") }
            base.removeLast(suffix.count)
        }
        if format == .messages, base.hasSuffix("/v1") { base.removeLast(3) }
        return (base, name, key, host)
    }

    public static func add(format: Format, address: String, model: String, apiKey: String, supportsImages: Bool? = nil) throws -> String {
        let (base, name, key, host) = try validated(format: format, address: address, model: model, apiKey: apiKey)
        let credential = key.isEmpty ? "local" : key
        do {
            try PiRuntime.prepareDirectories()
            let fm = FileManager.default, directory = PiRuntime.agentDirectory
            try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let file = directory.appendingPathComponent("models.json")
            let unreadable = RPCError("无法读取现有 models.json，请先检查配置文件。")
            guard file.resolvingSymlinksInPath().path == file.path,
                  (try? fm.destinationOfSymbolicLink(atPath: file.path)) == nil else { throw unreadable }
            func snapshot() throws -> Data? {
                if !fm.fileExists(atPath: file.path) { return nil }
                guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { throw unreadable }
                return try Data(contentsOf: file)
            }
            let old = try snapshot()
            typealias Object = [String: Any]
            guard var document = (try? JSONSerialization.jsonObject(with: old ?? Data("{}".utf8))) as? Object,
                  var providers = (document["providers"] ?? Object()) as? Object else { throw unreadable }
            let stem = "custom-" + host.replacingOccurrences(of: ":", with: "-")
            var provider = stem, index = 1
            while let existing = providers[provider] {
                if let item = existing as? Object, item["baseUrl"] as? String == base,
                   item["api"] as? String == format.rawValue, item["apiKey"] as? String == credential { break }
                index += 1
                provider = stem + "-" + String(index)
            }
            var entry = providers[provider] as? Object ?? ["baseUrl": base, "api": format.rawValue, "apiKey": credential]
            guard var models = (entry["models"] ?? [Object]()) as? [Object] else { throw unreadable }
            let identity = provider + ":" + name
            var modelEntry: Object = ["id": name, "name": name]
            if let supportsImages {
                modelEntry["input"] = supportsImages ? ["text", "image"] : ["text"]
            }
            if let existingIndex = models.firstIndex(where: { $0["id"] as? String == name }) {
                if supportsImages != nil {
                    models[existingIndex]["input"] = modelEntry["input"]
                } else {
                    return identity
                }
            } else {
                models.append(modelEntry)
            }
            entry["models"] = models
            providers[provider] = entry
            document["providers"] = providers
            let data = try JSONSerialization.data(withJSONObject: document, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            let temporary = directory.appendingPathComponent(".models-" + UUID().uuidString)
            let fd = open(temporary.path, O_CREAT | O_EXCL | O_WRONLY, 0o600)
            guard fd >= 0 else { throw RPCError("无法保存模型，请检查配置目录的写入权限。") }
            let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { try? fm.removeItem(at: temporary) }
            try output.write(contentsOf: data)
            try output.synchronize()
            try output.close()
            guard try snapshot() == old else { throw RPCError("配置已被修改，请重新连接后再试。") }
            guard rename(temporary.path, file.path) == 0 else { throw RPCError("无法保存模型，请检查配置目录的写入权限。") }
            return identity
        } catch let error as RPCError { throw error }
        catch { throw RPCError("无法保存模型，请检查配置目录的写入权限。") }
    }

    public static func remove(_ selected: CustomModel) throws {
        guard listCustomModels().contains(selected) else { throw RPCError("配置已被修改，请重新连接后再试。") }
        let provider = selected.provider, model = selected.model
        do {
            try PiRuntime.prepareDirectories()
            let fm = FileManager.default, directory = PiRuntime.agentDirectory
            let file = directory.appendingPathComponent("models.json")
            let unreadable = RPCError("无法读取现有 models.json，请先检查配置文件。")
            guard fm.fileExists(atPath: file.path),
                  file.resolvingSymlinksInPath().path == file.path,
                  (try? fm.destinationOfSymbolicLink(atPath: file.path)) == nil,
                  try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { return }
            let old = try Data(contentsOf: file)
            typealias Object = [String: Any]
            guard var document = (try? JSONSerialization.jsonObject(with: old)) as? Object,
                  var providers = document["providers"] as? Object,
                  var entry = providers[provider] as? Object,
                  var models = entry["models"] as? [Object] else { throw unreadable }
            let before = models.count
            models.removeAll { $0["id"] as? String == model }
            guard models.count != before else { return }
            // A provider can also own headers, aliases or overrides. Never
            // drop those when removing the last model from the editor.
            if models.isEmpty && Set(entry.keys).isSubset(of: ["baseUrl", "api", "apiKey", "models"]) {
                providers.removeValue(forKey: provider)
            } else {
                entry["models"] = models
                providers[provider] = entry
            }
            document["providers"] = providers
            let data = try JSONSerialization.data(withJSONObject: document, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            let temporary = directory.appendingPathComponent(".models-" + UUID().uuidString)
            let fd = open(temporary.path, O_CREAT | O_EXCL | O_WRONLY, 0o600)
            guard fd >= 0 else { throw RPCError("无法保存模型，请检查配置目录的写入权限。") }
            let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { try? fm.removeItem(at: temporary) }
            try output.write(contentsOf: data)
            try output.synchronize()
            try output.close()
            guard (try? Data(contentsOf: file)) == old else { throw RPCError("配置已被修改，请重新连接后再试。") }
            guard rename(temporary.path, file.path) == 0 else { throw RPCError("无法保存模型，请检查配置目录的写入权限。") }
        } catch let error as RPCError { throw error }
        catch { throw RPCError("无法保存模型，请检查配置目录的写入权限。") }
    }
}
