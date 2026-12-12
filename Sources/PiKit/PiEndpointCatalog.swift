import Foundation
import Darwin

/// The Pi catalog is local to this edition. Only append a model to an
/// identical endpoint with identical credentials, never edit other providers.
public enum PiEndpointCatalog {
    public enum Format: String, CaseIterable, Sendable {
        case chat = "openai-completions"
        case responses = "openai-responses"
        case messages = "anthropic-messages"
    }

    public static func add(format: Format, address: String, model: String, apiKey: String) throws -> String {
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
        let local = ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host)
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
            if models.contains(where: { $0["id"] as? String == name }) { return identity }
            models.append(["id": name, "name": name])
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
}
