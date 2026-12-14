import Carbon
import CoreFoundation
import Foundation

/// Uses Notes' scripting dictionary. User text is passed strictly as Apple Event parameters.
@MainActor
final class PiriNotes {
    private let bridge = NotesScript()

    func handle(_ args: [String: Any], valid: @escaping () -> Bool) async -> PiToolResult {
        do {
            try checkCurrent(valid)
            let action = try value("action", from: args, limit: 16) ?? "search"
            let folder = try value("folder", from: args, limit: 150) ?? ""

            switch action {
            case "search":
                let noteID = try value("id", from: args, limit: 300) ?? ""
                let query = try value("query", from: args, limit: 250)
                    ?? (try value("title", from: args, limit: 250))
                    ?? ""
                let limit = try resultLimit(args["limit"])
                let includeContents = try flag(args["include_contents"], defaultValue: true)

                let reply = try await bridge.run(
                    ["search", query, folder, String(limit), includeContents ? "yes" : "no", noteID],
                    valid: valid
                )
                try checkCurrent(valid)
                guard case let .matches(directNotes, directMore) = reply else { throw NotesError.unexpected }

                var matched = directNotes
                var hasMore = directMore

                // Fallback: if multi-word or natural phrasing missed exact substring match, scan recent unlocked notes and rank by tokens/bigrams.
                if matched.isEmpty, noteID.isEmpty, !query.isEmpty {
                    let scanReply = try await bridge.run(
                        ["recent_scan", "", folder, "80", "yes", ""],
                        valid: valid
                    )
                    try checkCurrent(valid)
                    if case let .matches(candidates, _) = scanReply {
                        let ranked = Self.rankCandidates(query: query, notes: candidates)
                        hasMore = ranked.count > limit
                        matched = Array(ranked.prefix(limit))
                    }
                } else {
                    matched.sort { $0.updatedAt > $1.updatedAt }
                }

                let perNoteLimit = matched.count <= 1 ? 2_000 : 600
                let shaped = matched.map { $0.shaped(includeContents: includeContents, maxCharacters: perNoteLimit) }
                return try receipt(SearchResult(notes: shaped, more: hasMore), notes: shaped, hasMore: hasMore)

            case "create":
                let rawTitle = try value("title", from: args, limit: 250)
                let rawBody = try value("text", from: args, limit: 12_000, preserveWhitespace: true) ?? ""
                guard let resolved = Self.resolveTitleAndBody(title: rawTitle, body: rawBody) else {
                    throw NotesError.message("请提供要记录的备忘录标题或内容。")
                }
                // Resolve consent with a read first. An interrupted turn cannot proceed to the write after the prompt.
                let access = try await bridge.run(["authorize", "", "", "", "", ""], valid: valid)
                try checkCurrent(valid)
                guard case .authorized = access else { throw NotesError.unexpected }
                let html = Self.noteHTML(title: resolved.title, body: resolved.body)
                let reply = try await bridge.run(["create", resolved.title, folder, html, "", ""], valid: valid)
                try checkCurrent(valid)
                guard case let .created(note) = reply else { throw NotesError.unexpected }
                return try receipt(CreateResult(action: "created", note: note), notes: [note], status: "已记录")

            case "append":
                let noteID = try value("id", from: args, limit: 300) ?? ""
                let targetTitle = try value("title", from: args, limit: 250)
                    ?? (try value("query", from: args, limit: 250))
                    ?? ""
                guard !noteID.isEmpty || !targetTitle.isEmpty else {
                    throw NotesError.message("追加备忘录需要提供目标备忘录的 id 或标题。")
                }
                guard let addition = try value("text", from: args, limit: 12_000, preserveWhitespace: true) else {
                    throw NotesError.message("请提供要追加到备忘录的内容。")
                }
                let access = try await bridge.run(["authorize", "", "", "", "", ""], valid: valid)
                try checkCurrent(valid)
                guard case .authorized = access else { throw NotesError.unexpected }
                let reply = try await bridge.run(
                    ["append", targetTitle, folder, Self.appendHTML(body: addition), "yes", noteID],
                    valid: valid
                )
                try checkCurrent(valid)
                guard case let .created(note) = reply else { throw NotesError.unexpected }
                let shaped = note.shaped(includeContents: true, maxCharacters: 2_000)
                return try receipt(CreateResult(action: "appended", note: shaped), notes: [shaped], status: "已追加")

            case "update":
                let noteID = try value("id", from: args, limit: 300) ?? ""
                let explicitQuery = try value("query", from: args, limit: 250)
                let explicitTitle = try value("title", from: args, limit: 250)
                let targetTitle = explicitQuery ?? explicitTitle ?? ""
                guard !noteID.isEmpty || !targetTitle.isEmpty else {
                    throw NotesError.message("更新备忘录需要提供目标备忘录的 id 或标题。")
                }
                guard let newBody = try value("text", from: args, limit: 12_000, preserveWhitespace: true) else {
                    throw NotesError.message("请提供更新后的备忘录正文。")
                }
                let explicitNewTitle = explicitTitle ?? ""
                let access = try await bridge.run(["authorize", "", "", "", "", ""], valid: valid)
                try checkCurrent(valid)
                guard case .authorized = access else { throw NotesError.unexpected }
                let html = Self.bodyOnlyHTML(titleOverride: explicitNewTitle, body: newBody)
                let reply = try await bridge.run(
                    ["update", targetTitle, folder, html, explicitNewTitle, noteID],
                    valid: valid
                )
                try checkCurrent(valid)
                guard case let .created(note) = reply else { throw NotesError.unexpected }
                let shaped = note.shaped(includeContents: true, maxCharacters: 2_000)
                return try receipt(CreateResult(action: "updated", note: shaped), notes: [shaped], status: "已更新")

            default:
                throw NotesError.message("备忘录操作支持 search（查找）、create（新建）、append（追加）和 update（更新）。")
            }
        } catch {
            return .init(text: error.localizedDescription, ok: false)
        }
    }

    // MARK: - Validation & Formatting

    private func value(_ key: String, from args: [String: Any], limit: Int,
                       preserveWhitespace: Bool = false) throws -> String? {
        guard let value = args[key] else { return nil }
        guard let text = value as? String, text.count <= limit, !text.contains("\0") else {
            throw NotesError.message("备忘录参数 \(key) 需要不超过 \(limit) 字的文字。")
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return preserveWhitespace ? text : trimmed
    }

    private func resultLimit(_ value: Any?) throws -> Int {
        guard let value else { return 5 }
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              let integer = Int(exactly: number.doubleValue), (1...10).contains(integer) else {
            throw NotesError.message("备忘录查询数量需要是 1 到 10 的整数。")
        }
        return integer
    }

    private func flag(_ value: Any?, defaultValue: Bool = false) throws -> Bool {
        guard let value else { return defaultValue }
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
            throw NotesError.message("include_contents 需要是布尔值。")
        }
        return number.boolValue
    }

    private func checkCurrent(_ valid: () -> Bool) throws {
        guard valid(), !Task.isCancelled else { throw NotesError.expired }
    }

    private func receipt(_ result: some Encodable, notes: [NotesRecord],
                         hasMore: Bool = false, status: String? = nil) throws -> PiToolResult {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let rows: [PiriReplyCard.Schedule.Item] = notes.prefix(4).map { note in
            let meta = note.updatedAt.isEmpty ? note.folder : "\(note.folder) · \(note.updatedAt)"
            let subtitle = note.locked ? "\(note.folder) · 已锁定" : meta
            return .init(title: note.title.isEmpty ? "无标题" : note.title, subtitle: subtitle)
        }
        return .init(text: String(decoding: try encoder.encode(result), as: UTF8.self),
                     replyCard: .schedule(.init(kind: .notes, status: status, items: rows,
                                                hasMore: hasMore || notes.count > rows.count)))
    }

    nonisolated static func resolveTitleAndBody(title: String?, body: String) -> (title: String, body: String)? {
        let cleanTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanTitle.isEmpty {
            return (cleanTitle, body)
        }
        guard !trimmedBody.isEmpty else { return nil }
        let firstLine = trimmedBody.components(separatedBy: .newlines).first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? trimmedBody
        let derived = String(firstLine.prefix(28))
        let remainder = firstLine == trimmedBody && trimmedBody.count <= 28 ? "" : body
        return (derived, remainder)
    }

    nonisolated private static func escapeHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\n", with: "<br>")
    }

    nonisolated static func noteHTML(title: String, body: String) -> String {
        let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedBody.isEmpty {
            return "<div><b>\(escapeHTML(title))</b></div>"
        }
        return "<div><b>\(escapeHTML(title))</b></div><div>\(escapeHTML(body))</div>"
    }

    nonisolated static func appendHTML(body: String) -> String {
        "<div>\(escapeHTML(body.trimmingCharacters(in: .newlines)))</div>"
    }

    nonisolated private static func bodyOnlyHTML(titleOverride: String, body: String) -> String {
        if !titleOverride.isEmpty {
            return noteHTML(title: titleOverride, body: body)
        }
        return "<div>\(escapeHTML(body))</div>"
    }

    // MARK: - Natural-Language Memory Query Ranking

    nonisolated private static let queryStopWords: [String] = [
        "帮我", "请问", "之前", "以前", "上次", "刚才", "刚刚", "记得", "记下", "记的", "记录",
        "备忘录", "备忘", "笔记", "里面", "一下", "什么", "多少", "哪里", "哪个", "我的", "关于"
    ]

    nonisolated static func extractSearchTerms(_ query: String) -> (words: [String], bigrams: [String]) {
        var cleaned = query.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
        for stop in queryStopWords {
            cleaned = cleaned.replacingOccurrences(of: stop, with: " ")
        }
        let rawParts = cleaned
            .components(separatedBy: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters).union(.symbols))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var words: [String] = []
        var bigrams: [String] = []
        for part in rawParts {
            if part.count >= 2 { words.append(part) }
            let chars = Array(part)
            let allCJK = part.unicodeScalars.allSatisfy(\.properties.isIdeographic)
            if allCJK, chars.count >= 3 {
                for idx in 0..<(chars.count - 1) {
                    bigrams.append(String(chars[idx...idx + 1]))
                }
            }
        }
        func unique(_ list: [String]) -> [String] {
            var seen = Set<String>()
            return list.filter { seen.insert($0).inserted }
        }
        return (unique(words), unique(bigrams))
    }

    nonisolated fileprivate static func rankCandidates(query: String, notes: [NotesRecord]) -> [NotesRecord] {
        let terms = extractSearchTerms(query)
        guard !terms.words.isEmpty || !terms.bigrams.isEmpty else { return [] }

        let scored: [(note: NotesRecord, score: Int)] = notes.compactMap { note in
            guard !note.locked else { return nil }
            let title = note.title.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
            let body = (note.contents ?? "").folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
            var score = 0
            for word in terms.words {
                if title.contains(word) { score += 12 }
                else if body.contains(word) { score += 5 }
            }
            for bg in terms.bigrams {
                if title.contains(bg) { score += 4 }
                else if body.contains(bg) { score += 2 }
            }
            guard score >= 4 else { return nil }
            return (note, score)
        }

        return scored.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.note.updatedAt > rhs.note.updatedAt
        }.map(\.note)
    }

    nonisolated static func selfTest() throws {
        var compileError: NSDictionary?
        let script = NSAppleScript(source: NotesScript.source)
        guard script?.compileAndReturnError(&compileError) == true else {
            throw NotesError.message("NotesScript 编译失败：\(compileError ?? [:])")
        }

        let resolved = resolveTitleAndBody(title: nil, body: "顺丰取件码 5-2-108\n驿站东门")
        guard resolved?.title == "顺丰取件码 5-2-108", resolved?.body.contains("驿站东门") == true else {
            throw NotesError.message("无标题备忘录应自动提取首行作为标题。")
        }

        let sampleNotes = [
            NotesRecord(id: "n1", title: "购物清单", folder: "备忘录", locked: false,
                        updatedAt: "2026-12-05 10:00", contents: "牛奶、面包、咖啡豆", contentsTruncated: false),
            NotesRecord(id: "n2", title: "顺丰取件码", folder: "备忘录", locked: false,
                        updatedAt: "2026-12-06 18:30", contents: "菜鸟驿站 5-2-108，周日前取", contentsTruncated: false),
            NotesRecord(id: "n3", title: "义乌供应商联系方式", folder: "工作", locked: false,
                        updatedAt: "2026-12-06 20:00", contents: "国际商贸城二区，王经理 1380000", contentsTruncated: false)
        ]
        let pickupHits = rankCandidates(query: "之前记的快递取件码是多少", notes: sampleNotes)
        guard pickupHits.first?.id == "n2" else {
            throw NotesError.message("自然语言记忆查询应命中顺丰取件码备忘录。")
        }
        let yiwuHits = rankCandidates(query: "上次说的义乌客户电话", notes: sampleNotes)
        guard yiwuHits.first?.id == "n3" else {
            throw NotesError.message("多关键词记忆查询应命中义乌供应商备忘录。")
        }
        let unrelated = rankCandidates(query: "明天航班号", notes: sampleNotes)
        guard unrelated.isEmpty else {
            throw NotesError.message("无关记忆查询不应误匹配备忘录。")
        }
    }

    private struct SearchResult: Encodable {
        let notes: [NotesRecord]
        let more: Bool
    }

    private struct CreateResult: Encodable {
        let action: String
        let note: NotesRecord
    }
}

private enum NotesError: LocalizedError {
    case expired, permission, timeout, unexpected
    case message(String)

    var errorDescription: String? {
        switch self {
        case .expired: "本次请求已结束。"
        case .permission: "请在系统设置的「隐私与安全性 → 自动化」中允许 Plaude 控制备忘录。"
        case .timeout: "备忘录暂未响应，请稍后再试。"
        case .unexpected: "备忘录未能确认操作结果。"
        case .message(let text): text
        }
    }
}

fileprivate struct NotesRecord: Codable, Sendable {
    let id: String
    let title: String
    let folder: String
    let locked: Bool
    let updatedAt: String
    let contents: String?
    let contentsTruncated: Bool

    init(id: String, title: String, folder: String, locked: Bool, updatedAt: String,
         contents: String?, contentsTruncated: Bool) {
        self.id = id
        self.title = title
        self.folder = folder
        self.locked = locked
        self.updatedAt = updatedAt
        self.contents = contents
        self.contentsTruncated = contentsTruncated
    }

    init(_ descriptor: NSAppleEventDescriptor) throws {
        guard let id = descriptor.atIndex(1)?.stringValue, !id.isEmpty,
              let title = descriptor.atIndex(2)?.stringValue,
              let folder = descriptor.atIndex(3)?.stringValue,
              let locked = descriptor.atIndex(4)?.booleanValue else { throw NotesError.unexpected }
        self.id = id
        self.title = title
        self.folder = folder
        self.locked = locked
        self.updatedAt = descriptor.atIndex(5)?.stringValue ?? ""
        if let text = descriptor.atIndex(6)?.stringValue {
            contents = String(text.prefix(2_000))
            contentsTruncated = (descriptor.atIndex(7)?.booleanValue == true) || text.count > 2_000
        } else {
            contents = nil
            contentsTruncated = false
        }
    }

    func shaped(includeContents: Bool, maxCharacters: Int) -> NotesRecord {
        guard includeContents, !locked, let contents else {
            return NotesRecord(id: id, title: title, folder: folder, locked: locked,
                               updatedAt: updatedAt, contents: nil, contentsTruncated: false)
        }
        let truncated = contentsTruncated || contents.count > maxCharacters
        let clipped = contents.count > maxCharacters ? String(contents.prefix(maxCharacters)) : contents
        return NotesRecord(id: id, title: title, folder: folder, locked: locked,
                           updatedAt: updatedAt, contents: clipped, contentsTruncated: truncated)
    }
}

/// NSAppleScript stays on one serial worker so permission dialogs and Notes I/O can never block the orb.
private final class NotesScript: @unchecked Sendable {
    private let worker = DispatchQueue(label: "local.piri.notes", qos: .userInitiated)
    private var compiled: NSAppleScript?

    enum Reply: Sendable {
        case authorized
        case matches([NotesRecord], more: Bool)
        case created(NotesRecord)
    }

    func run(_ arguments: [String], valid: @escaping @MainActor () -> Bool) async throws -> Reply {
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { continuation in
            worker.async { [self] in
                guard DispatchQueue.main.sync(execute: { MainActor.assumeIsolated { valid() } }) else {
                    continuation.resume(throwing: NotesError.expired)
                    return
                }
                continuation.resume(with: Result { try autoreleasepool { try execute(arguments) } })
            }
        }
    }

    private func execute(_ arguments: [String]) throws -> Reply {
        if compiled == nil {
            let script = NSAppleScript(source: Self.source)
            var compileError: NSDictionary?
            guard script?.compileAndReturnError(&compileError) == true else { throw NotesError.unexpected }
            compiled = script
        }

        let event = NSAppleEventDescriptor(
            eventClass: AEEventClass(kASAppleScriptSuite), eventID: AEEventID(kASSubroutineEvent),
            targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        event.setParam(NSAppleEventDescriptor(string: "pirinotes"), forKeyword: AEKeyword(keyASSubroutineName))
        let parameters = NSAppleEventDescriptor.list()
        for (index, argument) in arguments.enumerated() {
            parameters.insert(NSAppleEventDescriptor(string: argument), at: index + 1)
        }
        event.setParam(parameters, forKeyword: AEKeyword(keyDirectObject))

        var executionError: NSDictionary?
        let reply = compiled?.executeAppleEvent(event, error: &executionError)
        if let executionError {
            switch executionError[NSAppleScript.errorNumber] as? Int {
            case -1743, -1744, -10004: throw NotesError.permission
            case -1712: throw NotesError.timeout
            default: throw NotesError.unexpected
            }
        }
        guard let reply else { throw NotesError.unexpected }
        switch reply.atIndex(1)?.stringValue {
        case "authorized":
            return .authorized
        case "matches":
            guard let rows = reply.atIndex(2) else { throw NotesError.unexpected }
            var notes: [NotesRecord] = []
            for index in 0..<rows.numberOfItems {
                guard let row = rows.atIndex(index + 1) else { throw NotesError.unexpected }
                notes.append(try NotesRecord(row))
            }
            return .matches(notes, more: reply.atIndex(3)?.booleanValue == true)
        case "created":
            guard let row = reply.atIndex(2) else { throw NotesError.unexpected }
            return .created(try NotesRecord(row))
        case "default-none": throw NotesError.message("备忘录还没有可用的默认账户或文件夹。")
        case "folder-missing": throw NotesError.message("找不到这个备忘录文件夹。请核对完整名称。")
        case "folder-ambiguous": throw NotesError.message("存在同名的备忘录文件夹。请换用可区分的文件夹名称。")
        case "note-missing": throw NotesError.message("找不到指定的备忘录，请先用 search 查找确认。")
        case "note-ambiguous": throw NotesError.message("找到多条同名备忘录，请先用 search 获取对应 id 再指定更新。")
        case "note-locked": throw NotesError.message("该备忘录已加密锁定，无法直接读取或修改。")
        case "body-query-unavailable": throw NotesError.message("暂时无法查询备忘录正文。可以按标题重新搜索。")
        default: throw NotesError.unexpected
        }
    }

    fileprivate static let source = """
    on piriNotes(actionName, queryOrTitle, folderName, limitOrHTML, includeBodyOrNewTitle, targetID)
        with timeout of 8 seconds
            tell application id "com.apple.Notes"
                if actionName is "authorize" then
                    if not (exists default account) then return {"default-none"}
                    return {"authorized"}
                end if

                set searchScope to it
                if folderName is not "" then
                    set folderMatches to get every folder whose name is folderName
                    set folderCount to count of folderMatches
                    if folderCount = 0 then return {"folder-missing"}
                    if folderCount > 1 then return {"folder-ambiguous"}
                    set searchScope to item 1 of folderMatches
                end if

                if actionName is "create" then
                    if folderName is "" then
                        if not (exists default account) then return {"default-none"}
                        set searchScope to default folder of default account
                        if searchScope is missing value then return {"default-none"}
                    end if
                    set newNote to make new note at searchScope with properties {name:queryOrTitle, body:limitOrHTML}
                    return {"created", my noteRecord(newNote, true)}
                end if

                if actionName is "append" or actionName is "update" then
                    set targetMatches to {}
                    if targetID is not "" then
                        set targetMatches to get every note of searchScope whose id is targetID
                    else if queryOrTitle is not "" then
                        set targetMatches to get every note of searchScope whose name is queryOrTitle
                        if (count of targetMatches) = 0 then
                            set targetMatches to get every note of searchScope whose name contains queryOrTitle
                        end if
                    end if
                    set matchCount to count of targetMatches
                    if matchCount = 0 then return {"note-missing"}
                    if matchCount > 1 then return {"note-ambiguous"}
                    set targetNote to item 1 of targetMatches
                    if password protected of targetNote then return {"note-locked"}
                    if actionName is "append" then
                        set currentBody to body of targetNote
                        if currentBody is missing value then set currentBody to ""
                        set body of targetNote to currentBody & limitOrHTML
                    else
                        if includeBodyOrNewTitle is not "" then
                            set body of targetNote to limitOrHTML
                        else
                            set existingTitle to name of targetNote
                            set body of targetNote to "<div><b>" & my escapeText(existingTitle) & "</b></div>" & limitOrHTML
                        end if
                    end if
                    return {"created", my noteRecord(targetNote, true)}
                end if

                if actionName is "recent_scan" then
                    set allNotes to get every note of searchScope
                    set totalCount to count of allNotes
                    set scanLimit to limitOrHTML as integer
                    set rows to {}
                    repeat with noteRef in allNotes
                        if (count of rows) = scanLimit then exit repeat
                        if not (password protected of noteRef) then
                            set end of rows to my noteRecord(contents of noteRef, true)
                        end if
                    end repeat
                    return {"matches", rows, totalCount > scanLimit}
                end if

                if targetID is not "" then
                    set matchedNotes to get every note of searchScope whose id is targetID
                else if queryOrTitle is "" then
                    set matchedNotes to get every note of searchScope
                else
                    set matchedNotes to get every note of searchScope whose name is queryOrTitle
                    if (count of matchedNotes) = 0 then
                        set matchedNotes to get every note of searchScope whose name contains queryOrTitle
                    end if
                    if (count of matchedNotes) = 0 then
                        try
                            set matchedNotes to get every note of searchScope whose password protected is false and plaintext contains queryOrTitle
                        on error errorText number errorCode
                            if errorCode is in {-1743, -1744, -10004, -1712} then error errorText number errorCode
                            return {"body-query-unavailable"}
                        end try
                    end if
                end if

                set totalMatches to count of matchedNotes
                set resultLimit to limitOrHTML as integer
                set wantBody to includeBodyOrNewTitle is "yes"
                set rows to {}
                repeat with noteRef in matchedNotes
                    if (count of rows) = resultLimit then exit repeat
                    set end of rows to my noteRecord(contents of noteRef, wantBody)
                end repeat
                return {"matches", rows, totalMatches > resultLimit}
            end tell
        end timeout
    end piriNotes

    on noteRecord(noteRef, includeBody)
        tell application id "com.apple.Notes"
            set noteID to id of noteRef
            set noteTitle to name of noteRef
            set noteFolder to name of container of noteRef
            set isLocked to password protected of noteRef
            set modStamp to my formatDate(modification date of noteRef)
            if includeBody and not isLocked then
                set noteText to plaintext of noteRef
                if noteText is missing value then set noteText to ""
                set truncatedText to (count of characters of noteText) > 2000
                if truncatedText then set noteText to text 1 thru 2000 of noteText
                return {noteID, noteTitle, noteFolder, isLocked, modStamp, noteText, truncatedText}
            end if
            return {noteID, noteTitle, noteFolder, isLocked, modStamp}
        end tell
    end noteRecord

    on formatDate(d)
        if d is missing value then return ""
        set y to year of d as integer
        set m to month of d as integer
        set dy to day of d as integer
        set hr to hours of d as integer
        set mn to minutes of d as integer
        return (y as text) & "-" & my pad2(m) & "-" & my pad2(dy) & " " & my pad2(hr) & ":" & my pad2(mn)
    end formatDate

    on pad2(n)
        if n < 10 then return "0" & (n as text)
        return n as text
    end pad2

    on escapeText(rawText)
        set safeText to my replaceAll(rawText, "&", "&amp;")
        set safeText to my replaceAll(safeText, "<", "&lt;")
        set safeText to my replaceAll(safeText, ">", "&gt;")
        return my replaceAll(safeText, quote, "&quot;")
    end escapeText

    on replaceAll(sourceText, findText, replacementText)
        set prevTIDs to AppleScript's text item delimiters
        set AppleScript's text item delimiters to findText
        set parts to text items of sourceText
        set AppleScript's text item delimiters to replacementText
        set joinedText to parts as text
        set AppleScript's text item delimiters to prevTIDs
        return joinedText
    end replaceAll
    """
}

extension PiriNotes {
    // Reuse only the upstream text ranking. This path never constructs a Notes script.
    static func rankLocalFacts(_ query: String, facts: [PlaudeMemory.Fact]) -> [PlaudeMemory.Fact] {
        let rows = facts.map { fact in
            NotesRecord(id: fact.id.uuidString, title: fact.text, folder: "", locked: false,
                        updatedAt: "", contents: nil, contentsTruncated: false)
        }
        let direct = facts.filter { $0.text.localizedStandardContains(query) }
        let ranked = rankCandidates(query: query, notes: rows).compactMap { row in facts.first { $0.id.uuidString == row.id } }
        var seen = Set<UUID>()
        return Array((direct + ranked).filter { seen.insert($0.id).inserted }.prefix(5))
    }

    static func requested(in request: String) -> Bool {
        let forbidden = #"(?:不(?:要|能|准|再|用)|别|禁止|勿|不用|絕不|不要再|never|do not|don't|without).{0,14}(?:备忘录|備忘錄|笔记|筆記|メモ|\bnotes\b)"#
        guard request.range(of: forbidden, options: [.regularExpression, .caseInsensitive]) == nil else { return false }
        return ["备忘录", "備忘錄", "Apple 笔记", "苹果笔记", "蘋果筆記", "メモアプリ", "Apple Notes", "Notes.app", "Notes app", "in Notes", "my notes"]
            .contains { request.localizedStandardContains($0) }
    }
}
