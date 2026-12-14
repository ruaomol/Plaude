import Foundation
@testable import PiriAssistant

@MainActor func checkCuetLocalReminders() async {
    let a = PiriCuetReminders.Scope(profile: "profile-a", channel: "main")
    let b = PiriCuetReminders.Scope(profile: "profile-a", channel: "other-channel")
    let c = PiriCuetReminders.Scope(profile: "profile-b", channel: "main")
    var now = Date(timeIntervalSince1970: 1000)
    var authorized = true
    var authCount = 0
    var retained: [PiriCuetReminders.Pending] = []
    var removals: [String] = []
    var addCount = 0
    var addExpiresTurn = false
    var mayPrompt = false
    var turnValid = true
    let backend = PiriCuetReminders.Backend(authorize: { requestPrompt, valid in
        precondition(valid())
        authCount += 1
        mayPrompt = requestPrompt
        return authorized
    }, pending: { retained }, add: { id, seconds, created in
        addCount += 1
        retained.append(.init(id: id, created: created, fire: created.addingTimeInterval(Double(seconds))))
        if addExpiresTurn { turnValid = false }
    }, remove: { id in
        removals.append(id)
        retained.removeAll { $0.id == id }
    })
    let service = PiriCuetReminders(backend: backend, now: { now })
    func result(_ args: [String: Any], scope: PiriCuetReminders.Scope = a) async -> PiToolResult {
        await service.handle(args, scope: scope, valid: { turnValid })
    }
    precondition(PiriCuetReminders.seconds(-1) == nil && PiriCuetReminders.seconds(Double.infinity) == nil
        && PiriCuetReminders.seconds(Double.nan) == nil)
    precondition(PiriCuetReminders.seconds(1.5) == nil && PiriCuetReminders.seconds(true) == nil)
    precondition(PiriCuetReminders.seconds("60") == nil && PiriCuetReminders.seconds(31_536_001) == nil)
    precondition(PiriCuetReminders.seconds(1) == 1 && PiriCuetReminders.seconds(60) == 60)
    let invalid = await result(["action": "start", "seconds": false])
    precondition(!invalid.ok && authCount == 0 && addCount == 0)
    authorized = false
    let denied = await result(["action": "start", "seconds": 60])
    precondition(!denied.ok && denied.text.contains("系统设置") && addCount == 0 && authCount == 1)
    authorized = true
    let first = await result(["action": "start", "seconds": 60])
    let firstToken = String(retained[0].id.suffix(36))
    precondition(first.ok && !first.text.contains(firstToken) && first.text.contains("1 分钟"))
    now.addTimeInterval(1)
    let second = await result(["action": "start", "seconds": 30])
    precondition(second.ok && retained.count == 2)
    let secondToken = String(retained[1].id.suffix(36))
    let wrongChannel = await result(["action": "cancel", "id": secondToken], scope: b)
    let wrongProfile = await result(["action": "cancel", "id": secondToken], scope: c)
    precondition(!wrongChannel.ok && !wrongProfile.ok && removals.isEmpty)
    let malformedCancel = await result(["action": "cancel", "id": "", "selection": "last"])
    precondition(!malformedCancel.ok && removals.isEmpty)
    let other = await result(["action": "start", "seconds": 60], scope: b)
    precondition(other.ok && retained.count == 3)
    let otherToken = String(retained[2].id.suffix(36))
    let anotherInstance = PiriCuetReminders(backend: backend, now: { now })
    let listed = await anotherInstance.handle(["action": "list"], scope: a, valid: { true })
    precondition(listed.ok && listed.text.contains(firstToken) && listed.text.contains(secondToken)
        && !listed.text.contains(otherToken))
    let last = await anotherInstance.handle(["action": "cancel", "selection": "last"], scope: a, valid: { true })
    precondition(last.ok && !last.text.contains(secondToken) && retained.count == 2)
    let exact = await result(["action": "cancel", "id": firstToken.uppercased()])
    precondition(exact.ok && !exact.text.contains(firstToken) && retained.count == 1)
    let expiredExact = await result(["action": "cancel", "id": "f7ed67b6-3fc3-4dd8-b73c-0b7e568232cb"])
    precondition(!expiredExact.ok && retained.count == 1)
    addExpiresTurn = true
    let stale = await result(["action": "start", "seconds": 60])
    precondition(!stale.ok && retained.count == 1 && removals.count == 3)
    precondition(retained[0].id.hasSuffix(otherToken))
    turnValid = true
    addExpiresTurn = false
    let tools = DesktopToolbox()
    tools.localReminders = service
    precondition(PiriToolCatalog.names(desktop: false).contains("cuet_reminder"))
    precondition(!PiriToolCatalog.backgroundNames(desktop: true).contains("cuet_reminder"))
    precondition(PiriToolCatalog.names(desktop: true).contains("timer"))
    let missingScope = await tools.handle("cuet_reminder", ["action": "start", "seconds": 60], owner: UUID(),
                                          request: "Please notify me in a minute", valid: { true })
    precondition(!missingScope.ok && retained.count == 1)
    var noPrompt = a
    noPrompt.mayRequestPermission = false
    let routed = await tools.handle("cuet_reminder", ["action": "start", "seconds": 60], owner: UUID(),
                                     request: "一分钟后叫我", reminderScope: noPrompt, valid: { true })
    precondition(routed.ok && !mayPrompt && retained.count == 2)
    precondition(CuetLocalReminderNotification.owns(retained[1].id)
        && !CuetLocalReminderNotification.owns("plaude.task-alert.v1.unrelated"))
    print("PASS Cuet local reminder validation, permission failure, restart readback, scoped listing/cancel and stale-turn rollback")
}
