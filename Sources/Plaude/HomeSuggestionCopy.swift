import Foundation

enum PromptCategory: String, CaseIterable, Identifiable {
    case write, learn, code, life, choice
    var id: String { rawValue }
    func title(locale: String) -> String {
        switch HomeCopy.Language(locale: locale) {
        case .chinese:
            switch self { case .write: "撰写"; case .learn: "学习"; case .code: "编程"; case .life: "日常生活"; case .choice: "Plaude 推荐" }
        case .english:
            switch self { case .write: "Write"; case .learn: "Learn"; case .code: "Code"; case .life: "Everyday life"; case .choice: "Explore" }
        case .japanese:
            switch self { case .write: "書く"; case .learn: "学ぶ"; case .code: "コード"; case .life: "暮らし"; case .choice: "よりみち" }
        }
    }
    var icon: String {
        switch self { case .write: "Edit"; case .learn: "GraduationCap"; case .code: "Code"; case .life: "CoffeeCup"; case .choice: "Lightbulb" }
    }
    // These are the actual requests sent when selected, not labels wrapped in a template.
    var chineseCandidates: [String] {
        switch self {
        case .write: ["帮我把这段话写得更顺", "帮我删掉文章里多余的话", "这段开头怎么写更合适？", "帮我给文章列个提纲", "帮我写封不生硬的邮件", "这段话会不会让人误会？", "把这份说明写得好懂一点", "帮我把想到的事写成故事", "给这篇文章想几个标题", "这句话还能怎么说？", "帮我保留原意，换一种写法", "读读这篇文章，说说哪里可以改"]
        case .learn: ["用一个日常例子解释这个概念", "先问我几题，看看我懂了多少", "这两个概念有什么区别？", "帮我把笔记整理成复习提纲", "从最基础的地方讲起", "这个结论是怎么推出来的？", "帮我安排一周的学习进度", "陪我做一道题，先别告诉我答案", "给我几道难度递增的练习题", "我这样理解对吗？", "把这段难懂的话讲明白", "顺着这个问题，还有什么值得学？"]
        case .code: ["帮我找出这段代码的问题", "这个报错是从哪里来的？", "先读代码，说说它在做什么", "帮我写个处理重复工作的脚本", "这两种写法，各适合什么情况？", "帮我给这段代码补上测试", "看看这个改动会影响哪些地方", "帮我理清这个项目的结构", "给这个功能列一份实现步骤", "这段代码还能写得更清楚吗？", "帮我整理项目的安装和使用说明", "和我一起做一个小工具"]
        case .life: ["帮我安排一个不太赶的周末", "列一份一周的菜谱和采购单", "这件事拿不定主意，帮我理一理", "帮我准备一场不太好开口的谈话", "一起回顾最近做过的几件事", "帮我把一个大目标拆成小事", "安排一次留有空闲的旅行", "帮我给家里人准备一份惊喜", "我想养成一个习惯，从哪儿开始？", "帮我理顺这周的安排", "为一场小聚会想几个点子", "帮我把待办事项分个先后"]
        case .choice: ["一起玩个文字游戏", "给我出一道有意思的谜题", "聊聊一个没有标准答案的问题", "讲一件有据可查的科学趣事", "从一件日常小事聊到它的来历", "有什么事情看似相近，其实不同？", "试着从相反的立场想一想", "一个老问题，还能怎么问？", "给我讲讲一件东西的由来", "随便选本书，聊聊值得读的地方", "从一个词，聊到它背后的故事", "一起想个周末能做完的小项目"]
        }
    }
}


extension PromptCategory {
    // Suggestions are runnable requests. Keep them useful; playfulness belongs mainly in Explore.
    func candidates(locale: String) -> [String] {
        switch HomeCopy.Language(locale: locale) {
        case .chinese: return chineseCandidates
        case .english:
            switch self {
            case .write: return [
                "Help this paragraph find its point.",
                "Trim this draft without losing my voice.",
                "Give this piece a stronger opening.",
                "Turn these scattered notes into an outline.",
                "Help me write an email that sounds like me.",
                "Does this message land the way I intend?",
                "Make these instructions easier to follow.",
                "Help me turn a real moment into a short story.",
                "Find a title that earns its place.",
                "Give me three ways to say this.",
                "Keep the meaning; change the rhythm.",
                "Read this draft and tell me where it loses you."
            ]
            case .learn: return [
                "Explain this with an everyday example.",
                "Quiz me to find the gaps in my understanding.",
                "Help me tell these two concepts apart.",
                "Turn my notes into a study guide.",
                "Start with the basics, then build up.",
                "Walk me through how this conclusion follows.",
                "Help me make a realistic study plan.",
                "Coach me through a problem without spoilers.",
                "Give me practice questions, one step harder each time.",
                "Check my understanding of this idea.",
                "Help me unpack this dense passage.",
                "What would be a good question to ask next?"
            ]
            case .code: return [
                "Help me track down this bug.",
                "Trace this error back to its source.",
                "Read this code and explain how it works.",
                "Help me automate one repetitive task.",
                "Compare these approaches and their tradeoffs.",
                "Add tests for the behavior that matters here.",
                "What could this change break?",
                "Help me find my way around this project.",
                "Break this feature into small implementation steps.",
                "Make this code easier to read.",
                "Help me write setup instructions that actually work.",
                "Let's build a small tool I can use today."
            ]
            case .life: return [
                "Plan a weekend with room to do nothing.",
                "Make a weekly meal plan and grocery list.",
                "Help me untangle a decision I'm stuck on.",
                "Help me rehearse a difficult conversation.",
                "Help me reflect on how this week went.",
                "Turn a big goal into small next steps.",
                "Plan a trip with breathing room.",
                "Help me plan a thoughtful surprise.",
                "Find a manageable first step for a new habit.",
                "Help me make sense of this week's schedule.",
                "Think of a few ideas for a small get-together.",
                "Help me give my to-do list some priorities."
            ]
            case .choice: return [
                "Let's play a word game with one odd rule.",
                "Give me a riddle. Keep the answer up your sleeve.",
                "Ask me a question with no tidy answer.",
                "Tell me a surprising science fact, with a source.",
                "Find the hidden history of an everyday object.",
                "What two things look alike but work differently?",
                "Help me make the strongest case for the other side.",
                "Turn a familiar question on its head.",
                "Explain an invention that took a wrong turn first.",
                "Pick a book and give me a reason to open it.",
                "Take one English idiom apart and tell its story.",
                "Dream up a tiny project for a rainy afternoon."
            ]
            }
        case .japanese:
            switch self {
            case .write: return [
                "この文章、言いたいことが伝わるように整えて",
                "自分らしさを残して、少し短くしたい",
                "つづきが読みたくなる書き出しを考えて",
                "ばらばらのメモから、文章の骨組みをつくって",
                "かたすぎない、失礼でもないメールを書きたい",
                "この言い方、意図と違って伝わらないかな？",
                "この説明を、初めての人にもわかるようにして",
                "日常の出来事を、短い物語にしてみたい",
                "内容にぴったりの見出しを一緒に考えて",
                "この一文、別の言い方を三つ見せて",
                "意味はそのまま、文章のリズムを整えて",
                "この下書き、読みにくいところを教えて"
            ]
            case .learn: return [
                "この考え方を、身近なたとえで教えて",
                "何問か出して、理解できているか確かめたい",
                "似ている二つの概念、どこが違うの？",
                "このノートを、復習しやすく整理して",
                "前提知識なしで、基本から教えて",
                "この結論になるまでを、一段ずつ説明して",
                "無理なく続けられる学習計画を立てたい",
                "答えはまだ内緒で、解く手がかりをちょうだい",
                "少しずつ難しくなる練習問題を出して",
                "こう理解したんだけど、合っている？",
                "この難しい一節を、かみくだいて教えて",
                "ここから先、どんな問いを立てられる？"
            ]
            case .code: return [
                "このコードの不具合を一緒に探して",
                "このエラー、どこから来ているんだろう？",
                "まずコードを読んで、しくみを説明して",
                "いつもの繰り返し作業を、自動化したい",
                "二つの実装方法、使いどころを比べて",
                "大事な動作を確かめるテストを追加したい",
                "この変更、ほかにどこへ影響しそう？",
                "このプロジェクトの見取り図をつくって",
                "この機能、小さな実装手順に分けて",
                "このコード、もっと読みやすくできる？",
                "迷わず使えるセットアップ手順を書きたい",
                "今日から使える小さな道具をつくろう"
            ]
            case .life: return [
                "予定を詰めすぎない週末を考えたい",
                "一週間の献立と買い物リストをつくって",
                "決めきれないことを、一緒に整理して",
                "切り出しにくい話、伝え方を練習したい",
                "今週のできごとを、ゆっくり振り返りたい",
                "大きな目標を、今日できることに分けて",
                "寄り道する余裕のある旅を計画したい",
                "身近な人が喜ぶ、小さなサプライズを考えて",
                "新しい習慣、まず何から始めよう？",
                "今週の予定に、少し余白をつくりたい",
                "気軽な集まりで楽しめることを考えて",
                "やることが多いから、順番を一緒に決めて"
            ]
            case .choice: return [
                "しりとりに、変わったルールをひとつ足そう",
                "答えはまだ内緒で、なぞなぞを出して",
                "正解がひとつじゃない問いを投げかけて",
                "出典つきで、へえと思える科学の話をして",
                "身近な道具の、意外な来歴を知りたい",
                "似ているけれど、しくみが違うものを教えて",
                "反対の立場から、この考えを見直してみたい",
                "いつもの問いを、裏返して考えてみよう",
                "失敗や偶然から生まれた発明の話をして",
                "一冊選んで、読んでみたくなる紹介をして",
                "ことわざをひとつ、その由来までたどろう",
                "雨の日の午後にできる、小さな遊びを考えて"
            ]
            }
        }
    }
}
