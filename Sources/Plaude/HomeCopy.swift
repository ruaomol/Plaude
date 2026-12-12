import Foundation

/// Independently written locale catalogues. Chinese keeps its homophones;
/// English and Japanese use their own idioms, rhythm and imagery.
enum HomeCopy {
    enum Style { case everyday, poetic }
    enum Language: String, CaseIterable {
        case chinese = "zh-CN", english = "en-US", japanese = "ja-JP"
        init(locale: String) {
            switch locale.replacingOccurrences(of: "_", with: "-").split(separator: "-").first?.lowercased() {
            case "en": self = .english
            case "ja": self = .japanese
            default: self = .chinese
            }
        }
    }
    enum Technique: String {
        case homophone, reference, idiom, doubleMeaning, understatement, rhythm, imagery, invitation, plain
    }

    enum Pun: CaseIterable {
        case immediately, success, horsepower, lead, hoof, dream, sail, keyboard
        case encounter, thanks, familiar, delight, freedom, yourself, affection, laughter, answer

        var reference: (word: String, original: String, reading: String) {
            switch self {
            case .immediately: return ("码上", "马上", "mǎ shàng")
            case .success: return ("码到成功", "马到成功", "mǎ dào chéng gōng")
            case .horsepower: return ("码力全开", "马力全开", "mǎ lì quán kāi")
            case .lead: return ("一码当先", "一马当先", "yī mǎ dāng xiān")
            case .hoof: return ("码蹄", "马蹄", "mǎ tí")
            case .dream: return ("以梦为码", "以梦为马", "yǐ mèng wéi mǎ")
            case .sail: return ("程风破浪", "乘风破浪", "chéng fēng pò làng")
            case .keyboard: return ("一键倾心", "一见倾心", "yī jiàn qīng xīn")
            case .encounter: return ("蟹逅", "邂逅", "xiè hòu")
            case .thanks: return ("蟹邀", "谢邀", "xiè yāo")
            case .familiar: return ("字来熟", "自来熟", "zì lái shú")
            case .delight: return ("字得其乐", "自得其乐", "zì dé qí lè")
            case .freedom: return ("字由", "自由", "zì yóu")
            case .yourself: return ("字己", "自己", "zì jǐ")
            case .affection: return ("一见倾新", "一见倾心", "yī jiàn qīng xīn")
            case .laughter: return ("谈笑风声", "谈笑风生", "tán xiào fēng shēng")
            case .answer: return ("答疑解获", "答疑解惑", "dá yí jiě huò")
            }
        }
    }

    struct Entry {
        let text: String
        let style: Style
        let pun: Pun?
        let technique: Technique
        let note: String

        init(_ text: String, _ style: Style, _ pun: Pun) {
            precondition(text.contains(pun.reference.word), "Copy must contain its declared pun")
            self.text = text; self.style = style; self.pun = pun
            technique = .homophone; note = "\(pun.reference.word) → \(pun.reference.original)"
        }
        init(_ text: String, _ style: Style, _ technique: Technique, _ note: String) {
            precondition(technique != .homophone && !note.isEmpty)
            self.text = text; self.style = style; self.technique = technique; self.note = note
            pun = nil
        }
    }

    struct Catalog {
        let codeGreetings: [Entry]
        let chatGreetings: [Entry]
        let codePrompts: [Entry]
        let chatPrompts: [Entry]
        let chatFollowUp: Entry
        let codePlanning: Entry
        let codeFollowUp: Entry
        let codeRunning: Entry
        let defaultPrompt: Entry
        var pools: [(name: String, entries: [Entry])] {
            [("Code 首页", codeGreetings), ("聊天首页", chatGreetings),
             ("Code 输入框", codePrompts), ("聊天输入框", chatPrompts)]
        }
        var fixedEntries: [Entry] {
            [chatFollowUp, codePlanning, codeFollowUp, codeRunning, defaultPrompt]
        }
    }

    static let codeGreetings: [Entry] = [
        .init("一码当先，开工。", .everyday, .lead),
        .init("需求就位，码力全开。", .everyday, .horsepower),
        .init("有新想法？码上试试。", .everyday, .immediately),
        .init("一起码到成功。", .everyday, .success),
        .init("写点字己喜欢的。", .everyday, .yourself),
        .init("蟹邀，今天写什么？", .everyday, .thanks),
        .init("春风过，码蹄轻。", .poetic, .hoof),
        .init("以梦为码，落笔生花。", .poetic, .dream),
        .init("程风破浪，行间见光。", .poetic, .sail),
        .init("一键倾心，满屏春色。", .poetic, .keyboard),
        .init("蟹逅灵光，落字成章。", .poetic, .encounter),
        .init("星河在望，码上启程。", .poetic, .immediately)
    ]

    static let chatGreetings: [Entry] = [
        .init("我是字来熟，随便聊。", .everyday, .familiar),
        .init("蟹邀，坐下聊聊。", .everyday, .thanks),
        .init("字由发挥，随便聊。", .everyday, .freedom),
        .init("一起答疑解获。", .everyday, .answer),
        .init("聊聊字己的近况？", .everyday, .yourself),
        .init("谈笑风声，说点新鲜事。", .everyday, .laughter),
        .init("蟹逅月色，闲话人间。", .poetic, .encounter),
        .init("一见倾新，旧日生花。", .poetic, .affection),
        .init("字得其乐，茶暖话长。", .poetic, .delight),
        .init("清风入怀，心有字由。", .poetic, .freedom),
        .init("谈笑风声，日子有光。", .poetic, .laughter),
        .init("与字己对坐，听花开。", .poetic, .yourself)
    ]

    static let codePrompts: [Entry] = [
        .init("说说需求，码上动手。", .everyday, .immediately),
        .init("贴个报错，码到成功。", .everyday, .success),
        .init("改点什么？一码当先。", .everyday, .lead),
        .init("写个新工具，码力全开。", .everyday, .horsepower),
        .init("以梦为码，写下蓝图。", .poetic, .dream),
        .init("一键倾心，落笔成梦。", .poetic, .keyboard),
        .init("循着码蹄，写下一程。", .poetic, .hoof),
        .init("程风破浪，写向远方。", .poetic, .sail)
    ]

    static let chatPrompts: [Entry] = [
        .init("字由提问，想到就说。", .everyday, .freedom),
        .init("先说说字己吧。", .everyday, .yourself),
        .init("写下问题，答疑解获。", .everyday, .answer),
        .init("蟹邀，分享件小事？", .everyday, .thanks),
        .init("留几行给字己，记晴雨。", .poetic, .yourself),
        .init("蟹逅此页，心事成句。", .poetic, .encounter),
        .init("谈笑风声，写点日常。", .poetic, .laughter),
        .init("字得其乐，落笔此刻。", .poetic, .delight)
    ]

    // Fixed editor states belong to the same audited inventory as the pools.
    static let chatFollowUp = Entry("字由续聊，想到就说。", .everyday, .freedom)
    static let codePlanning = Entry("先说思路，码上规划。", .everyday, .immediately)
    static let codeFollowUp = Entry("下一步，码上接着改。", .everyday, .immediately)
    static let codeRunning = Entry("码上补充：↵发送，⌘↵排队", .everyday, .immediately)
    static let defaultPrompt = Entry("字由写点什么。", .everyday, .freedom)

    static var pools: [(name: String, entries: [Entry])] {
        [("Code 首页", codeGreetings), ("聊天首页", chatGreetings),
         ("Code 输入框", codePrompts), ("聊天输入框", chatPrompts)]
    }
    static var fixedEntries: [Entry] {
        [chatFollowUp, codePlanning, codeFollowUp, codeRunning, defaultPrompt]
    }

    static let chineseCatalog = Catalog(codeGreetings: codeGreetings, chatGreetings: chatGreetings,
        codePrompts: codePrompts, chatPrompts: chatPrompts, chatFollowUp: chatFollowUp,
        codePlanning: codePlanning, codeFollowUp: codeFollowUp, codeRunning: codeRunning, defaultPrompt: defaultPrompt)

    static func catalog(for locale: String) -> Catalog {
        switch Language(locale: locale) {
        case .chinese: chineseCatalog
        case .english: englishCatalog
        case .japanese: japaneseCatalog
        }
    }
    private struct SelectionKey: Hashable { let language: Language; let code: Bool }
    private static var recentGreetings: [SelectionKey: [String]] = [:]
    private static var recentPrompts: [SelectionKey: [String]] = [:]
    private struct BotSelectionKey: Hashable { let language: Language; let hasTeam: Bool }
    private static var recentBotGreetings: [BotSelectionKey: [String]] = [:]
    private static func pick(_ entries: [Entry], excluding previous: String, recent: inout [String], window: Int) -> String {
        let phrases = entries.map(\.text)
        let fresh = phrases.filter { $0 != previous && !recent.contains($0) }
        let result = (fresh.isEmpty ? phrases.filter { $0 != previous } : fresh).randomElement() ?? phrases[0]
        recent.append(result); recent = Array(recent.suffix(window))
        return result
    }
    static func greeting(code: Bool, locale: String, excluding previous: String = "") -> String {
        let catalog = catalog(for: locale), key = SelectionKey(language: Language(locale: locale), code: code)
        return pick(code ? catalog.codeGreetings : catalog.chatGreetings, excluding: previous,
                    recent: &recentGreetings[key, default: []], window: 10)
    }
    static func prompt(code: Bool, locale: String, excluding previous: String = "") -> String {
        let catalog = catalog(for: locale), key = SelectionKey(language: Language(locale: locale), code: code)
        return pick(code ? catalog.codePrompts : catalog.chatPrompts, excluding: previous,
                    recent: &recentPrompts[key, default: []], window: 3)
    }
    static func botGreeting(hasTeam: Bool, locale: String, excluding previous: String = "") -> String {
        let key = BotSelectionKey(language: Language(locale: locale), hasTeam: hasTeam)
        return pick(botGreetings(hasTeam: hasTeam, locale: locale), excluding: previous,
                    recent: &recentBotGreetings[key, default: []], window: 4)
    }
}
