import Foundation
import AppKit

/// Run: swiftc Sources/Plaude/HomeCopy*.swift Sources/Plaude/HomeSuggestionCopy.swift Scripts/check-home-copy.swift -o /tmp/check-home-copy
@main
struct HomeCopyChecks {
    static func main() throws {
        precondition(HomeCopy.Language(locale: "en-GB") == .english)
        precondition(HomeCopy.Language(locale: "ja_JP") == .japanese)
        precondition(HomeCopy.Language(locale: "unknown") == .chinese)
        var total = 0
        var suggestionTotal = 0
        var botTotal = 0
        var report = "# 三语文案池核查\n\n每种语言 40 条随机候选、5 条固定状态提示，共 135 条。四个随机池均为日常、诗意各半。中文保留谐音；英文独立使用惯用语、双关和轻微冷幽默；日文独立使用节奏、留白和日常意象。\n\n自动检查语言、条数、比例、去重、长度、表情符号、占位文字宽度和跨语言随机选择。机器检查不替代语言编辑判断。宽度按 macOS 15pt 系统字体测量，实际界面另行检查。\n\n"
        for language in HomeCopy.Language.allCases {
            let catalog = HomeCopy.catalog(for: language.rawValue)
            let entries = catalog.pools.flatMap(\.entries) + catalog.fixedEntries
            total += entries.count
            precondition(catalog.pools.map { $0.entries.count } == [12, 12, 8, 8])
            precondition(entries.count == 45 && Set(entries.map(\.text)).count == 45, "Missing or duplicate copy: \(language)")
            for pool in catalog.pools {
                precondition(pool.entries.filter { $0.style == .everyday }.count * 2 == pool.entries.count,
                             "Everyday/poetic balance changed: \(language) / \(pool.name)")
            }
            for entry in entries {
                precondition(!entry.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !entry.text.contains("\n"))
                precondition(!entry.note.isEmpty)
                precondition(!entry.text.unicodeScalars.contains { $0.properties.isEmojiPresentation }, "Decorative emoji: \(entry.text)")
                switch language {
                case .chinese:
                    guard let pun = entry.pun?.reference else { preconditionFailure("Missing Chinese pun") }
                    precondition(entry.text.contains(pun.word) && pun.word != pun.original && !pun.reading.isEmpty)
                    let spoken = pun.word.applyingTransform(.mandarinToLatin, reverse: false)
                    let original = pun.original.applyingTransform(.mandarinToLatin, reverse: false)
                    precondition(spoken != nil && spoken == original, "Pronunciation mismatch: \(pun.word) / \(pun.original)")
                    precondition(entry.text.count <= (entry.text == catalog.codeRunning.text ? 18 : 12))
                case .english:
                    precondition(entry.pun == nil && entry.technique != .homophone)
                    precondition(entry.text.count <= 44 && !entry.text.unicodeScalars.contains(where: isCJK), "English copy too long or mixed: \(entry.text)")
                case .japanese:
                    precondition(entry.pun == nil && entry.technique != .homophone)
                    precondition(entry.text.count <= 24 && entry.text.unicodeScalars.contains { (0x3040...0x30ff).contains($0.value) }, "Japanese copy too long or missing kana: \(entry.text)")
                }
            }
            if language == .chinese {
                precondition(Set(entries.compactMap(\.pun)) == Set(HomeCopy.Pun.allCases), "Unused Chinese pun reference")
            }
            precondition(catalog.codeRunning.text.contains("↵") && catalog.codeRunning.text.contains("⌘↵"))
            let placeholders = catalog.codePrompts + catalog.chatPrompts + catalog.fixedEntries
            let width = placeholders.map { ($0.text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 15)]).width }.max()!
            precondition(width <= 360, "Placeholder too wide: \(language) / \(width)pt")
            report += "## \(language.rawValue)\n\n最长占位文字约 \(Int(ceil(width)))pt。\n\n"
            for pool in catalog.pools + [(name: "固定输入框状态", entries: catalog.fixedEntries)] {
                report += "### \(pool.name)\n\n| 文案 | 风格 | 手法 | 编辑说明 | 字数 |\n|---|---|---|---|---|\n"
                for entry in pool.entries {
                    report += "| \(entry.text) | \(entry.style == .poetic ? "诗意" : "日常") | \(entry.technique.rawValue) | \(entry.note) | \(entry.text.count) |\n"
                }
                report += "\n"
            }
            report += "### 快捷任务建议\n\n五类各 12 条；建议本身是点击后发出的真实请求。探索类按语言选择词语游戏、惯用语来历等话题，操作类优先清楚实用。\n\n"
            for category in PromptCategory.allCases {
                let candidates = category.candidates(locale: language.rawValue)
                precondition(candidates.count == 12 && Set(candidates).count == 12)
                suggestionTotal += candidates.count
                report += "**\(category.title(locale: language.rawValue))**\n\n"
                for text in candidates {
                    precondition(!text.isEmpty && !text.contains("\n") && !text.unicodeScalars.contains { $0.properties.isEmojiPresentation })
                    if language == .english { precondition(!text.unicodeScalars.contains(where: isCJK) && text.count <= 55, "Mixed or long English suggestion: \(text)") }
                    if language == .japanese { precondition(text.unicodeScalars.contains { (0x3040...0x30ff).contains($0.value) } && text.count <= 28, "Mixed or long Japanese suggestion: \(text)") }
                    report += "- \(text)\n"
                }
                report += "\n"
            }
        }

        report += "## Bot 职场语境\n\n首次组队与已有同事分池；短句使用当地职场表达，不与普通聊天共用口吻。\n\n"
        for language in HomeCopy.Language.allCases {
            for hasTeam in [false, true] {
                let entries = HomeCopy.botGreetings(hasTeam: hasTeam, locale: language.rawValue)
                precondition(entries.count >= 8 && Set(entries.map(\.text)).count == entries.count)
                botTotal += entries.count
                report += "### \(language.rawValue) / \(hasTeam ? "已有团队" : "首次组队")\n\n"
                for entry in entries {
                    let text = entry.text
                    precondition(!text.isEmpty && !text.contains("\n") && !text.unicodeScalars.contains { $0.properties.isEmojiPresentation })
                    if language == .chinese { precondition(text.count <= 22, "Long Bot greeting: \(text)") }
                    if language == .english { precondition(!text.unicodeScalars.contains(where: isCJK) && text.count <= 64) }
                    if language == .japanese { precondition(text.unicodeScalars.contains { (0x3040...0x30ff).contains($0.value) } && text.count <= 28) }
                    report += "- \(text)\n"
                }
                report += "\n"
            }
        }

        // Interleave locales and modes to catch accidentally shared repetition history.
        var greetings: [String: [String]] = [:]
        var prompts: [String: [String]] = [:]
        for _ in 0..<200 {
            for language in HomeCopy.Language.allCases {
                let catalog = HomeCopy.catalog(for: language.rawValue)
                for code in [false, true] {
                    let key = "\(language.rawValue)-\(code)"
                    let recentGreetings = greetings[key, default: []]
                    let recentPrompts = prompts[key, default: []]
                    let greeting = HomeCopy.greeting(code: code, locale: language.rawValue, excluding: recentGreetings.last ?? "")
                    let prompt = HomeCopy.prompt(code: code, locale: language.rawValue, excluding: recentPrompts.last ?? "")
                    precondition((code ? catalog.codeGreetings : catalog.chatGreetings).contains { $0.text == greeting })
                    precondition((code ? catalog.codePrompts : catalog.chatPrompts).contains { $0.text == prompt })
                    precondition(!recentGreetings.contains(greeting), "Greeting repeated within ten visits: \(key)")
                    precondition(!recentPrompts.contains(prompt), "Prompt repeated within three visits: \(key)")
                    greetings[key] = Array((recentGreetings + [greeting]).suffix(10))
                    prompts[key] = Array((recentPrompts + [prompt]).suffix(3))
                }
            }
        }
        report += "范围：首页问候、首页输入框、续聊、规划、运行中、原生编辑器默认提示，以及三语共 180 条快捷任务建议。切换语言即时刷新文案，语言与模式分别维护近期记录。用户草稿不属于文案池。\n"
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        try report.write(to: root.appendingPathComponent("Artifacts/home-copy-audit.md"), atomically: true, encoding: .utf8)
        print("PASS: \(total) copy entries + \(suggestionTotal) suggestions + \(botTotal) Bot greetings; balanced pools, language, length, emoji and placeholder widths checked; 1,200 interleaved greeting/prompt selections passed.")
    }

    static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        (0x3040...0x30ff).contains(scalar.value) || (0x3400...0x9fff).contains(scalar.value)
    }
}
