import AppKit
import Carbon
import Foundation

/// Runs the search command declared by the installed Photos application's scripting dictionary.
@MainActor
enum PiriPhotos {
    private static let bundleID = "com.apple.Photos"
    private static let application = URL(fileURLWithPath: "/System/Applications/Photos.app", isDirectory: true)
    private static let worker = DispatchQueue(label: "local.piri.photos", qos: .userInitiated)

    static func search(_ args: [String: Any], valid: @escaping @MainActor () -> Bool) async -> PiToolResult {
        do {
            try checkpoint(valid)
            let request = try Request(args)
            guard Bundle.main.object(forInfoDictionaryKey: "NSAppleEventsUsageDescription") is String else {
                throw Failure("请从 Plaude.app 使用照片搜索，以便 macOS 请求自动化权限。")
            }
            guard Bundle(url: application)?.bundleIdentifier == bundleID else {
                throw Failure("找不到 macOS 自带的照片应用。")
            }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            let process = try await NSWorkspace.shared.openApplication(at: application, configuration: configuration)
            try checkpoint(valid)
            guard process.bundleIdentifier == bundleID,
                  process.bundleURL?.resolvingSymlinksInPath().path == application.resolvingSymlinksInPath().path,
                  !process.isTerminated, process.processIdentifier > 0 else {
                throw Failure("macOS 未返回系统照片应用的进程。")
            }
            let pid = process.processIdentifier
            let found: SearchResult = try await withCheckedThrowingContinuation { continuation in
                worker.async {
                    let current = DispatchQueue.main.sync {
                        MainActor.assumeIsolated { valid() && !process.isTerminated }
                    }
                    guard current else {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    continuation.resume(with: Result { try autoreleasepool { try runSearch(request, pid: pid) } })
                }
            }
            try checkpoint(valid)
            let data = try JSONEncoder().encode(found)
            return .init(text: String(decoding: data, as: UTF8.self),
                         replyCard: .action(.init(title: "照片", detail: "找到 \(found.count) 个项目",
                                                  symbol: "photo.on.rectangle", destination: application)))
        } catch is CancellationError {
            return .init(text: "本次照片搜索已结束。", ok: false)
        } catch {
            return .init(text: error.localizedDescription, ok: false)
        }
    }

    private static func checkpoint(_ valid: () -> Bool) throws {
        guard valid(), !Task.isCancelled else { throw CancellationError() }
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ description: String) { errorDescription = description }

        init(eventCode code: Int) {
            switch code {
            case -1743, -1744, -10004:
                self.init("请在「系统设置 → 隐私与安全性 → 自动化」允许 Plaude 控制照片。")
            case -1712:
                self.init("照片应用的搜索响应超时。图库刚打开时，稍后可以重新搜索。")
            default:
                self.init("照片应用未返回可确认的搜索结果（\(code)）。")
            }
        }
    }

    private struct Request: Sendable {
        let query: String
        let limit: Int

        init(_ args: [String: Any]) throws {
            guard args["action"] as? String == "search", let input = args["query"] as? String else {
                throw Failure("请提供照片搜索关键词，例如人物、地点、拍摄月份或物体。")
            }
            query = input.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty, query.count <= 200, !query.utf8.contains(0) else {
                throw Failure("照片搜索关键词应为 1 到 200 个字符。")
            }
            if let value = args["limit"] {
                guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                      let integer = Int(exactly: number.doubleValue), (1...20).contains(integer) else {
                    throw Failure("照片结果数量应为 1 到 20 的整数。")
                }
                limit = integer
            } else {
                limit = 6
            }
        }
    }

    private struct Item: Encodable, Sendable {
        let id: String?
        let filename: String?
    }

    private struct SearchResult: Encodable, Sendable {
        let source = "照片"
        let query: String
        let count: Int
        let items: [Item]
        let truncated: Bool
    }

    private nonisolated static func searchEvent(_ query: String, target: NSAppleEventDescriptor) -> NSAppleEventDescriptor {
        // Photos.sdef declares search as IPXS/srch and its named text argument as pTrm.
        let event = makeEvent(0x49505853, id: 0x73726368, target: target)
        event.setParam(NSAppleEventDescriptor(string: query), forKeyword: 0x7054726d)
        return event
    }

    private nonisolated static func makeEvent(_ eventClass: AEEventClass, id: AEEventID,
                                              target: NSAppleEventDescriptor) -> NSAppleEventDescriptor {
        NSAppleEventDescriptor(eventClass: eventClass, eventID: id, targetDescriptor: target,
                               returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
    }

    private nonisolated static func send(_ event: NSAppleEventDescriptor, timeout: TimeInterval,
                                         allowInteraction: Bool) throws -> NSAppleEventDescriptor {
        let reply: NSAppleEventDescriptor
        do {
            reply = try event.sendEvent(options: [.waitForReply, allowInteraction ? .canInteract : .neverInteract], timeout: timeout)
        } catch {
            throw Failure(eventCode: (error as NSError).code)
        }
        if let code = reply.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber))?.int32Value, code != 0 {
            throw Failure(eventCode: Int(code))
        }
        guard let item = reply.paramDescriptor(forKeyword: AEKeyword(keyDirectObject)) else {
            throw Failure("照片应用没有提供搜索数据。")
        }
        return item
    }

    private nonisolated static func runSearch(_ request: Request, pid: pid_t) throws -> SearchResult {
        let target = NSAppleEventDescriptor(processIdentifier: pid)
        let items = try send(searchEvent(request.query, target: target), timeout: 12, allowInteraction: true)
        guard items.descriptorType == DescType(typeAEList) else {
            throw Failure("照片应用没有返回有效的项目清单。")
        }
        let count = items.numberOfItems
        let deadline = ContinuousClock.now + .seconds(1)
        let records = (0..<min(count, request.limit)).compactMap { offset -> Item? in
            guard let media = items.atIndex(offset + 1), media.descriptorType == DescType(typeObjectSpecifier) else { return nil }
            let id = media.forKeyword(AEKeyword(keyAEKeyForm))?.enumCodeValue == OSType(formUniqueID)
                ? media.forKeyword(AEKeyword(keyAEKeyData))?.stringValue : nil
            let filename = ContinuousClock.now < deadline ? name(of: media, target: target) : nil
            guard id != nil || filename != nil else { return nil }
            return Item(id: id, filename: filename)
        }
        return SearchResult(query: request.query, count: count, items: records, truncated: records.count < count)
    }

    private nonisolated static func name(of media: NSAppleEventDescriptor, target: NSAppleEventDescriptor) -> String? {
        let property = NSAppleEventDescriptor.record()
        property.setDescriptor(NSAppleEventDescriptor(typeCode: DescType(cProperty)), forKeyword: AEKeyword(keyAEDesiredClass))
        property.setDescriptor(NSAppleEventDescriptor(enumCode: DescType(formPropertyID)), forKeyword: AEKeyword(keyAEKeyForm))
        property.setDescriptor(NSAppleEventDescriptor(typeCode: 0x66696c6e), forKeyword: AEKeyword(keyAEKeyData)) // filn, filename
        property.setDescriptor(media, forKeyword: AEKeyword(keyAEContainer))
        guard let specifier = property.coerce(toDescriptorType: DescType(typeObjectSpecifier)) else { return nil }
        let event = makeEvent(AEEventClass(kAECoreSuite), id: AEEventID(kAEGetData), target: target)
        event.setParam(specifier, forKeyword: AEKeyword(keyDirectObject))
        guard let value = try? send(event, timeout: 0.3, allowInteraction: false).stringValue,
              !value.isEmpty else { return nil }
        return String(value.prefix(250))
    }

    /// Exercises the shipped Photos command signature without launching Photos or prompting for access.
    nonisolated static func selfTest() throws {
        let query = "上海夏天，\"海边\""
        let target = NSAppleEventDescriptor(bundleIdentifier: "com.apple.Photos")
        let event = searchEvent(query, target: target)
        guard event.eventClass == 0x49505853, event.eventID == 0x73726368,
              event.paramDescriptor(forKeyword: 0x7054726d)?.stringValue == query,
              (try? Request(["action": "search", "query": " "])) == nil else {
            throw Failure("照片搜索 Apple Event 自检失败。")
        }
    }
}
