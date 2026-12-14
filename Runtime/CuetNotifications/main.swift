import AppKit
import UserNotifications

private let prefix = "plaude.cuet.reminder.v1."
private let createdKey = "cuetReminderCreated"
private let fireKey = "cuetReminderFire"

struct Receipt: Codable {
    let id: String
    let created: Date
    let fire: Date
}

func validID(_ id: String) -> Bool {
    guard id.hasPrefix(prefix) else { return false }
    let rest = id.dropFirst(prefix.count).split(separator: ".", omittingEmptySubsequences: false)
    return rest.count == 2 && rest[0].utf8.count == 64 && rest[0].utf8.allSatisfy {
        (48...57).contains($0) || (97...102).contains($0)
    } && UUID(uuidString: String(rest[1])) != nil
}

func allowsDelivery(_ settings: UNNotificationSettings) -> Bool {
    let status = settings.authorizationStatus
    return (status == .authorized || status == .provisional)
        && (settings.alertSetting == .enabled || settings.soundSetting == .enabled
            || settings.notificationCenterSetting == .enabled)
}

enum CommandFailure: Error { case invalid, notAuthorized }

@MainActor
func command(_ args: [String]) async throws -> Data {
    let center = UNUserNotificationCenter.current()
    let encoder = JSONEncoder()
    switch args.first {
    case "status", "authorize":
        guard args.count == 1 else { throw CommandFailure.invalid }
        var settings = await center.notificationSettings()
        if args[0] == "authorize", settings.authorizationStatus == .notDetermined {
            _ = try await center.requestAuthorization(options: [.alert, .sound])
            settings = await center.notificationSettings()
        }
        return try encoder.encode(allowsDelivery(settings))
    case "pending":
        guard args.count == 1 else { throw CommandFailure.invalid }
        let requests = await center.pendingNotificationRequests()
        return try encoder.encode(requests.compactMap { request -> Receipt? in
            guard validID(request.identifier),
                  let created = request.content.userInfo[createdKey] as? Double,
                  let fire = request.content.userInfo[fireKey] as? Double,
                  created.isFinite, fire.isFinite, fire > created,
                  let trigger = request.trigger as? UNTimeIntervalNotificationTrigger, !trigger.repeats
            else { return nil }
            return Receipt(id: request.identifier, created: Date(timeIntervalSince1970: created),
                           fire: Date(timeIntervalSince1970: fire))
        })
    case "add":
        guard args.count == 5, validID(args[1]), let seconds = Int(args[2]), (1...31_536_000).contains(seconds),
              let created = Double(args[3]), created.isFinite,
              abs(created - Date().timeIntervalSince1970) < 30,
              ["zh", "en", "ja"].contains(args[4]) else { throw CommandFailure.invalid }
        guard allowsDelivery(await center.notificationSettings()) else { throw CommandFailure.notAuthorized }
        let fire = created + Double(seconds)
        let content = UNMutableNotificationContent()
        content.title = "Cuet"
        switch args[4] {
        case "en": content.body = "Your reminder is due."
        case "ja": content.body = "リマインダーの時間です。"
        default: content.body = "你设置的提醒时间到了。"
        }
        content.sound = .default
        content.userInfo = [createdKey: created, fireKey: fire]
        let remaining = max(0.1, fire - Date().timeIntervalSince1970)
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: remaining, repeats: false)
        try await center.add(UNNotificationRequest(identifier: args[1], content: content, trigger: trigger))
        return try encoder.encode(true)
    case "remove":
        guard args.count == 2, validID(args[1]) else { throw CommandFailure.invalid }
        center.removePendingNotificationRequests(withIdentifiers: [args[1]])
        let stillPending = await center.pendingNotificationRequests().contains { $0.identifier == args[1] }
        return try encoder.encode(!stillPending)
    default:
        throw CommandFailure.invalid
    }
}

final class BadgeLaunch: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completion: @escaping () -> Void) {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              validID(response.notification.request.identifier) else { completion(); return }
        DispatchQueue.main.async {
            defer { completion(); NSApplication.shared.terminate(nil) }
            // Bundle layout: Plaude.app/Contents/Helpers/Cuet.app.
            let outer = Bundle.main.bundleURL.deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent()
            guard let identifier = Bundle.main.bundleIdentifier, identifier.hasSuffix(".cuet-notifications"),
                  Bundle(url: outer)?.bundleIdentifier == String(identifier.dropLast(".cuet-notifications".count))
            else { return }
            NSWorkspace.shared.open(outer)
        }
    }
}

let args = Array(CommandLine.arguments.dropFirst())
if !args.isEmpty {
    if args.first == "authorize", LSRegisterURL(Bundle.main.bundleURL as CFURL, true) != 0 { exit(1) }
    else if args.first == "add" { _ = LSRegisterURL(Bundle.main.bundleURL as CFURL, true) }
    Task { @MainActor in
        do {
            let reply = try await command(args)
            FileHandle.standardOutput.write(reply)
            exit(0)
        } catch { exit(1) }
    }
    dispatchMain()
} else {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let handler = BadgeLaunch()
    UNUserNotificationCenter.current().delegate = handler
    DispatchQueue.main.asyncAfter(deadline: .now() + 15) { app.terminate(nil) }
    withExtendedLifetime(handler) { app.run() }
}
