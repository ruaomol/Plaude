import AppKit
import Foundation
import PiKit
@testable import Plaude

/// A profile-scoped substitute for the native customizations RPC. Gates ignore
/// cancellation deliberately, matching a subprocess which has already replied.
actor IntegrationFixture {
    struct Call: Sendable { let fields: [String: JSON] }
    private(set) var calls: [Call] = []
    private var counts: [String: Int] = [:]
    private var holds = Set<String>()
    private var blocked: [String: CheckedContinuation<Void, Never>] = [:]
    private var waiting: [String: [CheckedContinuation<Void, Never>]] = [:]
    private var tickets: [String: [String: JSON]] = [:]
    private var consumed = Set<String>()
    private var serial = 0
    private var installed = Set<String>()
    private var enabled = Set<String>()
    private var versions: [String: Int] = [:]
    private var needsRefresh = Set<String>()
    private var deniedApply = false
    private var actionWaiters: [String: [(Int, CheckedContinuation<Void, Never>)]] = [:]

    static func base(_ action: String, _ profile: String, online: Bool = false) -> String {
        action + ":" + profile + (online ? ":online" : ":local")
    }
    func holdNext(_ action: String, profile: String, online: Bool = false) -> String {
        let base = Self.base(action, profile, online: online)
        let key = base + ":" + String((counts[base] ?? 0) + 1)
        holds.insert(key); return key
    }
    func waitFor(_ key: String) async {
        if blocked[key] != nil { return }
        await withCheckedContinuation { waiting[key, default: []].append($0) }
    }
    func release(_ key: String) { blocked.removeValue(forKey: key)?.resume() }
    func requireRefresh(_ action: String, profile: String) { needsRefresh.insert(Self.base(action, profile)) }
    func failNextApply() { deniedApply = true }
    func advanceConfiguration(profile: String, kind: String, id: String) {
        versions[ownership(profile,kind,id), default: 0] += 1
    }
    func waitForAction(_ action: String, count: Int) async {
        if actionCount(action) >= count { return }
        await withCheckedContinuation { actionWaiters[action, default: []].append((count,$0)) }
    }
    func actionCount(_ action: String) -> Int { calls.filter { $0.fields["action"]?.string == action }.count }
    func actionFields(_ action: String) -> [[String: JSON]] { calls.filter { $0.fields["action"]?.string == action }.map(\.fields) }
    private func ownership(_ profile: String, _ kind: String, _ id: String) -> String { profile + ":" + kind + ":" + id }
    private func entry(_ profile: String, _ kind: String, _ id: String) -> JSON {
        let key = ownership(profile,kind,id), index = Int(id.split(separator: "-").last ?? "") ?? 0
        let present = installed.contains(key) || id == "installed-plugin"
        let active = enabled.contains(key) || id == "installed-plugin"
        return .object(["id": .string(id), "name": .string(["Atlas", "Beacon", "Cedar", "Delta", "Echo"][index % 5]),
            "description": .string(index % 2 == 0 ? "analytics and data" : "automation"), "kind": .string(kind),
            "source": .string(index % 2 == 0 ? "official" : "community"), "category": .string(index % 2 == 0 ? "data" : "automation"),
            "provider": .string("Fixture " + profile), "installed": .bool(present), "enabled": .bool(active),
            "status": .string(present ? "configured" : "available"),
            "canToggle": .bool(true), "canRemove": .bool(present), "canTry": .bool(kind == "plugin"), "authType": .string("oauth"),
            "trySkills": .array(active && kind == "plugin" ? [.string("fixture:exact-skill")] : [])])
    }
    private func detail(_ profile: String, _ kind: String, _ id: String) -> JSON {
        let row = entry(profile,kind,id), revision = "fixture-revision-" + String(versions[ownership(profile,kind,id)] ?? 0)
        let fields: [JSON] = kind == "connector" ? [.object(["id": .string("bearerToken"), "name": .string("bearerToken"), "label": .string("Token"), "secret": .bool(true), "type": .string("password"), "configured": .bool(false)])] : []
        // Match production: trySkills belongs to entry, not the detail root.
        return .object(["entry": row, "revision": .string(revision), "kind": .string(kind),
            "form": .object(["id": .string(revision), "revision": .string(revision), "fields": .array(fields)]),
            "skills": .array(kind == "plugin" && row["enabled"] == .bool(true) ? [.object(["name": .string("fixture:exact-skill"), "description": .string("Fixture skill")])] : []),
            "components": .array([.object(["kind": .string("tool"), "name": .string("fixture-tool")])]),
            "tools": .array([]),
            "settings": .array([.object(["name": .string("capabilities"), "value": .array([.object(["id": .string("network"), "granted": .bool(false)])])])]),
            "readme": .string("Fixture README")])
    }
    func read(_ operation: String, _ fields: [String: JSON], _ timeout: TimeInterval) async throws -> JSON {
        precondition(operation == "customizations")
        calls.append(.init(fields: fields))
        let action = fields["action"]?.string ?? "", profile = fields["profile"]?.string ?? ""
        let seenCount = actionCount(action)
        let finished = actionWaiters[action, default: []].filter { $0.0 <= seenCount }
        actionWaiters[action] = actionWaiters[action, default: []].filter { $0.0 > seenCount }
        finished.forEach { $0.1.resume() }
        let online = fields["cachedOnly"] == .bool(false), base = Self.base(action,profile,online:online)
        counts[base, default: 0] += 1
        let gate = base + ":" + String(counts[base]!)
        if holds.remove(gate) != nil {
            await withCheckedContinuation { continuation in
                blocked[gate] = continuation
                waiting.removeValue(forKey: gate)?.forEach { $0.resume() }
            }
        }
        let kind = fields["kind"]?.string ?? (action == "plugins" ? "plugin" : "connector")
        let name = fields["name"]?.string ?? ""
        if action == "connectors" || action == "plugins" {
            let query = fields["query"]?.string ?? "", source = fields["source"]?.string ?? "all", category = fields["category"]?.string ?? "all"
            if query == "failure" { throw RPCError("Fixture catalog offline") }
            var rows = (0..<5).map { entry(profile,kind,"item-" + String($0)) }
            rows = rows.filter { (fields["discover"] == .bool(true) || $0["installed"] == .bool(true)) && (query.isEmpty || ($0["name"].string + " " + $0["description"].string).localizedCaseInsensitiveContains(query)) && (source == "all" || $0["source"].string == source) && (category == "all" || $0["category"].string == category) }
            if fields["sort"] == .string("name") { rows.sort { $0["name"].string < $1["name"].string } }
            let total = rows.count, pages = max(1,(total + 1) / 2), page = min(pages,max(1,fields["page"]?.integer ?? 1))
            let visible = Array(rows.dropFirst((page - 1) * 2).prefix(2))
            let refresh = !online && needsRefresh.contains(Self.base(action,profile))
            if online { needsRefresh.remove(Self.base(action,profile)) }
            return .object(["items": .array(visible), "total": .number(Double(total)), "page": .number(Double(page)), "pages": .number(Double(pages)),
                "refreshNeeded": .bool(refresh), "notice": .string(""),
                "discovery": .object(["sources": .array([.object(["id": .string("all")]), .object(["id": .string("official")]), .object(["id": .string("community")])]),
                    "categories": .array([.object(["id": .string("all")]), .object(["id": .string("data")]), .object(["id": .string("automation")])])])])
        }
        if action == "details" { return .object(["detail": detail(profile,kind,name)]) }
        if action == "connector_test" {
            return .object(["ok": .bool(true), "name": .string(name), "status": .string("connected"),
                "revision": detail(profile,"connector",name)["revision"], "connectionTested": .bool(true),
                "toolCount": .number(1), "tools": .array([.object(["name": .string("fixture.live-tool")])])])
        }
        if action == "prepare" {
            serial += 1; let id = "fixture-ticket-" + String(serial), operation = fields["operation"]?.string ?? ""
            tickets[id] = fields
            return .object(["ok": .bool(true), "requiresConsent": .bool(operation != "configure"),
                "transaction": .object(["id": .string(id), "revision": detail(profile,kind,name)["revision"],
                    "title": .string(operation + " " + name), "detail": .string("Native fixture review"), "capabilities": .array(operation == "toggle" ? [.string("network"), .string("filesystem")] : [])])])
        }
        if action == "discard" { tickets[fields["transactionID"]?.string ?? ""] = nil; return .object(["ok": .bool(true), "discarded": .bool(true)]) }
        if action == "apply" {
            let id = fields["transactionID"]?.string ?? ""
            guard let ticket = tickets[id], !consumed.contains(id), fields["approved"] == .bool(true) else {
                return .object(["ok": .bool(false), "stale": .bool(true), "error": .string("Fixture consumed transaction")])
            }
            consumed.insert(id)
            if deniedApply { deniedApply = false; return .object(["ok": .bool(false), "error": .string("Fixture native scan refused"), "retryPrepare": .bool(true)]) }
            let target = ticket["name"]?.string ?? "", ticketKind = ticket["kind"]?.string ?? "", ticketProfile = ticket["profile"]?.string ?? ""
            let ownership = ownership(ticketProfile,ticketKind,target), mutation = ticket["operation"]?.string ?? ""
            if mutation == "install" { installed.insert(ownership); if ticketKind == "connector" { enabled.insert(ownership) } }
            if mutation == "toggle" { if ticket["enabled"] == .bool(true) { enabled.insert(ownership) } else { enabled.remove(ownership) } }
            if mutation == "remove" { installed.remove(ownership); enabled.remove(ownership) }
            versions[ownership, default: 0] += 1
            var response: [String: JSON] = ["ok": .bool(true), "entry": entry(ticketProfile,ticketKind,target)]
            if mutation == "install", ticketKind == "plugin" {
                response["nextAction"] = .object(["kind": .string("plugin"), "operation": .string("toggle"), "name": .string(target), "enabled": .bool(true)])
            }
            return .object(response)
        }
        fatalError("Unexpected fixture action: " + action)
    }
}

@main struct CustomizationIntegrationChecks {
    @MainActor static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        try await catalogs()
        await connectorProbeProjection()
        try await transactions()
        print("PASS: integration directory scopes, loading/cache, forms, transaction consent/discard, mutation ownership, plugin permission follow-up and native Chat draft; fixtures only")
    }
    @MainActor private static func connectorProbeProjection() async {
        let fixture = IntegrationFixture(), loader: CustomizationCatalogCache.Loader = { try await fixture.read($0,$1,$2) }
        let state = CustomizationIntegrationState(cache:CustomizationCatalogCache(loader:loader),loader:loader)
        state.select(profile:"probe-owner",kind:"connector",discover:true)
        await state.load(revision:1)
        let opened = await state.openDetail("item-0")
        precondition(opened)
        let revision = state.detailData["revision"]
        let tools: JSON = .array([.object(["name":.string("fixture.actual-tool")])])
        let probe: JSON = .object(["ok":.bool(true),"name":.string("item-0"),"revision":revision,"status":.string("connected"),"connectionTested":.bool(true),"tools":tools])
        state.recordConnectorTest("item-0",result:probe)
        precondition(state.detailSnapshot["tools"] == tools && state.detailSnapshot["entry"]["status"] == .string("connected") && state.detailSnapshot["connectionTested"] == .bool(true), "Matching native connector test was not projected into details")
        state.closeDetail(); _ = await state.openDetail("item-0")
        precondition(state.detailSnapshot["tools"] == tools && state.detailSnapshot["connectionTested"] == .bool(true), "Reopening unchanged details discarded the native connector test")
        _ = await state.openDetail("item-1")
        precondition(state.detailSnapshot["tools"].array.isEmpty && state.detailSnapshot["connectionTested"].isNull, "A connector test was reused for a different ID")

        state.select(profile:"another-probe-owner",kind:"connector",discover:true)
        await state.load(revision:2); _ = await state.openDetail("item-0")
        precondition(state.detailSnapshot["connectionTested"].isNull && state.detailSnapshot["entry"]["status"] != .string("connected"), "A connector test crossed profile ownership")
        state.select(profile:"probe-owner",kind:"plugin",discover:true)
        await state.load(revision:3); _ = await state.openDetail("item-0")
        precondition(state.detailSnapshot["connectionTested"].isNull && state.detailSnapshot["tools"].array.isEmpty, "A same-name plugin reused a connector test")

        state.select(profile:"probe-owner",kind:"connector",discover:true)
        await state.load(revision:4)
        await fixture.advanceConfiguration(profile:"probe-owner",kind:"connector",id:"item-0")
        _ = await state.openDetail("item-0")
        precondition(state.detailData["revision"] != revision && state.detailSnapshot["connectionTested"].isNull && state.detailSnapshot["tools"].array.isEmpty && state.detailSnapshot["entry"]["status"] != .string("connected"), "Changed connector revision reused a previous native probe")
        state.recordConnectorTest("item-0",result:probe)
        precondition(state.detailSnapshot["connectionTested"].isNull && state.detailSnapshot["tools"].array.isEmpty, "A late probe overwrote a different configuration revision")
        print("PASS: connector probe tools/status/tested snapshot; unchanged detail reuse; ID/profile/kind isolation; changed revision and late-probe rejection")
    }
    @MainActor private static func eventually(_ message: String, _ condition: @MainActor () -> Bool) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !condition() && ContinuousClock.now < deadline { try! await Task.sleep(for: .milliseconds(5)) }
        precondition(condition(),message)
    }
    @MainActor private static func catalogs() async throws {
        let fixture = IntegrationFixture(), loader: CustomizationCatalogCache.Loader = { try await fixture.read($0,$1,$2) }
        let cache = CustomizationCatalogCache(loader:loader), state = CustomizationIntegrationState(cache:cache,loader:loader)
        var revision = 0
        for kind in ["connector","plugin"] {
            state.select(profile:"A",kind:kind,discover:true); revision += 1
            await state.load(revision:revision)
            precondition(state.hasCurrentResults && state.currentItems.count == 2 && state.total == 5 && state.pages == 3)
            state.query = "atlas"
            precondition(!state.hasCurrentResults && state.currentItems.isEmpty, "Old query results remained actionable")
            revision += 1; await state.load(revision:revision)
            precondition(state.total == 1 && state.currentItems.first?["name"].string == "Atlas")
            state.query = ""; state.source = "official"; state.category = "data"; state.sort = "name"; state.page = 2
            precondition(state.currentItems.isEmpty)
            revision += 1; await state.load(revision:revision)
            precondition(state.total == 3 && state.pages == 2 && state.page == 2 && state.currentItems.first?["name"].string == "Echo")
            precondition(state.discoverySnapshot["source"] == .string("official") && state.discoverySnapshot["category"] == .string("data"))
            state.query = "failure"; revision += 1; await state.load(revision:revision)
            precondition(state.error == "Fixture catalog offline" && !state.loading && !state.refreshing && state.currentItems.isEmpty)
            state.query = ""; revision += 1; await state.load(revision:revision)
            precondition(state.error == nil && state.hasCurrentResults)
        }
        state.select(profile:"A",kind:"connector",discover:true)
        let oldGate = await fixture.holdNext("connectors",profile:"A")
        let older = Task { await state.load(revision:100) }
        await fixture.waitFor(oldGate)
        state.select(profile:"B",kind:"plugin",discover:true)
        precondition(state.currentItems.isEmpty && state.detailSnapshot.isNull)
        await state.load(revision:101)
        await fixture.release(oldGate); await older.value
        precondition(state.profileID == "B" && state.kind == "plugin" && state.currentItems.first?["provider"].string == "Fixture B", "Old profile catalog overwrote the new owner")
        let oldDetailGate = await fixture.holdNext("details",profile:"B")
        let detail = Task { await state.openDetail("item-0",form:"configure") }
        await fixture.waitFor(oldDetailGate)
        state.select(profile:"C",kind:"connector",discover:false)
        await fixture.release(oldDetailGate)
        let oldDetail = await detail.value
        precondition(!oldDetail && state.detailSnapshot.isNull && state.formOperation == nil, "Old details revived across profile change")

        state.select(profile:"A",kind:"connector",discover:true)
        await fixture.requireRefresh("connectors",profile:"A")
        let refreshGate = await fixture.holdNext("connectors",profile:"A",online:true)
        let refresh = Task { await state.load(revision:200) }
        await fixture.waitFor(refreshGate)
        precondition(!state.loading && state.refreshing && state.currentItems.count == 2, "Online refresh hid the cached cards")
        await fixture.release(refreshGate); await refresh.value
        precondition(!state.loading && !state.refreshing && state.hasCurrentResults)
        let count = await fixture.actionCount("connectors")
        await state.load(revision:200)
        let warmCount = await fixture.actionCount("connectors")
        precondition(warmCount == count, "Warm integration remount repeated the native reads")
        print("PASS: connectors/plugins query, source/category, paging, immediate stale result isolation, failure/retry, profile/detail expiry, visible cache during refresh and warm remount")
    }
    @MainActor private static func transactions() async throws {
        let suite = "customization-integrations-" + UUID().uuidString, defaults = UserDefaults(suiteName:suite)!
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer { defaults.removePersistentDomain(forName:suite); try? FileManager.default.removeItem(at:folder) }
        let store = AppStore(starting:false,defaults:defaults,sessionIndexURL:folder.appendingPathComponent("index.json"))
        defer { store.shutdown() }
        let fixture = IntegrationFixture(), loader: CustomizationCatalogCache.Loader = { try await fixture.read($0,$1,$2) }
        let state = store.customizationIntegrations
        state.cache = CustomizationCatalogCache(loader:loader); state.loader = loader
        store.page = .customize; store.customizationDestination = "连接器"
        state.select(profile:store.profile,kind:"connector",discover:true)
        await state.load(revision:store.skillsRevision)
        let firstDetailGate = await fixture.holdNext("details",profile:store.profile)
        let firstDetail = Task { await store.openCustomizationDetail("item-0",form:"configure") }
        await fixture.waitFor(firstDetailGate)
        let beforeUnboundForm = await fixture.actionCount("prepare")
        await store.submitCustomizationForm(JSON.object(["name":.string("item-0"),"formID":.null,"revision":.null,"values":.object(["bearerToken":.string("unbound-fixture")])]).pretty)
        let unboundForms = await fixture.actionCount("prepare")
        precondition(unboundForms == beforeUnboundForm && state.detailLoading, "A form with null identity reached prepare while details were still loading")
        await fixture.release(firstDetailGate); await firstDetail.value
        precondition(state.detailSnapshot["entry"]["id"] == .string("item-0") && state.detailSnapshot["formOperation"] == .string("configure"))
        let secret = "isolated-fixture-secret-" + UUID().uuidString
        func form(name:String = "item-0", id:JSON? = nil, revision:JSON? = nil) -> String {
            JSON.object(["name":.string(name),"formID":id ?? state.detailData["form"]["id"],"revision":revision ?? state.detailData["revision"],"values":.object(["bearerToken":.string(secret)])]).pretty
        }
        let beforeForm = await fixture.actionCount("prepare")
        await store.submitCustomizationForm(form(name:"another-item"))
        await store.submitCustomizationForm(form(id:.string("expired-form")))
        await store.submitCustomizationForm(form(revision:.string("expired-revision")))
        let rejectedForms = await fixture.actionCount("prepare")
        precondition(rejectedForms == beforeForm, "An obsolete or wrong-row form reached native prepare")
        let beforeSave = store.skillsRevision
        await store.submitCustomizationForm(form())
        await eventually("Save did not settle its native transaction") { !state.mutating && state.actionID == nil && state.formOperation == nil }
        precondition(store.skillsRevision == beforeSave + 1 && !state.detailSnapshot.pretty.contains(secret) && !state.discoverySnapshot.pretty.contains(secret))
        let saves = await fixture.actionFields("prepare")
        precondition(saves.last?["values"]?["bearerToken"] == .string(secret), "The secret did not reach the native transaction")
        let applies = await fixture.actionFields("apply")
        precondition(applies.last?["approved"] == .bool(true) && applies.last?["values"] == nil, "Secrets were replayed outside the preparation request")
        store.cancelCustomizationIntegration(); state.closeDetail()
        await state.load(revision:store.skillsRevision)

        await store.performCustomization("entryAdd",id:"item-0")
        // Connector installation has a real configuration form. Submit it and
        // then cancel the concrete native review without calling apply.
        precondition(state.formOperation == "install" && store.confirmation == nil)
        await store.submitCustomizationForm(form())
        guard let cancelled = store.confirmation else { fatalError("Missing installation review") }
        let beforeCancel = await fixture.actionCount("apply")
        store.cancelConfirmation(id:cancelled.id.uuidString)
        await fixture.waitForAction("discard",count:1)
        await eventually("Cancel retained its pending transaction") { state.transaction == nil && state.actionID == nil && store.confirmation == nil }
        let cancelApplies = await fixture.actionCount("apply")
        precondition(cancelApplies == beforeCancel)
        await eventually("Cancel did not revoke its native ticket") { state.confirmationID == nil }
        // Drain the cancellation callback through a gate on the next prepare.
        await store.submitCustomizationForm(form())
        guard let admitted = store.confirmation else { fatalError("Cancelled form could not prepare a new review") }
        let oldTicket = cancelled.id, newTicket = admitted.id
        precondition(oldTicket != newTicket)
        let applyGate = await fixture.holdNext("apply",profile:store.profile)
        let admission = Task { await store.confirmAction(id:admitted.id.uuidString,value:"") }
        await fixture.waitFor(applyGate)
        precondition(state.mutating && state.actionID == "item-0" && store.confirmationPending, "The UI announced completion before native apply")
        let duplicate = await store.confirmAction(id:admitted.id.uuidString,value:"")
        precondition(!duplicate)
        let revision = store.skillsRevision, owner = store.profile
        store.profile = "other-profile"; state.select(profile:store.profile,kind:"connector",discover:true)
        await fixture.release(applyGate)
        let completed = await admission.value
        precondition(completed && store.skillsRevision == revision + 1 && state.profileID == "other-profile" && state.currentItems.isEmpty && !state.mutating, "A completed old-owner apply either vanished or contaminated the new profile")
        store.profile = owner; store.customizationDestination = "连接器"
        state.select(profile:owner,kind:"connector",discover:true); await state.load(revision:store.skillsRevision)
        await store.performCustomization("entryTest",id:"item-0")
        precondition(state.detailSnapshot["connectionTested"] == .bool(true) && state.detailSnapshot["entry"]["status"] == .string("connected") && state.detailSnapshot["tools"].array.first?["name"] == .string("fixture.live-tool"), "The native connector-test callback did not preserve live tools/status in its reopened details")
        store.customizationDestination = "插件"
        state.select(profile:owner,kind:"plugin",discover:true); await state.load(revision:store.skillsRevision)
        state.closeDetail(); store.cancelCustomizationIntegration()

        state.recordRuntime(.object(["runtime":.object(["status":.string("pending"),"message":.string("Fixture runtime pending")])]))
        await state.load(revision:store.skillsRevision)
        precondition(state.combinedNotice.contains("Fixture runtime pending"), "Catalog reload hid a saved configuration's deferred runtime result")
        state.recordRuntime(.object(["runtime":.object(["status":.string("applied"),"message":.string("Fixture applied")])]))
        precondition(state.runtimeNotice.isEmpty)

        await store.performCustomization("entryTry",id:"item-0")
        guard let installation = store.confirmation else { fatalError("Plugin try skipped its install review") }
        let installed = await store.confirmAction(id:installation.id.uuidString,value:"")
        precondition(installed)
        await eventually("Downloaded plugin did not produce its separate capability review") { store.confirmation != nil && store.confirmation?.id != installation.id }
        guard let permissions = store.confirmation else { fatalError("Missing real plugin capability review") }
        precondition(permissions.message.contains("network") && permissions.message.contains("filesystem") && store.page == .customize && !store.isSubmitting)
        let prepareCalls = await fixture.actionFields("prepare")
        precondition(prepareCalls.suffix(2).map { $0["operation"]?.string ?? "" } == ["install","toggle"], "Plugin install and actual permission review were conflated")
        store.draft = "先前草稿"; store.attachments = [.init(url:folder.appendingPathComponent("fixture.png"),block:.string("fixture"))]
        let attachment = store.attachments.first!.id
        let enabled = await store.confirmAction(id:permissions.id.uuidString,value:"")
        precondition(enabled)
        // The draft was edited while the review was open. The completed native
        // operation must not replace it with a trial composer.
        await eventually("Plugin enable did not finish") { !state.mutating && state.actionID == nil && store.confirmation == nil }
        precondition(store.draft == "先前草稿" && store.page == .customize && !store.isRunning && !store.isSubmitting)
        await eventually("Plugin did not reload its native enabled state") { state.entry("item-0")?["enabled"] == .bool(true) }
        let trialGate = await fixture.holdNext("details",profile:owner)
        let staleTrial = Task { await store.performCustomization("entryTry",id:"item-0") }
        await fixture.waitFor(trialGate)
        store.cancelCustomizationIntegration(); state.closeForm()
        await fixture.release(trialGate); await staleTrial.value
        precondition(store.page == .customize && store.draft == "先前草稿", "Cancelled plugin trial navigated after its detail RPC returned")
        await store.performCustomization("entryTry",id:"item-0")
        precondition(store.page == .conversation && store.sessionID == nil && store.mode == .chat && store.draft == "请使用「fixture:exact-skill」技能：\n先前草稿")
        precondition(store.attachments.first?.id == attachment && !store.isSubmitting && !store.isRunning, "Trying a plugin sent a model request or lost the home attachment")

        store.page = .customize; store.customizationDestination = "连接器"
        state.select(profile:owner,kind:"connector",discover:false); await state.load(revision:store.skillsRevision)
        await store.openCustomizationDetail("item-0",form:"configure")
        await fixture.failNextApply()
        await store.submitCustomizationForm(form())
        precondition(store.confirmation == nil && state.transaction == nil && state.detailSnapshot["form"]["error"].string.contains("Fixture native scan refused"), "A consumed failed configuration did not return a retryable form error")
        let failedApply = await fixture.actionFields("apply").last?["transactionID"]
        await store.submitCustomizationForm(form())
        let retryApply = await fixture.actionFields("apply").last?["transactionID"]
        precondition(failedApply != retryApply && state.detailError == nil, "Configuration retry reused a consumed native nonce")
        store.cancelCustomizationIntegration(); state.closeDetail(); await state.load(revision:store.skillsRevision)
        await fixture.failNextApply()
        await store.performCustomization("entryRemove",id:"item-0")
        guard let failedReview = store.confirmation else { fatalError("Missing removal review") }
        let refused = await store.confirmAction(id:failedReview.id.uuidString,value:"")
        precondition(!refused && store.confirmation == nil && state.transaction == nil && state.error?.contains("Fixture native scan refused") == true && !state.mutating, "Failed admitted mutation retained a consumed confirmation")
        let rejectedTicket = await fixture.actionFields("apply").last?["transactionID"]
        let oldReviewRetry = await store.confirmAction(id:failedReview.id.uuidString,value:"")
        precondition(!oldReviewRetry)
        await store.performCustomization("entryRemove",id:"item-0")
        guard let newReview = store.confirmation else { fatalError("Failed mutation could not prepare a new review") }
        let removed = await store.confirmAction(id:newReview.id.uuidString,value:"")
        let successfulTicket = await fixture.actionFields("apply").last?["transactionID"]
        precondition(removed && rejectedTicket != successfulTicket && !store.isSubmitting && !store.isRunning)
        print("PASS: form identity/revision rejection; secrets only in native prepare; cancel/discard; admitted mutation progress/duplicate/profile isolation; separate install/capability consent; changed draft and cancelled trial protection; exact native skill Chat draft without send; failed form/review retries require new native nonces")
    }
}
