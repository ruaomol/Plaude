import PiKit

@main struct CompanionBilingualReplyChecks {
    static func main() {
        let japanese = "先輩、もう帰るんですか？"
        let chinese = "前辈，这就要回去了吗？"
        let nextJapanese = "じゃあ、また明日。"
        let nextChinese = "那就明天见。🌙"
        let firstSpeech = "<ja>\(japanese)</ja>"
        let firstPair = "\(firstSpeech)<zh>\(chinese)</zh>"
        let reply = "\(firstPair)\n<ja>\(nextJapanese)</ja><zh>\(nextChinese)</zh>"

        let speechReady = CompanionBilingualReply.parse(firstSpeech)
        precondition(speechReady.containsLanguageTags)
        precondition(speechReady.segments.count == 1)
        precondition(speechReady.segments[0].japaneseComplete)
        precondition(!speechReady.segments[0].isComplete)
        precondition(speechReady.speech == japanese && speechReady.caption.isEmpty)

        let partialCaption = CompanionBilingualReply.parse("\(firstSpeech)<zh>前辈，这就")
        precondition(partialCaption.segments[0].id == speechReady.segments[0].id)
        precondition(partialCaption.segments[0].japaneseComplete)
        precondition(!partialCaption.segments[0].isComplete)
        precondition(partialCaption.caption.isEmpty)
        precondition(CompanionBilingualReply.parse("\(firstSpeech)<zh>\(chinese)").caption == chinese)

        let full = CompanionBilingualReply.parse(reply, finished: true)
        precondition(full.segments.map(\.id) == [0, 1])
        precondition(full.segments.allSatisfy { $0.japaneseComplete && $0.isComplete })
        precondition(full.speech == "\(japanese)\n\(nextJapanese)")
        precondition(full.caption == "\(chinese)\n\(nextChinese)")

        var priorSpoken: [Int: String] = [:]
        var priorCaption = ""
        for offset in 0...reply.count {
            let parsed = CompanionBilingualReply.parse(String(reply.prefix(offset)))
            precondition(parsed.caption.hasPrefix(priorCaption), "Caption jumped at stream boundary \(offset)")
            priorCaption = parsed.caption
            precondition(!parsed.speech.contains("<") && !parsed.caption.contains("<"))
            for segment in parsed.segments where segment.japaneseComplete {
                if let previous = priorSpoken[segment.id] {
                    precondition(previous == segment.japanese, "A closed Japanese line changed")
                }
                priorSpoken[segment.id] = segment.japanese
            }
        }
        precondition(priorSpoken == [0: japanese, 1: nextJapanese] && priorCaption == full.caption)

        let partialTag = CompanionBilingualReply.parse("<ja>はい、先輩。</j", finished: true)
        precondition(partialTag.speech == "はい、先輩。" && partialTag.caption.isEmpty)
        precondition(partialTag.segments[0].japaneseComplete)

        let omittedCaption = CompanionBilingualReply.parse("<ja>まず確認します。<ja>見つけました。</ja><zh>找到了。</zh>")
        precondition(omittedCaption.segments.map(\.japaneseComplete) == [true, true])
        precondition(omittedCaption.segments.map(\.isComplete) == [true, true])
        precondition(omittedCaption.segments.map(\.chinese) == ["", "找到了。"])

        let repairedBoundary = CompanionBilingualReply.parse("<ja>ただいま。<zh>我回来了。</zh>")
        precondition(repairedBoundary.speech == "ただいま。" && repairedBoundary.caption == "我回来了。")
        precondition(repairedBoundary.segments[0].japaneseComplete)

        let orphans = CompanionBilingualReply.parse("<zh>孤立字幕。</zh>无关<ja>お茶どうぞ。</ja><zh>请喝茶。</zh>")
        precondition(orphans.segments[0].japanese.isEmpty && !orphans.segments[0].japaneseComplete)
        precondition(orphans.segments[1].chinese == "请喝茶。")
        precondition(orphans.speech == "お茶どうぞ。" && orphans.caption == "孤立字幕。\n请喝茶。")

        let photo = CompanionBilingualReply.parse("<photo>hidden</photo><ja>はい、<photo>hidden2</photo>どうぞ。</ja><zh>请用。</zh>")
        precondition(photo.speech == "はい、どうぞ。" && photo.caption == "请用。")
        let untagged = CompanionBilingualReply.parse(" 只有中文。 ", finished: true)
        precondition(untagged.caption.isEmpty && untagged.speech.isEmpty && !untagged.containsLanguageTags)
        precondition(CompanionBilingualReply.parse("还没有格式标签。").caption.isEmpty)

        let mixed = "\(firstSpeech)<zh>听到了。前辈刚说「猫は好きですか？」吧？我也喜欢猫。</zh><ja>\(nextJapanese)</ja><zh>\(nextChinese)</zh>"
        let mixedCaption = "听到了。我也喜欢猫。\n\(nextChinese)"
        var previousCaption = ""
        for offset in 0...mixed.count {
            let parsed = CompanionBilingualReply.parse(String(mixed.prefix(offset)), finished: offset == mixed.count)
            precondition(mixedCaption.hasPrefix(parsed.caption) && parsed.caption.hasPrefix(previousCaption),
                         "A source-language fragment reached the display at offset \(offset)")
            previousCaption = parsed.caption
        }
        precondition(previousCaption == mixedCaption)
        precondition(CompanionBilingualReply.parse("<ja>はい。</ja><zh>漢字とｶﾅ</zh>", finished: true).caption.isEmpty)

        let acrossTool = [
            TranscriptItem(kind: .user, text: "帮我看看"),
            TranscriptItem(kind: .assistant, text: "<ja>確認します。</ja>"),
            TranscriptItem(kind: .tool, title: "computer_use", status: "completed"),
            TranscriptItem(kind: .assistant, text: "<zh>我来确认。</zh><ja>見つけました。</ja><zh>找到了。</zh>")
        ]
        let saved = CompanionReplyProjection.project(acrossTool, bilingual: true)
        precondition(saved[1].text.isEmpty && saved[2] == acrossTool[2])
        precondition(saved[3].text == "我来确认。\n找到了。")
        let mixedHistory = [
            TranscriptItem(kind: .user, text: "听到了吗？"),
            TranscriptItem(kind: .assistant, text: mixed),
            TranscriptItem(kind: .user, text: "再说一遍。"),
            TranscriptItem(kind: .assistant, text: firstSpeech)
        ]
        let history = CompanionReplyProjection.project(mixedHistory, detectLanguageTags: true)
        precondition(history[1].text == mixedCaption && history[3].text.isEmpty)
        let switchedBack = [
            TranscriptItem(kind: .assistant, text: "欢迎回来。"),
            TranscriptItem(kind: .user, text: "小 C 来接电话。"),
            TranscriptItem(kind: .assistant, text: firstPair)
        ]
        let ordinary = CompanionReplyProjection.text(Array(switchedBack.prefix(1)), detectLanguageTags: true)
        let copiedFormat = CompanionReplyProjection.text(Array(switchedBack.suffix(1)), streaming: true, detectLanguageTags: true)
        precondition(ordinary == "欢迎回来。" && copiedFormat == chinese)
        let multi = "<ja>あ、それは言い負けましたね。じゃあ最近の話を……図書室の話です。「今ですか？」って訊かれました。続きもあります</ja><zh>那就说说最近的事。</zh>"
        let expectedWords = ["あ、それは言い負けましたね。", "じゃあ最近の話を……図書室の話です。", "「今ですか？」って訊かれました。", "続きもあります"]
        var previouslyReady: [CompanionBilingualReply.SpokenUnit] = []
        for end in 0...multi.count {
            let ready = CompanionBilingualReply.parse(String(multi.prefix(end))).spokenUnits
            precondition(ready.starts(with: previouslyReady) && expectedWords.starts(with: ready.map(\.text)),
                         "A spoken sentence changed after dispatch at offset \(end)")
            previouslyReady = ready
        }
        precondition(previouslyReady.map(\.text) == expectedWords)
        precondition(CompanionBilingualReply.parse("<ja>はい。次は").spokenUnits.map(\.text) == ["はい。"])
        let styled = "<ja>[EMO amused]先輩、ばれてますよ？分かりやすいんですよ。[EMO sad]でも無理しないで。</ja><zh>[EMO angry]前辈，被我发现了哦？太明显了。但是别勉强。</zh><ja>次は私がやります。</ja><zh>接下来我来。</zh>"
        let completeStyles: [CompanionExpression] = [.amused, .amused, .sad, .neutral]
        var readyStyles: [CompanionBilingualReply.SpokenUnit] = []
        for end in 0...styled.count {
            let reply = CompanionBilingualReply.parse(String(styled.prefix(end)))
            precondition(reply.spokenUnits.starts(with: readyStyles))
            precondition(completeStyles.starts(with: reply.spokenUnits.map(\.expression)))
            precondition(!reply.speech.contains("[EMO") && !reply.caption.contains("[EMO"))
            readyStyles = reply.spokenUnits
        }
        precondition(readyStyles.map(\.expression) == completeStyles)
        precondition(readyStyles.map(\.text) == ["先輩、ばれてますよ？", "分かりやすいんですよ。", "でも無理しないで。", "次は私がやります。"])
        print("PASS: stable Japanese sentences and per-sentence expressions, validated captions and mixed-role history")
    }
}
