import Foundation
import UserNotifications

@MainActor
private final class MockTaskNotificationTransport: PlaudeTaskNotificationTransport {
    var status: UNAuthorizationStatus = .notDetermined
    var requests: [UNNotificationRequest] = []
    var removed: [String] = []
    var prompted = 0
    var installed = 0
    var failNext = false
    var holdNext = false
    var pendingAdd: CheckedContinuation<Void, Never>?

    func authorizationStatus() async -> UNAuthorizationStatus { status }
    func requestAuthorization() async { prompted += 1; status = .authorized }
    func add(_ request: UNNotificationRequest) async throws {
        requests.append(request)
        if failNext { failNext = false; throw CocoaError(.fileWriteUnknown) }
        if holdNext {
            holdNext = false
            await withCheckedContinuation { pendingAdd = $0 }
        }
    }
    func remove(_ identifiers: [String]) { removed += identifiers }
    func install(_ delegate: any UNUserNotificationCenterDelegate) { installed += 1 }
}

@main
private struct PlaudeTaskNotificationChecks {
    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    static func require(_ condition: Bool, _ message: String) throws {
        if !condition { throw Failure(description: message) }
    }

    @MainActor
    static func main() async throws {
        let suite = "PlaudeNotificationProbe-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let backend = MockTaskNotificationTransport()
        var foreground = false
        let notifications = PlaudeTaskNotificationCoordinator(transport: backend, defaults: defaults, isForeground: { foreground })
        notifications.installDelegate()
        let route = PlaudeTaskNotificationCoordinator.Route(owner: "fixture-profile", jobID: UUID().uuidString,
                                                            channel: "private-channel", run: 1)
        let done = PlaudeTaskNotificationCoordinator.Event(route: route, kind: .completed)
        try require(await notifications.publish(done) == false, "disabled coordinator published")
        try require(await notifications.authorizationStatus() == .notDetermined && backend.prompted == 0, "status polling requested permission")
        notifications.configure(enabled: true, owner: route.owner, localeIdentifier: "zh-Hans")
        try require(await notifications.publish(done) == false && backend.prompted == 0 && backend.requests.isEmpty, "startup/background implicitly requested permission")
        try require(await notifications.requestAuthorizationFromSettings() == .authorized && backend.prompted == 1, "explicit authorization route failed")
        _ = await notifications.requestAuthorizationFromSettings()
        try require(backend.prompted == 1 && backend.installed == 1, "delegate or permission registration repeated")

        foreground = true
        try require(await notifications.publish(done) == false && backend.requests.isEmpty, "foreground generated a system request")
        foreground = false
        try require(await notifications.publish(done), "authorized background completion not accepted")
        try require(await notifications.publish(done) == false && backend.requests.count == 1, "completion duplicate not suppressed")
        let posted = backend.requests[0]
        try require(posted.content.title == "Plaude" && posted.content.body == "一项后台任务已完成。", "wrong generic localized copy")
        try require(posted.content.userInfo.isEmpty && posted.content.categoryIdentifier.isEmpty && posted.content.sound == nil, "notification leaked data or enabled actions")
        try require(!posted.identifier.contains(route.jobID) && !posted.identifier.contains(route.owner) && posted.trigger == nil, "request revealed a job identifier or used scheduled semantics")

        let bareApproval = PlaudeTaskNotificationCoordinator.Event(route: route, kind: .approval)
        try require(await notifications.publish(bareApproval) == false, "approval without an exact decision ID accepted")
        for revision in ["approval-request-1", "approval-request-2"] {
            let exact = PlaudeTaskNotificationCoordinator.Route(owner: route.owner, jobID: route.jobID, channel: route.channel, run: 1, revision: revision)
            let decision = PlaudeTaskNotificationCoordinator.Event(route: exact, kind: .approval)
            try require(await notifications.publish(decision), "separate approval decisions collapsed")
            try require(await notifications.publish(decision) == false, "same approval repeated")
        }
        let workspace = PlaudeTaskNotificationCoordinator.Route(target: .workspace, owner: route.owner, jobID: "session-id", channel: "", run: 0, revision: "turn-7")
        let cuet = PlaudeTaskNotificationCoordinator.Route(target: .cuet, owner: route.owner, jobID: "local-cuet-task", channel: "main", run: 2)
        try require(await notifications.publish(.init(route: workspace, kind: .completed)), "typed workspace route failed")
        try require(await notifications.publish(.init(route: cuet, kind: .review)), "typed Cuet route failed")
        let crossOwner = PlaudeTaskNotificationCoordinator.Route(owner: "other-profile", jobID: route.jobID, channel: "main", run: 1)
        try require(await notifications.publish(.init(route: crossOwner, kind: .completed)) == false, "wrong profile generated a notification")

        // Restart: dedup survives and a click delivered before AppStore bind
        // opens only the original exact local task once after binding.
        let relaunched = PlaudeTaskNotificationCoordinator(transport: backend, defaults: defaults, isForeground: { false })
        var opened: [PlaudeTaskNotificationCoordinator.Route] = []
        relaunched.handleDefaultOpen(identifier: posted.identifier)
        relaunched.onOpen = { opened.append($0) }
        try require(opened.isEmpty, "unconfigured startup routed a click")
        relaunched.configure(enabled: true, owner: route.owner)
        relaunched.handleDefaultOpen(identifier: posted.identifier)
        relaunched.handleDefaultOpen(identifier: "plaude.reminder.not-a-task")
        try require(opened == [route], "did not resolve exactly the original typed persisted route")
        try require(await relaunched.publish(done) == false, "relaunch duplicated the completion")

        backend.failNext = true
        let failed = PlaudeTaskNotificationCoordinator.Event(route: workspace, kind: .failed)
        try require(await relaunched.publish(failed) == false, "transport failure treated as delivery")
        try require(await relaunched.publish(failed), "definite transport failure suppressed valid retry")
        let reviewFormerOwner = PlaudeTaskNotificationCoordinator.Event(route: workspace, kind: .review)
        backend.holdNext = true
        let pending = Task { @MainActor in await relaunched.publish(reviewFormerOwner) }
        while backend.pendingAdd == nil { await Task.yield() }
        let pendingIdentifier = backend.requests.last!.identifier
        relaunched.configure(enabled: true, owner: "new-profile")
        backend.pendingAdd?.resume()
        backend.pendingAdd = nil
        try require(await pending.value == false && backend.removed.contains(pendingIdentifier), "old profile's late delivery survived profile change")
        relaunched.handleDefaultOpen(identifier: pendingIdentifier)
        try require(opened == [route] && backend.removed.allSatisfy { $0.hasPrefix("plaude.task-alert.v1.") }, "scope invalidation routed an old task or removed another notification family")
        print("PASS local opt-in, explicit permission, foreground suppression, generic copy, kind/run/revision dedup, exact persisted click, scope race cleanup")
    }
}
