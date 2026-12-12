import Foundation
import PiKit

/// Projects the structured Codex receipt into the existing Bot tool detail.
enum BotCodexPresentation {
    static func detail(_ item: TranscriptItem, locale: String? = nil) -> String? {
        guard let receipt = item.botToolReceipt, receipt["tool"].string == "bot_codex_work" else { return nil }
        let response = receipt["text"].string
        let children = receipt["subagents"].array
        guard !children.isEmpty else { return response }

        let states: [String: String] = [
            "pendingInit": "待启动", "running": "进行中", "interrupted": "已中断", "completed": "已完成",
            "errored": "失败", "shutdown": "已关闭", "notFound": "未找到"
        ]
        let lines = children.prefix(16).compactMap { child -> String? in
            let id = child["threadId"].string
            guard !id.isEmpty else { return nil }
            let status = states[child["status"].string].map { InterfaceLanguage.text($0, locale: locale) }
            let label = String(id.suffix(8))
            let title = [label, status].compactMap { $0 }.joined(separator: " · ")
            let result = child["message"].string
            return result.isEmpty ? "- " + title : "- " + title + "\n\n" + result
        }
        guard !lines.isEmpty else { return response }
        let title = InterfaceLanguage.text("Codex 子代理", locale: locale)
        return [title + "\n\n" + lines.joined(separator: "\n\n"), response].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
}
