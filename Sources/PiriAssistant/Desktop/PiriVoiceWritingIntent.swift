import Foundation

extension PiriVoiceWriteback {
    enum Intent: Equatable {
        case copy
        case transform
        case compose
        case search(String)
        case conversation
        case dictation
    }

    /// Only routed commands opt into side effects. Unrecognized speech stays available to the
    /// normal assistant or the explicitly opened dictation session.
    nonisolated static func intent(for spokenText: String, hasSelection: Bool,
                                   hasPinnedDestination: Bool = false) -> Intent {
        let text = spokenText.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        guard !text.isEmpty else { return .conversation }
        let command = text.trimmingCharacters(in: CharacterSet(charactersIn: "。！？.!?"))
            .replacingOccurrences(of: #"^(?:不|不是)[，,。]\s*(?=我(?:想|要))"#,
                                  with: "", options: .regularExpression)
            .replacingOccurrences(of: #"^(?:我想(?:要)?|我要|你(?:来)?|Plaude[，, ]*)\s*"#, with: "",
                                  options: [.regularExpression, .caseInsensitive])

        if matches(command, #"(?:不要|不用|别|不必|不是要)[，, ]*(?:帮我)?(?:复制|拷贝|粘贴|写回|替换|改写|修改)|(?:do not|don['’]t|never|no need to|without)\s+(?:copy|paste|insert|replace|rewrite|edit)\b"#) {
            return .conversation
        }

        if matches(command, #"^(?:请|请帮我|帮我)?(?:把(?:它|这个|这段(?:文字)?|这句(?:话)?|选中(?:的文字)?|答案|结果|译文))?(?:复制|拷贝)(?:一下)?(?:它|这个|这段(?:文字)?|这句(?:话)?|选中(?:的文字)?|答案|结果|译文)?(?:到剪贴板)?$|^(?:please )?copy(?: (?:this|that|it|(?:the )?(?:selection|selected text|text|answer|result|translation)))?(?: to (?:the )?clipboard)?(?: please)?$"#) {
            return .copy
        }

        if let query = searchQuery(command, pinned: hasPinnedDestination) { return .search(query) }

        let edits = #"^(?:请|请帮我|帮我)?\s*(?:(?:把|将)(?:这段(?:文字)?|这句(?:话)?|选中的(?:文字|内容)|它|这些))?(?:改写|重写|润色|缩短|缩成|精简|简化|改成|改得|改短|替换|写回|修正|把它改|调整语气)|^(?:please )?(?:rewrite|replace|rephrase|polish|shorten|revise|edit|correct)\b"#
        let explicitApply = #"(?:并|然后|后|再|直接)?(?:替换(?:原文|选中(?:内容|文字)?|回去)?|写回|改回原处|填回|插回)|\b(?:and |then )?(?:replace (?:it|the (?:original|selection))|insert (?:it|the (?:result|translation))|write (?:it|the (?:result|translation)) back)\b"#
        let transformRequest = matches(command, edits)
            || (matches(command, #"^(?:请|帮我|请帮我)?(?:翻译|译成|总结|概括|解释)|^(?:please )?(?:translate|summarize|explain)\b"#)
                && matches(command, explicitApply))
        if transformRequest { return hasSelection ? .transform : .conversation }

        if matches(command, #"^(?:请|请帮我|帮我)?(?:扩写|扩充|展开写)|^(?:please )?(?:expand|elaborate on)(?: |$)"#) {
            return hasSelection ? .transform : .compose
        }
        if requestsReplyDestination(command)
            || matches(command, #"^(?:请|请帮我|帮我)?(?:接着写|继续写|续写|写下去|(?:在这里|在此处|在输入框里)(?:写|输入|填)|(?:想|拟|准备)(?:一下|个|一段|一个)?[^。！？]{0,24}(?:写|填|放)进去)|^(?:please )?(?:continue (?:writing|this|the draft)|finish (?:this|the) draft|(?:write|insert|fill) (?:this |it )?(?:here|in (?:this|the) (?:field|input)))"#) {
            return .compose
        }

        if text.hasSuffix("?") || text.hasSuffix("？")
            || matches(command, #"^(?:请|能否|可以|帮我)?(?:解释|翻译|译成|总结|概括|读一下|告诉我|查一下|查找|查询|搜索|搜一下|上网搜|联网查|这是什么意思|这是什么|能不能|有没有|为什么|怎么)|^(?:please )?(?:what|why|how|could|can|does|is|who|when|where|explain|translate|summarize|look up|find|search)\b"#) {
            return .conversation
        }
        return .dictation
    }

    private nonisolated static func searchQuery(_ command: String, pinned: Bool) -> String? {
        var patterns = [
            #"^(?:请|帮我|请帮我)?(?:在)?(?:这里|这儿|此处|本页|本页面|这页|这个页面|当前页面|这个网页|当前网页|这个应用(?:里)?|当前应用(?:里)?|这个窗口(?:里)?|当前窗口(?:里)?|这个搜索框(?:里)?|当前搜索框(?:里)?)(?:里|上|内)?\s*(?:搜索|搜|查找|查)(?:一下)?\s*[:：]?\s*(.+)$"#,
            #"^(?:请|帮我|请帮我)?(?:搜索|查找|搜)(?:一下)?\s*(.+?)\s*(?:在|到)(?:这里|这儿|本页|当前页面|这个应用|当前应用|这个窗口|当前窗口|这个搜索框)(?:里|上|内)?$"#,
            #"^(?:please )?(?:search|find)(?: (?:in |on )?(?:this (?:page|app|window|site|field)|here))(?: for)?\s+(.+)$"#,
            #"^(?:please )?(?:search(?: for)?|find)\s+(.+?)\s+(?:here|(?:in|on) this (?:page|app|window|site|field))$"#
        ]
        if pinned {
            patterns += [#"^(?:请|帮我|请帮我)?(?:搜索|搜|查找)(?:一下)?\s*(.+)$"#,
                         #"^(?:please )?(?:search(?: for)?|find)\s+(.+)$"#]
        }
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
                  let match = regex.firstMatch(in: command, range: NSRange(command.startIndex..., in: command)),
                  let range = Range(match.range(at: 1), in: command) else { continue }
            let query = command[range].trimmingCharacters(in: CharacterSet.whitespacesAndNewlines
                .union(CharacterSet(charactersIn: "\"'“”‘’「」『』")))
            if !query.isEmpty, query.utf16.count <= 512 { return query }
        }
        return nil
    }

    private nonisolated static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    nonisolated static func requestsReplyDestination(_ spokenText: String) -> Bool {
        let command = spokenText.trimmingCharacters(in: .whitespacesAndNewlines)
        return matches(command, #"^(?:你)?(?:请|请帮我|帮我)?(?:回复(?:他|她|对方|这封邮件|这条消息)|回(?:他|她|对方)(?:说|一句)|写(?:一封|个|一条)(?:邮件)?回复|(?:继续|接着)(?:接下来(?:的)?|这段|这场|当前|这个)?(?:对话|聊天))|^(?:please )?(?:reply to (?:this|them|him|her)\b|(?:write|draft|compose) (?:a |my )?(?:reply|response)\b|continue (?:this|the) (?:conversation|chat)\b)"#)
    }

    /// Detects an explicit request to write back into or replace the underlying document/input field,
    /// distinguishing real field edits from conversational follow-ups like "再简短一点" on an active reply card.
    nonisolated static func explicitlyRequestsWriteback(_ spokenText: String) -> Bool {
        let command = spokenText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !matches(command, #"(?:不要|不用|别|不必|不是要)[，, ]*(?:帮我)?(?:写回|替换|填回|插回|填入)|(?:do not|don['’]t|never|without)\s+(?:insert|replace|write)"#) else {
            return false
        }
        return matches(command, #"(?:替换(?:原文|选中(?:内容|文字)?|回去|掉)|写回(?:去|原处|输入框)?|改回原处|填回|插回|(?:写|填|放|插)进(?:去|输入框|此处|这里)|在(?:输入框|这里|此处)(?:写|输入|填))|\b(?:replace (?:it|the (?:original|selection))|insert (?:it|the (?:result|translation))|write (?:it|the (?:result|translation)) back|(?:write|insert|fill) (?:this |it )?(?:here|in (?:this|the) (?:field|input)))\b"#)
    }

    /// A prepared replacement can be acted on only by an unambiguous, complete confirmation.
    /// A recognized phrase is not authorization by itself: a scoped, live draft is still required.
    nonisolated static func confirmsPreparedReplacement(_ spokenText: String) -> Bool {
        guard let command = preparedCommand(spokenText),
              !command.contains("?"), !command.contains("？") else { return false }
        return matches(command,
            #"^(?:(?:嗯+|好(?:的)?|可以|行|对|确认|那(?:就)?|就|请|麻烦你)[，,、 ]*){0,4}(?:直接|现在)?(?:把(?:这(?:一)?版|上面这版|改写结果|结果|译文)(?:直接)?(?:替换(?:原文|原选区)?|写回(?:原处|原文)?)|替换(?:掉)?(?:原文|原选区|选中(?:的)?(?:文字|内容)|这段(?:文字)?)?|写回(?:去|原处|原文)?|用(?:这(?:一)?版|刚才(?:那版|的结果))替换(?:原文|原选区)?)(?:吧|一下)?$"#)
            || matches(command,
            #"^(?:(?:yes|okay|ok|sure|alright)[, ]+)?(?:(?:then|please|go ahead and) )*(?:replace (?:it|this|the original|the selection|the selected text)(?: with (?:it|this|that|this version|the draft))?|(?:insert|write) (?:it|the (?:draft|result|translation)) back)(?: please)?$"#)
            || matches(command,
            #"^(?:(?:はい|うん|じゃあ|では)[、, ]*){0,3}(?:そのまま)?(?:元の文を|選択範囲を)?(?:置き換えて(?:ください)?|書き戻して(?:ください)?)$"#)
    }

    /// A request to prepare wording for the selected source, distinct from direct application and
    /// from generic questions about the text. No new behavior is added to the legacy intent router.
    nonisolated static func requestsPreparedRewrite(_ spokenText: String) -> Bool {
        guard let command = preparedCommand(spokenText),
              !confirmsPreparedReplacement(command) else { return false }
        let reviewOnly = matches(command,
            #"(?:不要|别|不用|先不|不必)(?:直接|帮我)?(?:替换|写回|填回|插回|写入)|(?:don['’]t|do not|without|no need to) (?:directly )?(?:replace|insert|write back|apply)|(?:置き換え|書き戻し)(?:ないで|は不要)"#)
        if !reviewOnly && (explicitlyRequestsWriteback(command) || matches(command,
            #"(?:然后|再|并|后|直接)(?:替换|写回|插回|填回|写入)|\b(?:and|then|also) (?:directly )?(?:replace|insert|write back|apply)\b|(?:してから|その後)(?:置き換え|書き戻し)"#)) {
            return false
        }
        return matches(command,
            #"^(?:(?:请|请帮我|帮我|能不能|能否|麻烦(?:你)?|先)[，, ]*){0,4}(?:(?:把|将)(?:刚才(?:选中)?的(?:文字|内容)|所选(?:文字|内容)?|选中(?:的)?(?:文字|内容)?|这段(?:文字|话)?|这句(?:话|文字)?|原文|它|这些))?(?:改写|重写|润色|精简|缩短|缩成|简化|修正|纠正|改得|改成|改短|调整语气|(?:翻)?译(?:成|为|一下)?|写得更|变得更)|^(?:请|帮我)?给我(?:看看)?一版[^。！？]{0,24}(?:改写|译文|翻译|更(?:短|自然|正式|友好|清楚|口语))"#)
            || matches(command,
            #"^(?:(?:please|first) |(?:can|could|would) you ){0,3}(?:rewrite|rephrase|polish|shorten|revise|edit|correct|proofread|translate|make (?:it|this|the selection) (?:clearer|shorter|friendlier|more natural|more formal))\b"#)
            || matches(command,
            #"^(?:まず[、, ]*)?(?:この(?:文|文章|テキスト)を|選択(?:範囲|した文章)を)?(?:言い換え|翻訳|書き直し|短くし|校正|添削)"#)
    }

    private nonisolated static func preparedCommand(_ input: String) -> String? {
        guard (1...300).contains(input.utf16.count), !input.contains(where: \.isNewline) else { return nil }
        let command = input.trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: "。！.!"))
            .trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return command.isEmpty ? nil : command
    }

    nonisolated static func testWritingIntent() throws {
        let cases: [(String, Bool, Bool, Intent)] = [
            ("请把这段文字复制到剪贴板。", true, false, .copy),
            ("不，我想复制", true, false, .copy),
            ("不要，复制这段文字", true, false, .conversation),
            ("Copy the answer", false, false, .copy),
            ("Don’t copy this.", true, false, .conversation),
            ("不是要复制，是问这是什么意思", true, false, .conversation),
            ("这段里说了“复制”", true, false, .dictation),
            ("把它缩成一句", true, false, .transform),
            ("改得口语一点", true, false, .transform),
            ("rewrite this clearly", false, false, .conversation),
            ("翻译一下", true, false, .conversation),
            ("请帮我翻译后替换原文", true, false, .transform),
            ("Translate this, but don't replace the original.", true, false, .conversation),
            ("Explain this line.", true, false, .conversation),
            ("继续写", false, false, .compose),
            ("帮我扩写一下内容", false, false, .compose),
            ("帮我扩写一下内容", true, false, .transform),
            ("帮我想一下什么内容写进去", false, false, .compose),
            ("你帮我继续接下来对话", false, false, .compose),
            ("帮我回复对方说晚点到，不要发送", false, false, .compose),
            ("帮我回复对方说晚点到", false, false, .compose),
            ("在这儿搜索“上海 图书馆”", false, false, .search("上海 图书馆")),
            ("Search for C++ here.", false, false, .search("C++")),
            ("搜索小熊猫", false, false, .conversation),
            ("搜索小熊猫", false, true, .search("小熊猫")),
            ("今天早上到了浦东。", false, false, .dictation)
        ]
        let confirmations = ["嗯，那直接替换吧", "好，直接替换原文。", "用这版替换原选区",
                             "Okay, go ahead and replace the original.", "じゃあ、そのまま置き換えて"]
        let nonConfirmations = ["嗯，那直接替换吧？", "不，别替换", "可以替换吗", "替换成订单已确认",
                                "直接替换吧，然后发送", "Replace the original with a different version.",
                                "Yes, replace it and send it.", "这段说了直接替换吧", "可以"]
        let reviewRequests = ["帮我把这段话改得自然一点", "先润色一下，不要替换", "翻译成日文",
                              "给我一版更自然的改写", "Please rewrite this to be clearer.",
                              "Translate this, but don't replace it.", "選択範囲を書き直してください"]
        let nonReviews = ["解释这段文字", "嗯，那直接替换吧", "润色后替换原文", "翻译成英文并写回",
                          "Rewrite this and replace it", "请打开记事本"]
        guard confirmations.allSatisfy(confirmsPreparedReplacement),
              nonConfirmations.allSatisfy({ !confirmsPreparedReplacement($0) }),
              reviewRequests.allSatisfy(requestsPreparedRewrite),
              nonReviews.allSatisfy({ !requestsPreparedRewrite($0) }) else {
            throw NSError(domain: "PiriVoiceWriteback", code: 4,
                          userInfo: [NSLocalizedDescriptionKey: "Prepared rewrite or affirmative apply recognition failed."])
        }
        for (text, selection, pinned, expected) in cases {
            guard intent(for: text, hasSelection: selection, hasPinnedDestination: pinned) == expected else {
                throw NSError(domain: "PiriVoiceWriteback", code: 3,
                              userInfo: [NSLocalizedDescriptionKey: "未能识别语音写入指令：\(text)"])
            }
        }
    }
}
