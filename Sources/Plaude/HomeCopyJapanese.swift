import Foundation

extension HomeCopy {
    // Japanese uses pauses, light repetition and everyday imagery, not forced dajare.
    static let japaneseCatalog = Catalog(
        codeGreetings: [
            .init("さて、ひと工夫してみましょう。", .everyday, .invitation, "用さて和ひと工夫自然进入工作，不用热血口号。"),
            .init("つくりかけから、どうぞ。", .everyday, .invitation, "つくりかけ接纳半成品，语气轻而具体。"),
            .init("「あとで直す」を、今日ひとつ。", .everyday, .understatement, "借开发者熟悉的待修事项做一点克制的会心幽默。"),
            .init("まず一歩。まず一行。", .everyday, .rhythm, "重复まず，把开始行动和写下一行并置。"),
            .init("ひとまず、ひとつ動かそう。", .everyday, .rhythm, "ひとまず／ひとつ形成自然节拍，强调小步尝试。"),
            .init("動かないところが、手がかり。", .everyday, .understatement, "把不工作之处重新看成线索，不嘲笑用户或报错。"),
            .init("ひらめきに、実行ボタンを。", .poetic, .imagery, "为灵感安上运行按钮，让意象留在开发语境。"),
            .init("余白から、次の一行へ。", .poetic, .imagery, "用余白和一行呈现从构思到落笔。"),
            .init("絡まった糸を、一本ずつ。", .poetic, .imagery, "解线团对应梳理复杂逻辑，保持从容。"),
            .init("小さな差分に、新しい景色。", .poetic, .doubleMeaning, "差分是技术词，也成为改变视角的画面。"),
            .init("頭の中の地図を、動く道具に。", .poetic, .imagery, "把抽象构想带向可用的工具。"),
            .init("点だったアイデアを、線に。", .poetic, .imagery, "点变成线，呼应构建思路与连接逻辑。")
        ],
        chatGreetings: [
            .init("今日は、どの話から？", .everyday, .invitation, "自然的日常开场，不预设用户目的。"),
            .init("話のタネ、ひとつどうぞ。", .everyday, .idiom, "用日语自然的話のタネ，把话题写成一粒种子。"),
            .init("ひと息ついて、ひとこと。", .everyday, .rhythm, "ひと息／ひとこと的节奏带来轻巧感。"),
            .init("まとまる前の話、歓迎です。", .everyday, .invitation, "欢迎尚未整理好的想法，避免要求完整提问。"),
            .init("結論は、あとからでも。", .everyday, .understatement, "留一句不急着下结论的余地。"),
            .init("脱線も、会話のうち。", .everyday, .understatement, "把跑题轻轻纳入会话，不依靠错别字或硬谐音。"),
            .init("ことばの窓を、少しひらいて。", .poetic, .imagery, "用窗与少し创造轻量的开口邀请。"),
            .init("余白に、ひとつ話を。", .poetic, .imagery, "短句和停顿给日常对话留下空间。"),
            .init("ひらめきは、寄り道の途中で。", .poetic, .imagery, "用寄り道保留偶然发现的趣味。"),
            .init("考えごとに、お茶の時間を。", .poetic, .imagery, "用茶歇而非中文古典句式表达松弛。"),
            .init("思いつきにも、居場所を。", .poetic, .imagery, "给随手想到的事一个放置的位置。"),
            .init("小さな「気になる」を、ここに。", .poetic, .invitation, "把気になる名词化，亲近地邀请好奇。")
        ],
        codePrompts: [
            .init("つくりたいもの、直したいところは？", .everyday, .invitation, "同时兼顾新建与修改任务，功能明确。"),
            .init("エラーのつづき、ここから。", .everyday, .understatement, "把报错后卡住的时刻写成可以接着走的地方。"),
            .init("気になる差分、見せてください。", .everyday, .invitation, "以日常礼貌语邀请具体改动。"),
            .init("まずは、どこを動かしましょう？", .everyday, .doubleMeaning, "動かす兼指运行和推动工作。"),
            .init("ひらめきに、最初の一行を。", .poetic, .imagery, "把构思落到第一行代码。"),
            .init("ほどきたい糸を、ひとつ。", .poetic, .imagery, "从一个问题入口解开缠结。"),
            .init("次の一歩を、ことばで描いて。", .poetic, .imagery, "用描写下一步邀请描述需求。"),
            .init("まだラフな設計図でも、どうぞ。", .poetic, .invitation, "ラフな設計図符合日常设计、开发用语，欢迎初稿。")
        ],
        chatPrompts: [
            .init("まずは、ひとことだけでも。", .everyday, .invitation, "だけでも降低开口门槛。"),
            .init("ふと思ったこと、置いていって。", .everyday, .imagery, "用ふと和置いていく写随手留话的感觉。"),
            .init("もやもやのままでも、どうぞ。", .everyday, .rhythm, "日语自然的拟态词もやもや，不要求先理清思绪。"),
            .init("話のタネは、なんですか？", .everyday, .idiom, "使用本地常见的话题种子表达。"),
            .init("考えごとの輪郭を、少しずつ。", .poetic, .imagery, "让模糊想法逐渐有形，不替用户下心理判断。"),
            .init("今日の余白に、なにを書こう。", .poetic, .imagery, "借当天的留白，邀请写下一点日常。"),
            .init("小さな「なぜ」から、はじめよう。", .poetic, .invitation, "从小问题开始，语气直接、自然。"),
            .init("まだ途中の思いつきを、一行。", .poetic, .imagery, "将半成形想法缩成可写出的一行。")
        ],
        chatFollowUp: .init("そのつづき、聞かせてください。", .everyday, .invitation, "续聊时保留自然的日语接话语气。"),
        codePlanning: .init("先に方針を整理しましょう。", .everyday, .plain, "规划提示直接说明当前工作。"),
        codeFollowUp: .init("次は、どこを磨きましょう？", .everyday, .imagery, "磨く轻微呼应代码打磨。"),
        codeRunning: .init("追記する · ↵送信 · ⌘↵キューへ", .everyday, .plain, "运行中明确区分直接发送和排队。"),
        defaultPrompt: .init("思いついたことから、どうぞ。", .everyday, .invitation, "独立编辑器的通用入口。")
    )
}
