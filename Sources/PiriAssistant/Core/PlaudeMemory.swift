import Foundation
import SwiftUI

/// Assistant facts are independent of Notes, Bot profiles and saved conversations.
/// All entry points commit on the main actor after checking the originating turn.
@MainActor package final class PlaudeMemory: ObservableObject {
    package struct Fact: Codable, Identifiable, Equatable {
        package let id: UUID
        package let text: String
        let recorded: Date
    }

    package static let shared = PlaudeMemory()
    @Published package private(set) var facts: [Fact] = []
    @Published package private(set) var error: String?
    private var file: URL?
    private var readable = false

    func load(directory: URL) {
        let next = directory.appending(path: "memory.json")
        file = next
        facts = []
        readable = false
        do {
            if FileManager.default.fileExists(atPath: next.path) {
                let data = try Data(contentsOf: next)
                facts = try JSONDecoder().decode([Fact].self, from: data)
            }
            readable = true
            error = nil
        } catch {
            self.error = "无法读取助手记忆，已保留原文件。"
        }
    }

    @discardableResult
    package func remove(_ id: UUID) -> Bool {
        guard facts.contains(where: { $0.id == id }) else { return false }
        return persist(facts.filter { $0.id != id })
    }

    private func persist(_ next: [Fact]) -> Bool {
        guard let file, readable else { return false }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let data = try JSONEncoder().encode(next)
            try data.write(to: file, options: .atomic)
            facts = next
            error = nil
            return true
        } catch {
            self.error = "保存失败，请检查本机存储空间和文件权限。"
            return false
        }
    }

    func handle(_ args: [String: Any], valid: () -> Bool) -> PiToolResult {
        guard valid(), !Task.isCancelled else { return .init(text: "请求已过期。", ok: false) }
        guard readable else { return .init(text: error ?? "尚未载入助手记忆。", ok: false) }
        let text = (args["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let id = (args["id"] as? String).flatMap(UUID.init(uuidString:))
        let matches: [Fact]
        let status: String
        switch args["action"] as? String {
        case "search":
            let query = String((args["query"] as? String ?? "").prefix(250)).trimmingCharacters(in: .whitespacesAndNewlines)
            matches = query.isEmpty ? Array(facts.prefix(5)) : PiriNotes.rankLocalFacts(query, facts: facts)
            status = matches.isEmpty ? "未找到相关记忆" : "已找到"
        case "save", "replace":
            guard !text.isEmpty, text.count <= 1024 else { return .init(text: "请提供一句简短的事实。", ok: false) }
            let replacing = args["action"] as? String == "replace"
            guard !replacing || (id != nil && facts.contains(where: { $0.id == id })) else {
                return .init(text: "原记忆已变化，请重新查询。", ok: false)
            }
            let fact = Fact(id: UUID(), text: text, recorded: Date())
            let next = [fact] + facts.filter { (!replacing || $0.id != id) && $0.text != text }
            guard next.count <= 500 else { return .init(text: "记忆已满，请先在助手设置中整理。", ok: false) }
            guard valid(), persist(next) else { return .init(text: error ?? "写入未完成。", ok: false) }
            matches = [fact]
            status = replacing ? "已更新" : "已记住"
        case "forget":
            guard let id, valid(), remove(id) else { return .init(text: error ?? "未找到指定记忆。", ok: false) }
            return .init(text: "已删除指定记忆。")
        default:
            return .init(text: "无法识别记忆操作。", ok: false)
        }
        let data = (try? JSONEncoder().encode(matches)) ?? Data()
        let rows = matches.prefix(3).map { PiriReplyCard.Schedule.Item(title: String($0.text.prefix(72)), subtitle: "") }
        return .init(text: status + "\n" + String(decoding: data, as: UTF8.self),
                     replyCard: .schedule(.init(kind: .memory, status: status, items: rows, hasMore: matches.count > rows.count)))
    }
}
