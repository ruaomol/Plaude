import Foundation

extension HomeCopy {
    /// A single line below the landing character. It never claims real work.
    static func botGreetings(hasTeam: Bool, locale: String) -> [Entry] {
        let phrases: [String]
        switch Language(locale: locale) {
        case .chinese:
            phrases = hasTeam ? [
                "搭子到齐，今天整点啥？", "先对齐一下，今天干啥？", "这波，主打一个协作。", "需求来了，搭子也有了。",
                "今天也要优雅收工。", "来个需求，大家盘一盘。", "先碰个头，争取早下班。", "开个小会，整件大事。",
                "今天的灵感，谁来接一下？", "今日份脑暴，搭子请就位。", "把事捋顺，把班下早。", "对齐颗粒度，顺便碰个头。",
                "这事儿，咱们组个局。", "有事一起扛，有班早点下。", "需求随便聊，奶茶各自带。", "上线碰个头，下班有盼头。",
                "项目可以大，会议尽量短。", "今天的 KPI：早点收工。", "先开个脑洞，再开个好头。", "这个需求，值得拉个群。",
                "灵感别憋着，拉搭子盘盘。", "带上想法，来工位唠唠。", "碰个头，把这事儿盘活。", "新搭档，新点子。"
            ] : [
                "先招个搭子，再聊 KPI。", "工位还空着，先招个同事。", "单打独斗？找个搭子吧。", "先把同事招了，饼慢慢画。",
                "今天，给自己配个搭子。", "一个好汉，也得有个搭子。", "招位同事，一起接招。", "别光画饼，先找个搭档。",
                "你的梦中情组，缺谁？", "组队这事，主打一个合拍。", "人手不够？先从一位开始。", "先找合拍的人，再盘靠谱的事。",
                "从一位同事，到一个小队。", "先组队，争取准点下班。", "团队的第一张工牌，给谁？", "给灵感招个合伙人。",
                "小队开张，先招一位。", "草台班子，也得有个搭子。", "给想法找位搭档。", "新搭档，等你来认识。"
            ]
        case .english:
            phrases = hasTeam ? [
                "Team up. Clock out.", "Let's circle back to a good idea.", "Big ideas. Small meetings.", "Put that idea in the group chat.",
                "Today's KPI: a clean clock-out.", "A little brainstorm before the coffee goes cold.", "New idea. Same good crew.", "What shall we make of today?"
            ] : [
                "Hire a teammate. Keep your lunch break.", "Your tiny dream team starts here.", "One idea. One open desk.", "Every group chat starts with someone.",
                "Find your partner in getting things done.", "First a teammate. Then the big plans.", "Good ideas deserve good company.", "Meet your first teammate."
            ]
        case .japanese:
            phrases = hasTeam ? [
                "定時退社へ、作戦会議。", "まずは壁打ち、会議は短め。", "その『いい感じに』、一緒に考えよう。", "今日のタスク、誰と組む？",
                "アイデア持参、コーヒーは各自。", "今日の目標、気持ちよく店じまい。", "ひとまず集まって、ひと工夫。", "新しい仲間、新しい発想。"
            ] : [
                "まずは採用、目指せ定時。", "理想のチーム、まず一人から。", "空いている席に、いい相棒を。", "ひとり部署に、仲間を迎えよう。",
                "大きな構想、小さなチームから。", "まずは相棒、それから作戦。", "いいアイデアに、いい仲間を。", "最初の仲間に、会いましょう。"
            ]
        }
        return phrases.map { Entry($0, .everyday, .invitation, "A brief invitation to meet or work with a teammate") }
    }
}
