import CoreFoundation
import CryptoKit
import Foundation
import UserNotifications

/// Shared with the app’s single notification delegate, not used to authorize mutations.
package enum CuetLocalReminderNotification {
    package static let prefix = "plaude.cuet.reminder.v1."
    package static func owns(_ identifier: String) -> Bool { identifier.hasPrefix(prefix) }
}

/// Cuet's local notification queue is separate from Clock, EventKit and task alerts.
@MainActor
final class PiriCuetReminders {
    static let shared = PiriCuetReminders(backend: .native)
    private static let fireKey = "cuetReminderFire"
    private static let createdKey = "cuetReminderCreated"

    struct Scope {
        let profile: String?
        let channel: String
        var mayRequestPermission = true

        fileprivate var prefix: String {
            let profile = profile ?? ""
            let identity = "\(profile.utf8.count):\(profile)\(channel)"
            let hash = SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
            return CuetLocalReminderNotification.prefix + hash + "."
        }
    }

    struct Pending: Equatable {
        let id: String
        let created: Date
        let fire: Date
    }

    struct Backend {
        var authorize: @MainActor (_ mayRequestPermission: Bool, _ valid: @MainActor () -> Bool) async throws -> Bool
        var pending: @MainActor () async throws -> [Pending]
        var add: @MainActor (_ id: String, _ seconds: Int, _ created: Date) async throws -> Void
        var remove: @MainActor (_ exactID: String) async throws -> Void

        static var native: Self {
            .init(authorize: { mayRequestPermission, valid in
                guard valid(), !Task.isCancelled else { throw CancellationError() }
                return try await CuetNotificationSender.call([mayRequestPermission ? "authorize" : "status"], as: Bool.self)
            }, pending: {
                let newRequests = try await CuetNotificationSender.call(["pending"], as: [CuetNotificationSender.Receipt].self)
                // Keep old pre-upgrade timers cancellable until their existing deadline.
                let oldRequests = await (try PiriCuetReminders.center()).pendingNotificationRequests()
                return newRequests.map { .init(id: $0.id, created: $0.created, fire: $0.fire) }
                    + oldRequests.compactMap { request in
                        guard CuetLocalReminderNotification.owns(request.identifier),
                              let created = request.content.userInfo[PiriCuetReminders.createdKey] as? TimeInterval,
                              let fire = request.content.userInfo[PiriCuetReminders.fireKey] as? TimeInterval,
                              created.isFinite, fire.isFinite, fire > created,
                              let trigger = request.trigger as? UNTimeIntervalNotificationTrigger, !trigger.repeats
                        else { return nil }
                        return Pending(id: request.identifier, created: Date(timeIntervalSince1970: created),
                                       fire: Date(timeIntervalSince1970: fire))
                    }
            }, add: { id, seconds, created in
                let language = Locale.preferredLanguages.first?.prefix(2) ?? "zh"
                let locale = ["en", "ja"].contains(String(language)) ? String(language) : "zh"
                guard try await CuetNotificationSender.call(["add", id, String(seconds),
                    String(created.timeIntervalSince1970), locale], as: Bool.self)
                else { throw CuetNotificationSender.Failure.unsuccessful }
            }, remove: { id in
                guard try await CuetNotificationSender.call(["remove", id], as: Bool.self)
                else { throw CuetNotificationSender.Failure.unsuccessful }
                try PiriCuetReminders.center().removePendingNotificationRequests(withIdentifiers: [id])
            })
        }
    }

    private enum Failure: Error { case unbundled }
    private let backend: Backend
    private let now: () -> Date
    private var busy = false

    init(backend: Backend, now: @escaping () -> Date = Date.init) {
        self.backend = backend
        self.now = now
    }

    static func seconds(_ value: Any?) -> Int? {
        guard let value = value as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(),
              value.doubleValue.isFinite, value.doubleValue.rounded() == value.doubleValue,
              (1...31_536_000).contains(value.doubleValue) else { return nil }
        return value.intValue
    }

    func handle(_ args: [String: Any], scope: Scope, valid: @escaping @MainActor () -> Bool) async -> PiToolResult {
        guard valid(), !Task.isCancelled else { return expired }
        guard !busy else { return failure("另一项 Cuet 提醒操作正在处理，请稍后查看。") }
        busy = true
        defer { busy = false }
        do {
            switch args["action"] as? String {
            case "start":
                guard let seconds = Self.seconds(args["seconds"]) else {
                    return failure("请提供 1 秒到 365 天之间的整秒时长。")
                }
                let granted = try await backend.authorize(scope.mayRequestPermission, valid)
                guard valid(), !Task.isCancelled else { return expired }
                guard granted else { return failure("未设置提醒。请在 macOS「系统设置 → 通知 → Cuet」允许通知。") }
                let id = scope.prefix + UUID().uuidString.lowercased()
                try await backend.add(id, seconds, now())
                if !valid() || Task.isCancelled {
                    // Only roll back the exact request created in this expired turn.
                    try? await backend.remove(id)
                    return expired
                }
                return .init(text: "好，\(Self.duration(seconds))后提醒你。")
            case "list":
                let items = try await pending(scope)
                guard valid(), !Task.isCancelled else { return expired }
                let lines = items.sorted { $0.fire < $1.fire }.map {
                    "\(Self.shortID($0.id)) · \($0.fire.formatted(date: .abbreviated, time: .standard))"
                }
                return .init(text: lines.isEmpty ? "当前对话没有待发出的 Cuet 提醒。"
                    : "当前对话的 Cuet 提醒：\n" + lines.joined(separator: "\n"))
            case "cancel":
                let id = args["id"] as? String
                let selection = args["selection"] as? String
                guard (id != nil && selection == nil) || (id == nil && selection == "last") else {
                    return failure("请指定提醒的完整编号，或明确取消最近设置的一条。")
                }
                if let id, UUID(uuidString: id) == nil {
                    return failure("请使用完整的 Cuet 提醒编号。")
                }
                let items = try await pending(scope)
                guard valid(), !Task.isCancelled else { return expired }
                let target = id.flatMap { value in items.first { Self.shortID($0.id) == value.lowercased() } }
                    ?? (selection == "last" ? items.max(by: { $0.created < $1.created }) : nil)
                guard let target else { return failure("当前对话中没有这条仍待发出的 Cuet 提醒。") }
                guard target.fire > now() else { return failure("提醒已经到时间，无法确认还能取消。") }
                try await backend.remove(target.id)
                let removed = try await !pending(scope).contains { $0.id == target.id }
                guard valid(), !Task.isCancelled else { return expired }
                guard removed, target.fire > now() else {
                    return failure("已请求取消，但没能确认提醒在发出前取消。")
                }
                return .init(text: "已取消提醒。")
            default:
                return failure("请选择设置、查看或取消 Cuet 提醒。")
            }
        } catch Failure.unbundled {
            return failure("当前运行方式不支持 Cuet 系统通知，未完成提醒操作。")
        } catch {
            return valid() && !Task.isCancelled ? failure("macOS 通知服务未能完成这项提醒操作。") : expired
        }
    }

    private func pending(_ scope: Scope) async throws -> [Pending] {
        let items = try await backend.pending()
        let prefix = scope.prefix
        let time = now()
        return items.filter { item in
            item.id.hasPrefix(prefix) && UUID(uuidString: String(item.id.dropFirst(prefix.count))) != nil && item.fire > time
        }
    }

    private static func center() throws -> UNUserNotificationCenter {
        guard Bundle.main.bundleURL.pathExtension == "app", Bundle.main.bundleIdentifier != nil else {
            throw Failure.unbundled
        }
        return .current()
    }

    private static func shortID(_ id: String) -> String { String(id.split(separator: ".").last ?? "") }
    private static func duration(_ seconds: Int) -> String {
        let values = [seconds / 86_400, seconds / 3_600 % 24, seconds / 60 % 60, seconds % 60]
        return zip(values, [" 天", " 小时", " 分钟", " 秒"]).filter { $0.0 > 0 }
            .map { "\($0.0)\($0.1)" }.joined(separator: " ")
    }
    private var expired: PiToolResult { failure("原提醒请求已结束。") }
    private func failure(_ text: String) -> PiToolResult { .init(text: text, ok: false) }
}
