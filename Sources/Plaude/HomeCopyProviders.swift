import Foundation

extension HomeCopy {
    enum ProviderCopyKind: Hashable {
        case codex
        case antigravity
    }

    private struct ProviderSelectionKey: Hashable {
        let language: Language
        let provider: ProviderCopyKind
    }

    private static var recentProviderGreetings: [ProviderSelectionKey: [String]] = [:]
    private static var recentProviderPrompts: [ProviderSelectionKey: [String]] = [:]

    /// Rich provider-specific home greetings for Codex and Antigravity.
    /// Codex templates may include `{project}` which resolves to the active
    /// workspace folder name (or "Plaude" when no folder is selected).
    static func providerGreetings(for provider: ProviderCopyKind, locale: String) -> [Entry] {
        let phrases: [String]
        switch (provider, Language(locale: locale)) {
        case (.codex, .chinese):
            phrases = [
                "你想让我在 {project} 中构建什么？",
                "在 {project} 里，今天先攻克哪一块？",
                "{project} 已就绪，今天先写哪一笔？",
                "代码、终端与测试都在位，接下来改什么？",
                "把难题交给 {project}，我们一步步拆解。",
                "准备好了，今天给 {project} 添点什么新能力？",
                "从一条命令到一次重构，{project} 随时待命。",
                "灵感在云端，代码落本地——现在开工？",
                "想在 {project} 里查清什么，或直接动手？",
                "分支安静，终端待命，说说今天的任务。",
                "是时候让 {project} 跑得更快、更稳了。",
                "有 Bug 要抓，还是有新模块要起飞？",
                "多线并行还是专注深挖？交给我来拆解。",
                "在 {project} 里，下一行好代码从哪开始？",
                "把想法丢进来，剩下的交给 Codex 落地。",
                "今天想把 {project} 打磨成什么样子？"
            ]
        case (.codex, .english):
            phrases = [
                "What should we build in {project}?",
                "Where do we start in {project} today?",
                "{project} is ready — what's first on the bench?",
                "Terminal, tests, and repo ready. What's the task?",
                "Drop a tough problem in {project} and let's crack it.",
                "Ready to ship something new in {project}?",
                "From quick fix to full refactor — what's next?",
                "Cloud speed, local precision. What are we coding?",
                "Bug hunt or new feature in {project} today?",
                "Clean tree, quiet terminal. Point me at the goal.",
                "Let's make {project} faster and sharper today.",
                "Hand over the spec — Codex will take it from here."
            ]
        case (.codex, .japanese):
            phrases = [
                "{project} で何を作りましょうか？",
                "今日は {project} のどこから手を付けますか？",
                "{project} の準備は万端です。次の一手は？",
                "コードも端末も待機中。何を片付けますか？",
                "{project} の難題、一緒に分解して進めましょう。",
                "今日は {project} にどんな機能を加えますか？",
                "小さな修正から大改修まで、すぐ動けます。",
                "バグ退治でも新設計でも、{project} で始めましょう。",
                "ブランチは静かです。今日のタスクをどうぞ。",
                "{project} をさらに速く、堅牢に仕上げましょう。",
                "方針だけ伝えてください。実装と検証まで運びます。",
                "今日の {project}、最初の一行はどこから？"
            ]
        case (.antigravity, .chinese):
            phrases = [
                "嗨，Plaude，今天想构建什么？",
                "很高兴见到你，Plaude。接下来做什么？",
                "失重起飞，Plaude，把下一个想法变成现实。",
                "Plaude，今天想探索哪条新的技术航线？",
                "卸下重力，Plaude，这次想造点什么？",
                "棱镜已对焦，Plaude，说说今天的灵感。",
                "欢迎回来，Plaude。从哪一个点子开始？",
                "Plaude，轻装上阵，今天搞定哪件事？",
                "多模型引擎已就位，Plaude，准备去哪？",
                "嗨，Plaude，今天有想立刻验证的脑洞吗？",
                "让复杂变轻盈——Plaude，下一步做什么？",
                "新的一页，Plaude，把最想做的写下来。",
                "Plaude，今天搭原型、修细节，还是推倒重来？",
                "灵感不设限，Plaude，先点亮哪一束光？",
                "一切就绪，Plaude，随时进入心流状态。",
                "嗨，Plaude，把最棘手的想法抛过来吧。"
            ]
        case (.antigravity, .english):
            phrases = [
                "Hi Plaude, what shall we build today?",
                "Good to see you, Plaude. What's next?",
                "Zero gravity, Plaude — let's turn an idea real.",
                "Plaude, which new horizon are we exploring today?",
                "Prism locked in, Plaude. What's sparking today?",
                "Welcome back, Plaude. Where should we lift off?",
                "Plaude, travel light — what are we solving first?",
                "Multi-model engines ready, Plaude. Pick a direction.",
                "Got a bold prototype in mind, Plaude?",
                "Make the hard part feel effortless, Plaude.",
                "Fresh canvas, Plaude. What do you want to create?",
                "Prototype, polish, or rethink from scratch, Plaude?"
            ]
        case (.antigravity, .japanese):
            phrases = [
                "やあ Plaude、今日は何を作りましょうか？",
                "おかえりなさい、Plaude。次は何をしますか？",
                "重力を外して、Plaude。次の発想を形にしよう。",
                "Plaude、今日はどんな航路をひらきますか？",
                "プリズム照準完了、Plaude。ひらめきをどうぞ。",
                "ようこそ、Plaude。どのアイデアから始めますか？",
                "Plaude、軽やかにいきましょう。最初の一手は？",
                "マルチモデル待機中、Plaude。どこへ向かいますか？",
                "Plaude、すぐ試したいアイデアはありますか？",
                "複雑さを軽やかに。Plaude、次は何を創りますか？",
                "新しいページです、Plaude。一番作りたいものを。",
                "試作でも磨き込みでも、Plaude、今すぐ始めよう。"
            ]
        }
        return phrases.map { Entry($0, .everyday, .invitation, "Provider-specific Code home greeting") }
    }

    /// Rich provider-specific composer placeholder pools for Codex and Antigravity.
    static func providerPrompts(for provider: ProviderCopyKind, locale: String) -> [Entry] {
        let phrases: [String]
        switch (provider, Language(locale: locale)) {
        case (.codex, .chinese):
            phrases = [
                "描述任务或粘贴报错，Codex 立即着手处理。",
                "交给终端与子代理，直接说你想实现什么。",
                "贴一段日志、堆栈或需求，马上开始排查。",
                "想重构哪段代码，或补哪组测试？",
                "说清目标，代码、命令与验证一步到位。",
                "新功能、修 Bug 还是架构梳理，直接开讲。",
                "丢一个文件路径或思路，剩下的我来查。",
                "需要并行调研或批量改动？说一声就行。",
                "输入需求，让改动带着测试一起落地。",
                "从第一行代码开始，今天做点硬核的。"
            ]
        case (.codex, .english):
            phrases = [
                "Describe a task or paste an error for Codex.",
                "Share the goal — code, shell, and tests in one loop.",
                "Paste a stack trace or diff to start debugging.",
                "Which module are we refactoring or testing next?",
                "Drop a file path or rough spec to get moving.",
                "Need parallel research or batch edits? Just ask.",
                "Describe the change — ship it verified.",
                "New feature, bug fix, or cleanup? Start here."
            ]
        case (.codex, .japanese):
            phrases = [
                "タスクやエラーを貼ってください。すぐ着手します。",
                "コード・端末・テストまで一貫して進めます。",
                "ログやスタックトレースを貼って原因を追おう。",
                "どのモジュールを改修・テストしますか？",
                "ファイルパスか要件を投げれば調査を始めます。",
                "並列調査や一括修正もそのまま指示できます。",
                "目的を伝えれば、検証付きで仕上げます。",
                "新機能・バグ修正・設計整理、ここからどうぞ。"
            ]
        case (.antigravity, .chinese):
            phrases = [
                "写下任何灵感，让 Antigravity 帮你加速落地。",
                "丢一个构想、报错或草图，立刻开始构建。",
                "跨文件重构、原型搭建或方案推演，尽管开口。",
                "今天想试试哪个新点子？直接说出来。",
                "粘贴上下文或代码片段，我们一起往下推。",
                "从模糊想法到可运行成品，先说第一步。",
                "想换个思路解题？把问题交给棱镜拆解。",
                "描述你想要的体验，细节交给我来补全。",
                "需要快速探索多套实现方案？现在开始。",
                "轻装出发，告诉我接下来要创造什么。"
            ]
        case (.antigravity, .english):
            phrases = [
                "Drop any spark — Antigravity will lift it off.",
                "Share an idea, error, or sketch to start building.",
                "Cross-file refactors, prototypes, or deep design.",
                "What new idea do you want to test right now?",
                "Paste context or code and let's push it forward.",
                "From rough hunch to working build — start here.",
                "Describe the experience you want; I'll fill in the rest.",
                "Ready to explore multiple approaches? Begin here."
            ]
        case (.antigravity, .japanese):
            phrases = [
                "ひらめきを書けば、Antigravity が形にします。",
                "構想・エラー・下書き、そのまま投げてください。",
                "複数ファイルの改修も試作も軽やかに進めます。",
                "今すぐ試してみたいアイデアは何ですか？",
                "コードや背景を貼って、次のステップへ進もう。",
                "ぼんやりした案から動くものへ、最初の一歩を。",
                "理想の体験を教えてください。細部まで組みます。",
                "別アプローチを素早く試すなら、ここから。"
            ]
        }
        return phrases.map { Entry($0, .everyday, .invitation, "Provider-specific Code composer prompt") }
    }

    static func providerGreeting(for provider: ProviderCopyKind, locale: String, excluding previous: String = "") -> String {
        let key = ProviderSelectionKey(language: Language(locale: locale), provider: provider)
        let entries = providerGreetings(for: provider, locale: locale)
        let phrases = entries.map(\.text)
        var recent = recentProviderGreetings[key, default: []]
        let fresh = phrases.filter { $0 != previous && !recent.contains($0) }
        let result = (fresh.isEmpty ? phrases.filter { $0 != previous } : fresh).randomElement() ?? phrases[0]
        recent.append(result)
        recentProviderGreetings[key] = Array(recent.suffix(min(10, max(1, phrases.count - 1))))
        return result
    }

    static func providerPrompt(for provider: ProviderCopyKind, locale: String, excluding previous: String = "") -> String {
        let key = ProviderSelectionKey(language: Language(locale: locale), provider: provider)
        let entries = providerPrompts(for: provider, locale: locale)
        let phrases = entries.map(\.text)
        var recent = recentProviderPrompts[key, default: []]
        let fresh = phrases.filter { $0 != previous && !recent.contains($0) }
        let result = (fresh.isEmpty ? phrases.filter { $0 != previous } : fresh).randomElement() ?? phrases[0]
        recent.append(result)
        recentProviderPrompts[key] = Array(recent.suffix(min(5, max(1, phrases.count - 1))))
        return result
    }
}
