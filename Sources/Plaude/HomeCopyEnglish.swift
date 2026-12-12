import Foundation

extension HomeCopy {
    // Understated wit and familiar phrases with a small turn; no translated Chinese puns.
    static let englishCatalog = Catalog(
        codeGreetings: [
            .init("Hello again, world.", .everyday, .reference, "把 Hello, world 变成再次见面的问候。"),
            .init("Let's give that idea a run.", .everyday, .doubleMeaning, "give it a run 既是试一试，也让人想到运行代码。"),
            .init("One good idea deserves a branch.", .everyday, .idiom, "轻改 one good turn deserves another，以 branch 接到开发语境。"),
            .init("Let's make this click.", .everyday, .doubleMeaning, "click 既是想通、奏效，也有界面操作的意味。"),
            .init("Time for some source material.", .everyday, .doubleMeaning, "source material 同时呼应写作素材和源代码。"),
            .init("Let's get to the root of it.", .everyday, .idiom, "用自然的查根究底表达，保留一点技术语感。"),
            .init("Give that spark a place to run.", .poetic, .imagery, "把灵光落到可以运行的东西上。"),
            .init("Find the signal in the tangle.", .poetic, .imagery, "用信号和缠结暗示梳理复杂问题。"),
            .init("Follow the thread. See what unfolds.", .poetic, .doubleMeaning, "thread 连接思路线索、执行线程与展开的画面。"),
            .init("From rough edges to clean lines.", .poetic, .doubleMeaning, "lines 同时指轮廓与代码行，适合打磨已有作品。"),
            .init("Let the next line lead somewhere.", .poetic, .rhythm, "line / lead 的轻微头韵，留下探索空间。"),
            .init("A working draft of something new.", .poetic, .doubleMeaning, "working draft 是初稿，working 也呼应可运行。")
        ],
        chatGreetings: [
            .init("A penny for your tangent.", .everyday, .idiom, "把 a penny for your thoughts 转向欢迎跑题的 tangent。"),
            .init("Start anywhere. We'll find the thread.", .everyday, .imagery, "不要求先理清所有想法，用 thread 串起交流。"),
            .init("Small talk can go a long way.", .everyday, .idiom, "用 small / long 的尺度变化，给日常闲聊一点分量。"),
            .init("Let's talk it through. Or around.", .everyday, .understatement, "后半句轻轻转向漫谈，不把每次聊天都变成解题。"),
            .init("Big questions. No dress code.", .everyday, .understatement, "把严肃问题与随意着装并置，降低开口门槛。"),
            .init("Bring the thought you almost skipped.", .everyday, .invitation, "邀请尚未成形的念头，而非要求完整问题。"),
            .init("Leave a little room for wonder.", .poetic, .imagery, "用 room 表达为好奇保留空间。"),
            .init("A thought, a thread, a little further.", .poetic, .rhythm, "轻微头韵和递进，让想法自然往前走。"),
            .init("Let's follow the interesting bit.", .poetic, .invitation, "用口语里的 bit 留住轻松和好奇。"),
            .init("Take the scenic route to an idea.", .poetic, .idiom, "借 scenic route 欢迎探索，不催着抵达结论。"),
            .init("Where does your curiosity wander?", .poetic, .imagery, "以漫游写好奇心，不套用中文意象。"),
            .init("Some ideas arrive as side notes.", .poetic, .imagery, "用页边随记呼应偶然出现的想法。")
        ],
        codePrompts: [
            .init("What's on your build list?", .everyday, .doubleMeaning, "把 to-do list 自然改为 build list。"),
            .init("Paste the error. We'll start there.", .everyday, .invitation, "明确可执行的入口，不拿报错开玩笑。"),
            .init("What's ready for a first draft?", .everyday, .invitation, "给新功能或工具一个不必完美的起点。"),
            .init("What's the next small improvement?", .everyday, .invitation, "把任务缩到可以描述的一处改进。"),
            .init("Give your next idea a first line.", .poetic, .doubleMeaning, "first line 兼指开头与第一行代码。"),
            .init("Start with a spark or a stack trace.", .poetic, .rhythm, "spark / stack 的轻微头韵，兼容新想法与排错。"),
            .init("Find a loose thread. Let's follow it.", .poetic, .imagery, "从一个线索进入复杂问题。"),
            .init("Sketch the idea; details can follow.", .poetic, .invitation, "用速写而非完整规格，邀请开始表达。")
        ],
        chatPrompts: [
            .init("What's taking up a little headspace?", .everyday, .idiom, "口语 headspace 适合从日常想到具体问题。"),
            .init("Questions, tangents, half an idea…", .everyday, .rhythm, "用递进列举容纳不完整的表达。"),
            .init("Pick a thread. Any thread.", .everyday, .understatement, "借熟悉的 any card 口吻，轻松邀请任选话头。"),
            .init("What's worth a second thought?", .everyday, .idiom, "让 second thought 成为多想一点的邀请。"),
            .init("Leave a thought in the margin.", .poetic, .imagery, "以页边留白安放随手想到的事。"),
            .init("Put a little curiosity into words.", .poetic, .invitation, "把好奇落到表达，不要求预先有答案。"),
            .init("Follow a question somewhere new.", .poetic, .imagery, "把问题当作可以同行的起点。"),
            .init("What's waiting between the lines?", .poetic, .idiom, "以 between the lines 引出尚未说出的细节。")
        ],
        chatFollowUp: .init("What's the next thread?", .everyday, .imagery, "续聊用轻量的线索意象。"),
        codePlanning: .init("Sketch the plan before the code.", .everyday, .plain, "规划状态优先明确功能。"),
        codeFollowUp: .init("What shall we refine next?", .everyday, .invitation, "适合已有代码的后续调整。"),
        codeRunning: .init("Add a note · ↵ send · ⌘↵ queue", .everyday, .plain, "运行中优先交代快捷键，避免隐喻妨碍操作。"),
        defaultPrompt: .init("Start with whatever's on your mind.", .everyday, .invitation, "独立编辑器的通用入口。")
    )
}
