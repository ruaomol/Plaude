import AppKit
import Carbon
import CoreFoundation
import Foundation

/// Reads the native Mail inbox through its Apple Events interface. Only a selected result exposes a body.
@MainActor
final class PiriMail {
    private let bridge = MailScript()
    private var recent: [Message] = []
    private(set) var readEvidence: PiriMailEvidence?
    private var evidenceVersion = 0

    func clearEvidence() {
        readEvidence = nil
        evidenceVersion &+= 1
    }

    func handle(_ args: [String: Any], valid: @escaping @MainActor () -> Bool) async -> PiToolResult {
        do {
            try checkpoint(valid)
            let action = try Self.text("action", args, max: 12) ?? "search"
            switch action {
            case "search":
                clearEvidence()
                let query = try Query(args)
                let found = try await bridge.search(query, valid: valid)
                try checkpoint(valid)
                let result = Self.searchResult(found, query: query)
                let newIDs = Set(result.messages.map(\.id))
                recent = Array((result.messages + recent.filter { !newIDs.contains($0.id) }).prefix(50))
                return try response(result, message: result.messages.count == 1 ? result.messages.first : nil)

            case "read", "open":
                if action == "read" { clearEvidence() }
                guard let id = try Self.text("id", args, max: 998), let match = recent.first(where: { $0.id == id }) else {
                    throw Failure("请先搜索邮件，再使用结果中的邮件 id。")
                }
                if action == "read" {
                    let version = evidenceVersion
                    let body = try await bridge.read(match, valid: valid)
                    try checkpoint(valid)
                    guard evidenceVersion == version else { throw CancellationError() }
                    let receipt = try response(body, message: body.message)
                    readEvidence = .init(source: body.message.sourceURL, subject: body.message.subject, body: body.body)
                    return receipt
                }
                guard NSWorkspace.shared.open(match.sourceURL) else {
                    throw Failure("macOS 暂未接受打开原邮件的请求。")
                }
                return try response(OpenResult(message: match), message: match)

            default:
                throw Failure("邮件操作支持 search（查找）、read（读正文）和 open（打开原邮件）。")
            }
        } catch is CancellationError {
            return .init(text: "本次邮件请求已结束。", ok: false)
        } catch {
            return .init(text: error.localizedDescription, ok: false)
        }
    }

    private func checkpoint(_ valid: () -> Bool) throws {
        guard valid(), !Task.isCancelled else { throw CancellationError() }
    }

    private func response(_ result: some Encodable, message: Message?) throws -> PiToolResult {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .iso8601
        let card = message.map { message in
            PiriReplyCard.action(.init(title: message.subject.isEmpty ? "原邮件" : message.subject,
                                       detail: "Apple Mail · \(message.sender)",
                                       symbol: "envelope", destination: message.sourceURL))
        }
        return .init(text: String(decoding: try encoder.encode(result), as: UTF8.self), replyCard: card)
    }

    fileprivate nonisolated static func text(_ key: String, _ args: [String: Any], max: Int) throws -> String? {
        guard let value = args[key] else { return nil }
        guard let value = value as? String, value.count <= max, !value.utf8.contains(0) else {
            throw Failure("邮件参数 \(key) 需要是不超过 \(max) 字的文字。")
        }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    fileprivate nonisolated static func sourceURL(_ header: String) -> (id: String, url: URL)? {
        var id = header.trimmingCharacters(in: .whitespacesAndNewlines)
        if id.hasPrefix("<"), id.hasSuffix(">") { id = String(id.dropFirst().dropLast()) }
        guard id.utf8.count <= 998, id.contains("@"),
              id.unicodeScalars.allSatisfy({ (33...126).contains($0.value) && $0 != "<" && $0 != ">" }),
              let encoded = "<\(id)>".addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn:
                    "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")),
              let url = URL(string: "message://\(encoded)") else { return nil }
        return (id, url)
    }

    private nonisolated static func searchResult(_ scan: MailScript.Scan, query: Query) -> SearchResult {
        var seen = Set<String>()
        let ranked = scan.messages.sorted { lhs, rhs in
            lhs.receivedAt == rhs.receivedAt ? lhs.id < rhs.id : lhs.receivedAt > rhs.receivedAt
        }
        let matched = ranked.filter { message in
            (!query.pdfOnly || message.attachments?.contains(where: \.isPDF) == true)
                && seen.insert(message.id).inserted
        }
        return .init(start: query.lower, end: query.upper, messages: Array(matched.prefix(query.limit)),
                     more: matched.count > query.limit, partial: scan.partial || (query.pdfOnly && ranked.contains {
                         $0.attachmentsIncomplete && $0.attachments?.contains(where: \.isPDF) != true
                     }))
    }

    nonisolated static func selfTest() throws {
        var error: NSDictionary?
        guard NSAppleScript(source: MailScript.source)?.compileAndReturnError(&error) == true else {
            throw Failure("MailScript 编译失败：\(error ?? [:])")
        }

        let date = Date(timeIntervalSince1970: 1_797_591_600)
        let query = try Query(["sender": "Jeremy", "attachment": "pdf", "limit": 1], now: date)
        let old = try Message(Self.fixture(header: "<old+route@example.invalid>", date: date.addingTimeInterval(-3600),
            name: "report.PDF", type: "application/octet-stream"))
        let newer = try Message(Self.fixture(header: "latest@example.invalid", date: date,
            name: "document", type: "application/pdf; name=document"))
        let incorrect = try Message(Self.fixture(header: "doc@example.invalid", date: date.addingTimeInterval(3600),
            name: "report.docx", type: "application/octet-stream"))
        let result = searchResult(.init(messages: [old, incorrect, newer], partial: false), query: query)
        guard query.sender == "Jeremy", query.subject.isEmpty, query.pdfOnly,
              query.lower < date, result.messages.map(\.id) == [newer.id], result.more, !result.partial,
              old.sourceURL.absoluteString == "message://%3Cold%2Broute%40example.invalid%3E",
              sourceURL("x@example.invalid>/?open=https://example.invalid") == nil else {
            throw Failure("Mail 搜索结果应按接收时间排列，识别 MIME 或扩展名为 PDF 的附件，并生成编码过的原件链接。")
        }
    }

    private nonisolated static func fixture(header: String, date: Date, name: String, type: String) -> NSAppleEventDescriptor {
        let attachments = NSAppleEventDescriptor.list()
        let attachment = NSAppleEventDescriptor.list()
        attachment.insert(.init(string: name), at: 1)
        attachment.insert(.init(string: type), at: 2)
        attachments.insert(attachment, at: 1)
        let row = NSAppleEventDescriptor.list()
        let fields: [NSAppleEventDescriptor] = [.init(int32: 42), .init(string: header),
            .init(string: "Quarterly report"), .init(string: "Jeremy <jeremy@example.invalid>"),
            .init(date: date), attachments, .init(boolean: false)]
        for (offset, descriptor) in fields.enumerated() { row.insert(descriptor, at: offset + 1) }
        return row
    }
}

private struct Query: Sendable {
    let sender: String
    let subject: String
    let lower: Date
    let upper: Date
    let pdfOnly: Bool
    let limit: Int

    init(_ args: [String: Any], now: Date = .now) throws {
        sender = try PiriMail.text("sender", args, max: 180) ?? ""
        subject = try PiriMail.text("subject", args, max: 200) ?? ""
        let attachment = try PiriMail.text("attachment", args, max: 12)?.lowercased()
        guard attachment == nil || attachment == "pdf" else { throw Failure("目前支持 PDF 附件筛选。") }
        pdfOnly = attachment == "pdf"

        let start = try Self.date("start", args)
        let end = try Self.date("end", args)
        guard !sender.isEmpty || !subject.isEmpty || pdfOnly || start != nil || end != nil else {
            throw Failure("请提供邮件的发件人、主题、日期范围或 PDF 附件条件。")
        }
        upper = end ?? now
        lower = start ?? upper.addingTimeInterval(-30 * 86_400)
        guard lower < upper else { throw Failure("邮件查找的结束时间须晚于开始时间。") }

        if let raw = args["limit"] {
            guard let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                  let number = Int(exactly: number.doubleValue), (1...10).contains(number) else {
                throw Failure("邮件结果数量需要是 1 到 10 的整数。")
            }
            limit = number
        } else {
            limit = 5
        }
    }

    private nonisolated static func date(_ key: String, _ args: [String: Any]) throws -> Date? {
        guard let input = try PiriMail.text(key, args, max: 40) else { return nil }
        guard let parsed = PiriAgenda.parseDate(input, timeZone: .current) else {
            throw Failure("邮件参数 \(key) 需要日期 YYYY-MM-DD 或带时区的 ISO 8601 时间。")
        }
        return parsed.date
    }
}

private struct Message: Encodable, Sendable {
    let id: String
    let subject: String
    let sender: String
    let receivedAt: Date
    let attachments: [Attachment]?
    let attachmentsIncomplete: Bool
    let sourceURL: URL
    let nativeID: Int32
    let nativeHeader: String

    // Native locator stays internal and is never accepted from the model.
    enum CodingKeys: String, CodingKey {
        case id, subject, sender, receivedAt, attachments, attachmentsIncomplete
        case sourceURL = "sourceUrl"
    }

    init(_ row: NSAppleEventDescriptor) throws {
        guard let nativeID = row.atIndex(1)?.int32Value, nativeID > 0,
              let header = row.atIndex(2)?.stringValue, let source = PiriMail.sourceURL(header),
              let receivedAt = row.atIndex(5)?.dateValue else { throw Failure("Apple Mail 未返回完整的原件定位信息。") }
        self.nativeID = nativeID
        nativeHeader = header
        id = source.id
        sourceURL = source.url
        subject = String((row.atIndex(3)?.stringValue ?? "").prefix(400))
        sender = String((row.atIndex(4)?.stringValue ?? "").prefix(320))
        self.receivedAt = receivedAt
        attachments = row.atIndex(6).flatMap(Attachment.list)
        attachmentsIncomplete = row.atIndex(7)?.booleanValue == true
    }
}

private struct Attachment: Encodable, Sendable {
    let name: String
    let mimeType: String

    var isPDF: Bool {
        let mime = mimeType.split(separator: ";", maxSplits: 1).first?.trimmingCharacters(in: .whitespaces).lowercased()
        return mime == "application/pdf" || name.lowercased().hasSuffix(".pdf")
    }

    static func list(_ descriptor: NSAppleEventDescriptor) -> [Attachment]? {
        guard descriptor.descriptorType == typeAEList else { return nil }
        return (1..<(descriptor.numberOfItems + 1)).compactMap { index in
            guard let row = descriptor.atIndex(index) else { return nil }
            let name = row.atIndex(1)?.stringValue ?? ""
            let mime = row.atIndex(2)?.stringValue ?? ""
            guard !name.isEmpty || !mime.isEmpty else { return nil }
            return .init(name: String(name.prefix(220)), mimeType: String(mime.prefix(150)))
        }
    }
}

private struct SearchResult: Encodable {
    let scope = "inbox"
    let start: Date
    let end: Date
    let messages: [Message]
    let more: Bool
    let partial: Bool
}

private struct ReadResult: Encodable, Sendable {
    let message: Message
    let body: String
    let bodyTruncated: Bool
}

private struct OpenResult: Encodable {
    let status = "requested_open"
    let message: Message
}

private struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ description: String) { errorDescription = description }

    init(code: Int) {
        switch code {
        case -1743, -1744, -10004:
            self.init("请在「系统设置 → 隐私与安全性 → 自动化」中允许 Plaude 访问 Apple Mail。")
        case -1712:
            self.init("Apple Mail 搜索或读取超时。可稍后用更窄的发件人、主题或日期范围重试。")
        default:
            self.init("Apple Mail 未能完成本次操作（\(code)）。")
        }
    }
}

/// Serial worker for the compiled script. Runtime inputs are typed Apple Event parameters.
private final class MailScript: @unchecked Sendable {
    private let worker = DispatchQueue(label: "local.piri.mail", qos: .userInitiated)
    private var compiled: NSAppleScript?

    struct Scan: Sendable {
        let messages: [Message]
        let partial: Bool
    }

    func search(_ query: Query, valid: @escaping @MainActor () -> Bool) async throws -> Scan {
        try await run(valid: valid) {
            let reply = try self.execute("pirimailsearch", [.init(string: query.sender), .init(string: query.subject),
                .init(date: query.lower), .init(date: query.upper), .init(boolean: query.pdfOnly)])
            guard let rows = reply.atIndex(1), let partial = reply.atIndex(2)?.booleanValue else {
                throw Failure("Apple Mail 未返回可确认的搜索结果。")
            }
            let messages = (1..<(rows.numberOfItems + 1)).compactMap { index in
                rows.atIndex(index).flatMap { try? Message($0) }
            }
            return .init(messages: messages, partial: partial || messages.count != rows.numberOfItems)
        }
    }

    func read(_ message: Message, valid: @escaping @MainActor () -> Bool) async throws -> ReadResult {
        try await run(valid: valid) {
            let reply = try self.execute("pirimailread", [.init(int32: message.nativeID), .init(string: message.nativeHeader)])
            guard reply.atIndex(1)?.stringValue == "found", let messageData = reply.atIndex(2),
                  let body = reply.atIndex(3)?.stringValue else {
                throw Failure("原邮件已移动、暂不可用或收件箱已更新。请重新查找。")
            }
            let updated = try Message(messageData)
            return .init(message: updated, body: body, bodyTruncated: reply.atIndex(4)?.booleanValue == true)
        }
    }

    private func run<T: Sendable>(valid: @escaping @MainActor () -> Bool,
                                  _ operation: @escaping @Sendable () throws -> T) async throws -> T {
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { continuation in
            worker.async {
                guard DispatchQueue.main.sync(execute: { MainActor.assumeIsolated { valid() } }) else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                continuation.resume(with: Result { try autoreleasepool(invoking: operation) })
            }
        }
    }

    private func execute(_ handler: String, _ arguments: [NSAppleEventDescriptor]) throws -> NSAppleEventDescriptor {
        guard Bundle.main.object(forInfoDictionaryKey: "NSAppleEventsUsageDescription") is String else {
            throw Failure("请从打包后的 Plaude.app 使用邮件查找，以便 macOS 请求自动化权限。")
        }
        if compiled == nil {
            let script = NSAppleScript(source: Self.source)
            var error: NSDictionary?
            guard script?.compileAndReturnError(&error) == true else {
                throw Failure("Apple Mail 自动化脚本未能加载。")
            }
            compiled = script
        }
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kASAppleScriptSuite),
            eventID: AEEventID(kASSubroutineEvent), targetDescriptor: nil,
            returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(.init(string: handler), forKeyword: AEKeyword(keyASSubroutineName))
        let list = NSAppleEventDescriptor.list()
        for (index, argument) in arguments.enumerated() { list.insert(argument, at: index + 1) }
        event.setParam(list, forKeyword: AEKeyword(keyDirectObject))
        var error: NSDictionary?
        let reply = compiled?.executeAppleEvent(event, error: &error)
        if let code = error?[NSAppleScript.errorNumber] as? Int { throw Failure(code: code) }
        guard let reply else { throw Failure("Apple Mail 未返回可确认的结果。") }
        return reply
    }

    static let source = #"""
    on pirimailsearch(senderText, subjectText, lowerDate, upperDate, wantsPDF)
        with timeout of 8 seconds
            tell application id "com.apple.mail"
                if senderText is "" and subjectText is "" then
                    set hits to (get every message of inbox whose date received ≥ lowerDate and date received < upperDate)
                else if senderText is "" then
                    set hits to (get every message of inbox whose date received ≥ lowerDate and date received < upperDate and subject contains subjectText)
                else if subjectText is "" then
                    set hits to (get every message of inbox whose date received ≥ lowerDate and date received < upperDate and sender contains senderText)
                else
                    set hits to (get every message of inbox whose date received ≥ lowerDate and date received < upperDate and subject contains subjectText and sender contains senderText)
                end if
            end tell
        end timeout
        set scanCount to count of hits
        set partialScan to scanCount > 40
        if partialScan then set scanCount to 40
        set deadline to (current date) + 8
        set rows to {}
        repeat with i from 1 to scanCount
            if (current date) ≥ deadline then
                set partialScan to true
                exit repeat
            end if
            try
                set end of rows to my mailSummary(item i of hits, wantsPDF, 2)
            on error errorText number errorCode
                if errorCode is not in {-1712, -1728} then error errorText number errorCode
                set partialScan to true
                if errorCode = -1712 then exit repeat
            end try
        end repeat
        return {rows, partialScan}
    end pirimailsearch

    on pirimailread(localID, originalHeader)
        with timeout of 4 seconds
            tell application id "com.apple.mail"
                set mailRef to a reference to «class mssg» id localID of inbox
                try
                    set verifiedHeader to get message id of mailRef
                on error errorText number errorCode
                    if errorCode is -1728 or errorCode is -1719 then return {"missing"}
                    error errorText number errorCode
                end try
                considering case
                    if verifiedHeader is not originalHeader then return {"missing"}
                end considering
                set bodyText to content of mailRef as text
                set clipped to (length of bodyText > 6000)
                if clipped then set bodyText to text 1 thru 6000 of bodyText
            end tell
        end timeout
        set row to my mailSummary(mailRef, true, 4)
        if item 2 of row is not originalHeader then return {"missing"}
        return {"found", row, bodyText, clipped}
    end pirimailread

    on mailSummary(mailRef, inspectAttachments, secondsPerEvent)
        with timeout of secondsPerEvent seconds
            tell application id "com.apple.mail"
                set row to {id of mailRef, message id of mailRef, subject of mailRef, sender of mailRef, date received of mailRef}
                if not inspectAttachments then return row & {missing value, false}
                set names to get name of every mail attachment of mailRef
                set types to get MIME type of every mail attachment of mailRef
            end tell
        end timeout
        set attachmentCount to count of names
        set clipped to attachmentCount > 20
        if clipped then set attachmentCount to 20
        set attachments to {}
        repeat with i from 1 to attachmentCount
            set attachmentType to ""
            if i ≤ (count of types) then set attachmentType to item i of types
            set end of attachments to {item i of names, attachmentType}
        end repeat
        return row & {attachments, clipped}
    end mailSummary
    """#
}
