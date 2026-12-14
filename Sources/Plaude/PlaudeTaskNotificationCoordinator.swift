import AppKit
import CryptoKit
import Foundation
import UserNotifications

/// The notification center receives only an opaque identifier and generic
/// copy. User approval and routing remain native app operations.
@MainActor
protocol PlaudeTaskNotificationTransport: AnyObject {
    func authorizationStatus() async -> UNAuthorizationStatus
    func requestAuthorization() async
    func add(_ request: UNNotificationRequest) async throws
    func remove(_ identifiers: [String])
    func install(_ delegate: any UNUserNotificationCenterDelegate)
}

@MainActor
private final class PlaudeSystemTaskNotifications: PlaudeTaskNotificationTransport {
    private lazy var center = UNUserNotificationCenter.current()
    func authorizationStatus() async -> UNAuthorizationStatus {
        await center.notificationSettings().authorizationStatus
    }
    func requestAuthorization() async {
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
    }
    func add(_ request: UNNotificationRequest) async throws { try await center.add(request) }
    func remove(_ identifiers: [String]) {
        guard !identifiers.isEmpty else { return }
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
    }
    func install(_ delegate: any UNUserNotificationCenterDelegate) { center.delegate = delegate }
}

@MainActor
final class PlaudeTaskNotificationCoordinator: NSObject, UNUserNotificationCenterDelegate {
    enum Kind: String, Codable, Equatable, Sendable {
        case completed, failed, review, approval

        fileprivate func body(locale: String) -> String {
            let locale = locale.lowercased()
            if locale.hasPrefix("zh") {
                let traditional = locale.contains("hant") || locale.contains("tw") || locale.contains("hk")
                if traditional {
                    switch self {
                    case .completed: return "一項背景任務已完成。"
                    case .failed: return "一項背景任務未完成。"
                    case .review: return "一項背景任務需要檢查。"
                    case .approval: return "一項背景任務正在等待確認。"
                    }
                }
                switch self {
                case .completed: return "一项后台任务已完成。"
                case .failed: return "一项后台任务未完成。"
                case .review: return "一项后台任务需要核对。"
                case .approval: return "一项后台任务正在等待确认。"
                }
            }
            if locale.hasPrefix("ja") {
                switch self {
                case .completed: return "バックグラウンドタスクが完了しました。"
                case .failed: return "バックグラウンドタスクを完了できませんでした。"
                case .review: return "バックグラウンドタスクの確認が必要です。"
                case .approval: return "バックグラウンドタスクが承認を待っています。"
                }
            }
            switch self {
            case .completed: return "A background task finished."
            case .failed: return "A background task couldn’t finish."
            case .review: return "A background task needs review."
            case .approval: return "A background task is waiting for approval."
            }
        }
    }

    struct Route: Codable, Equatable, Sendable {
        enum Target: String, Codable, Equatable, Sendable { case pots, workspace, cuet }

        let target: Target
        let owner: String
        let jobID: String
        let channel: String
        let run: Int
        let revision: String?

        init(target: Target = .pots, owner: String, jobID: String, channel: String, run: Int, revision: String? = nil) {
            self.target = target
            self.owner = owner
            self.jobID = jobID
            self.channel = channel
            self.run = run
            self.revision = revision
        }

        fileprivate func isValid(for kind: Kind) -> Bool {
            func safe(_ value: String, max: Int, allowEmpty: Bool = false) -> Bool {
                (allowEmpty || !value.isEmpty) && value.utf8.count <= max &&
                    !value.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
            }
            guard safe(owner, max: 512, allowEmpty: true), safe(jobID, max: 512),
                  safe(channel, max: 512, allowEmpty: target == .workspace), run >= 0,
                  revision.map({ safe($0, max: 1024) }) ?? (kind != .approval) else { return false }
            return target != .pots || UUID(uuidString: jobID) != nil
        }
    }

    struct Event: Equatable, Sendable {
        let route: Route
        let kind: Kind
        let occurredAt: Date

        init(route: Route, kind: Kind, occurredAt: Date = .now) {
            self.route = route
            self.kind = kind
            self.occurredAt = occurredAt
        }
    }

    private struct Identity: Codable { let route: Route; let kind: Kind }
    private struct Record: Codable {
        let key: String
        let identifier: String
        let route: Route
        let postedAt: Date
        var actionable: Bool
    }

    static let shared = PlaudeTaskNotificationCoordinator(
        transport: PlaudeSystemTaskNotifications(), defaults: .standard,
        isForeground: { NSApp?.isActive == true }
    )
    private nonisolated static let prefix = "plaude.task-alert.v1."
    private static let storedRecordsKey = "plaudeTaskNativeNotificationReceiptsV1"
    private static let recordLimit = 512
    private let transport: any PlaudeTaskNotificationTransport
    private let defaults: UserDefaults
    private let isForeground: () -> Bool
    private var records: [String: Record]
    private var sending = Set<String>()
    private var enabled = false
    private var owner: String?
    private var localeIdentifier = Locale.preferredLanguages.first ?? "en"
    private var scope = UUID()
    private var pendingClick: String?
    private var configured = false

    var onOpen: ((Route) -> Void)? { didSet { flushClick() } }
    // The app installs a single center delegate. Any additional local
    // notification family gets its own opt-in prefix handler, not task access.
    var onOtherDefaultOpen: ((String) -> Void)?
    var otherForegroundPresentation: ((String) -> UNNotificationPresentationOptions)?

    init(transport: any PlaudeTaskNotificationTransport, defaults: UserDefaults, isForeground: @escaping () -> Bool) {
        self.transport = transport
        self.defaults = defaults
        self.isForeground = isForeground
        if let stored = defaults.data(forKey: Self.storedRecordsKey),
           let values = try? JSONDecoder().decode([Record].self, from: stored) {
            records = Dictionary(values.prefix(Self.recordLimit).map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        } else { records = [:] }
        super.init()
    }

    /// Install early in app startup. This never requests permission.
    func installDelegate() { transport.install(self) }

    func configure(enabled: Bool, owner: String?, localeIdentifier: String? = nil) {
        if let localeIdentifier { self.localeIdentifier = localeIdentifier }
        guard !configured || self.owner != owner || self.enabled != enabled else { return }
        configured = true
        self.enabled = enabled
        self.owner = owner
        scope = UUID()
        let retired = records.values.filter { $0.actionable && (!enabled || $0.route.owner != owner) }
        for item in retired { records[item.key]?.actionable = false }
        if !retired.isEmpty {
            save()
            transport.remove(retired.map(\.identifier))
        }
        flushClick()
    }

    func authorizationStatus() async -> UNAuthorizationStatus { await transport.authorizationStatus() }

    /// Invoke only in response to the user's explicit Settings interaction.
    /// Never call this from startup, task completion or notification delivery.
    func requestAuthorizationFromSettings() async -> UNAuthorizationStatus {
        let status = await transport.authorizationStatus()
        guard status == .notDetermined else { return status }
        await transport.requestAuthorization()
        return await transport.authorizationStatus()
    }

    @discardableResult
    func publish(_ event: Event) async -> Bool {
        guard event.route.isValid(for: event.kind), enabled, owner == event.route.owner, !isForeground(),
              let key = Self.key(event), records[key] == nil, sending.insert(key).inserted else { return false }
        defer { sending.remove(key) }

        let current = scope
        let authorization = await transport.authorizationStatus()
        guard authorization == .authorized || authorization == .provisional,
              current == scope, enabled, owner == event.route.owner, !isForeground() else { return false }

        let id = Self.prefix + UUID().uuidString
        let content = UNMutableNotificationContent()
        content.title = "Plaude"
        content.body = event.kind.body(locale: localeIdentifier)
        // No task title, output, paths, account identifiers, userInfo or
        // action buttons are sent to Notification Center.
        let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
        let receipt = Record(key: key, identifier: id, route: event.route, postedAt: event.occurredAt, actionable: true)
        // Reserve before returning control to the OS. A crash between this
        // save and add might suppress a retry, but must not duplicate it or
        // lose the click route for a notification the OS did receive.
        records[key] = receipt
        save()
        do { try await transport.add(request) }
        catch {
            if records[key]?.identifier == id { records.removeValue(forKey: key); save() }
            return false
        }
        guard current == scope, enabled, owner == event.route.owner else {
            transport.remove([id])
            return false
        }
        return true
    }

    private static func key(_ event: Event) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(Identity(route: event.route, kind: event.kind)) else { return nil }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func save() {
        let ordered = records.values.sorted {
            if $0.postedAt != $1.postedAt { return $0.postedAt > $1.postedAt }
            return $0.identifier > $1.identifier
        }
        let keep = Array(ordered.prefix(Self.recordLimit))
        let old = ordered.dropFirst(Self.recordLimit)
        if !old.isEmpty {
            transport.remove(old.filter(\.actionable).map(\.identifier))
            for entry in old { records.removeValue(forKey: entry.key) }
        }
        if let data = try? JSONEncoder().encode(keep) {
            defaults.set(data, forKey: Self.storedRecordsKey)
        }
    }

    /// Only a default-action click for one persisted, still actionable
    /// notification can request navigation. The host revalidates this route.
    func handleDefaultOpen(identifier: String) {
        guard identifier.hasPrefix(Self.prefix),
              records.values.contains(where: { $0.identifier == identifier && $0.actionable }) else { return }
        pendingClick = identifier
        flushClick()
    }

    private func flushClick() {
        guard configured, let identifier = pendingClick, let onOpen else { return }
        pendingClick = nil
        guard enabled, let record = records.values.first(where: { $0.identifier == identifier }),
              record.actionable, record.route.owner == owner else { return }
        records[record.key]?.actionable = false
        save()
        onOpen(record.route)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                             willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        let identifier = notification.request.identifier
        // Cocoa calls this delegate method for foreground delivery only.
        // Do not echo a task-system banner on top of app surfaces.
        if identifier.hasPrefix(Self.prefix) { return [] }
        return await foregroundOptionsForOtherNotification(identifier)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                             didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        let identifier = response.notification.request.identifier
        if identifier.hasPrefix(Self.prefix) { await handleDefaultOpen(identifier: identifier) }
        else { await openOtherNotification(identifier) }
    }

    private func foregroundOptionsForOtherNotification(_ identifier: String) -> UNNotificationPresentationOptions {
        otherForegroundPresentation?(identifier) ?? []
    }

    private func openOtherNotification(_ identifier: String) {
        onOtherDefaultOpen?(identifier)
    }
}
