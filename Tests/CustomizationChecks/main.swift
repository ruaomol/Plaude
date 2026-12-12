import AppKit
import SwiftUI
@testable import PiKit
@testable import Plaude

actor CatalogFixture {
    var calls = 0
    func read(_ operation: String, _ fields: [String: JSON], _ timeout: TimeInterval) async throws -> JSON {
        calls += 1
        let online = fields["cachedOnly"] == .bool(false)
        let query = fields["query"]?.string ?? ""
        try await Task.sleep(for: .milliseconds(online ? 350 : query == "slow" ? 400 : 30))
        if query == "error" { throw RPCError("Fixture failure") }
        let name = online ? "updated" : query.isEmpty ? "cached" : query
        return .object(["items": .array([.object(["identifier": .string(name), "name": .string(name)])]),
                        "page": .number(1), "pages": .number(1), "total": .number(1), "refreshNeeded": .bool(!online && query.isEmpty)])
    }
}

actor TrialFixture {
    enum State { case ready, missing, denied, disabled }
    var state: State
    var calls: [String] = []
    var identifiers: [String] = []
    let blockedAction: String?
    private var blocked: CheckedContinuation<Void, Never>?
    private var entered: [CheckedContinuation<Void, Never>] = []
    private var didBlock = false
    init(_ state: State, blockedAction: String? = nil) { self.state = state; self.blockedAction = blockedAction }
    func waitUntilBlocked() async {
        if didBlock { return }
        await withCheckedContinuation { entered.append($0) }
    }
    func resume() { blocked?.resume(); blocked = nil }
    func setReady() { state = .ready }
    func read(_ operation: String, _ fields: [String: JSON], _ timeout: TimeInterval) async throws -> JSON {
        precondition(operation == "skills_market")
        let action = fields["action"]?.string ?? ""
        calls.append(action); identifiers.append(fields["identifier"]?.string ?? "")
        if blockedAction == action && !didBlock {
            await withCheckedContinuation { continuation in
                blocked = continuation; didBlock = true
                entered.forEach { $0.resume() }; entered = []
            }
        }
        if action == "install" {
            if state == .denied { return .object(["success": .bool(false), "log": .string("Native scan refused fixture")]) }
            state = .ready
            return .object(["success": .bool(true), "identifier": .string("official/category/canonical")])
        }
        precondition(action == "trial_ready")
        return .object(["ready": .bool(state == .ready), "installed": .bool(state == .ready || state == .disabled),
                        "name": .string(state == .ready ? "category/exact-load-name" : ""),
                        "reason": .string(state == .disabled ? "Native skill is disabled" : "")])
    }
}

actor OwnershipFixture {
    private var counts: [String: Int] = [:]
    private var blocked: [String: CheckedContinuation<Void, Never>] = [:]
    private var waiting: [String: [CheckedContinuation<Void, Never>]] = [:]
    func waitFor(_ key: String) async {
        if blocked[key] != nil { return }
        await withCheckedContinuation { waiting[key, default: []].append($0) }
    }
    func release(_ key: String) { blocked.removeValue(forKey: key)?.resume() }
    func read(_ operation: String, _ fields: [String: JSON], _ timeout: TimeInterval) async throws -> JSON {
        let action = fields["action"]?.string ?? "", profile = fields["profile"]?.string ?? ""
        let base = action + ":" + profile
        counts[base, default: 0] += 1; let index = counts[base]!
        let key = base + ":" + String(index)
        // Ignore cancellation deliberately: a native subprocess can complete
        // after a cache invalidation or a profile change.
        await withCheckedContinuation { continuation in
            blocked[key] = continuation
            waiting.removeValue(forKey: key)?.forEach { $0.resume() }
        }
        let entry: JSON = .object(["name": .string(action == "install" ? "admitted" : profile + ":" + String(index))])
        return .object(["success": .bool(true), "installed": .array([entry]), "items": .array([]), "page": .number(1),
                        "pages": .number(1), "total": .number(0), "refreshNeeded": .bool(false)])
    }
}

@main struct CustomizationChecks {
    @MainActor static func main() async throws {
        let fixture = CatalogFixture(), cache = CustomizationCatalogCache(loader: { try await fixture.read($0, $1, $2) })
        let fields: [String: JSON] = ["profile": .string("A"), "action": .string("plugins"), "cachedOnly": .bool(true)]
        async let first = cache.value("customizations", fields: fields)
        async let second = cache.value("customizations", fields: fields)
        let values = try await (first, second)
        precondition(values.0 == values.1)
        let sharedCount = await fixture.calls; precondition(sharedCount == 1, "Concurrent page mounts duplicated the worker")
        let start = Date()
        _ = try await cache.value("customizations", fields: fields)
        let warm = Date().timeIntervalSince(start)
        precondition(warm < 0.03, "Warm tab switch launched another process")
        let warmCount = await fixture.calls; precondition(warmCount == 1)
        cache.invalidate(profile: "B"); precondition(cache.cached("customizations", fields: fields) != nil)
        cache.invalidate(profile: "A"); precondition(cache.cached("customizations", fields: fields) == nil)
        _ = try await cache.value("customizations", fields: fields)
        let invalidatedCount = await fixture.calls; precondition(invalidatedCount == 2)
        var refreshFields = fields; refreshFields["action"] = .string("catalog"); refreshFields["query"] = .string("one")
        let beforeRefresh = await fixture.calls
        let refreshOne = refreshFields
        let refreshTwo = refreshFields.merging(["query": .string("two")]) { _, new in new }
        async let one = cache.refresh("skills_market", fields: refreshOne)
        async let two = cache.refresh("skills_market", fields: refreshTwo)
        _ = try await (one, two)
        let afterRefresh = await fixture.calls
        precondition(afterRefresh == beforeRefresh + 1, "Different searches downloaded the same online index twice")
        cache.invalidate(profile: "A")
        let failures = CatalogFixture()
        let failingCache = CustomizationCatalogCache(loader: { operation, fields, timeout in
            var failed = fields; failed["query"] = .string("error")
            return try await failures.read(operation, failed, timeout)
        })
        for _ in 0..<2 { do { _ = try await failingCache.refresh("skills_market", fields: refreshOne) } catch {} }
        let failedReads = await failures.calls; precondition(failedReads == 1, "An offline catalog repeated the same timeout")
        failingCache.allowRetry(profile: "A")
        do { _ = try await failingCache.refresh("skills_market", fields: refreshOne) } catch {}
        let retriedReads = await failures.calls; precondition(retriedReads == 2, "Explicit retry did not bypass failure backoff")
        let state = SkillMarketplaceState(cache: cache)
        let initial = Task { await state.load(profile: "A") }
        try await Task.sleep(for: .milliseconds(100))
        precondition(state.skills.first?.name == "cached" && !state.loading && state.refreshing, "Slow online refresh hid cached cards")
        await initial.value
        precondition(state.skills.first?.name == "updated" && !state.loading && !state.refreshing)
        let modelStart = Date(); await state.load(profile: "A", debounce: true)
        precondition(Date().timeIntervalSince(modelStart) < 0.03 && state.skills.first?.name == "updated", "Remount failed to reuse the completed catalog")
        state.query = "slow"; precondition(!state.hasCurrentResults, "Old cards remained actionable after a query change"); let slow = Task { await state.load(profile: "A") }
        try await Task.sleep(for: .milliseconds(50))
        state.query = "latest"; await state.load(profile: "A"); await slow.value
        precondition(state.skills.first?.name == "latest", "A stale query overwrote the latest results")
        state.query = "error"; await state.load(profile: "A")
        precondition(state.error != nil && !state.loading && !state.refreshing, "Failure left the discovery spinner stuck")
        state.query = "retry"; await state.load(profile: "A")
        precondition(state.skills.first?.name == "retry" && state.error == nil)
        await state.load(profile: "B")
        precondition(state.skills.first?.name == "retry", "Profile switch lost its independent result")
        try await ownershipChecks()
        try await skillTrials()
        print("PASS: concurrent reads share one worker; warm cache \(String(format: "%.3f", warm * 1000)) ms; profile invalidation; visible stale cards during refresh; no remount delay; latest-query wins; failure/retry releases loading; native skill trial transactions")
    }

    @MainActor private static func ownershipChecks() async throws {
        let fixture = OwnershipFixture()
        let loader: CustomizationCatalogCache.Loader = { try await fixture.read($0, $1, $2) }
        let cache = CustomizationCatalogCache(loader: loader), state = SkillMarketplaceState(cache: cache)
        state.selectProfile("A")
        let older = Task { await state.refreshInstalled(profile: "A", revision: 1) }
        await fixture.waitFor("installed:A:1")
        let newer = Task { await state.refreshInstalled(profile: "A", revision: 2) }
        await fixture.waitFor("installed:A:2")
        await fixture.release("installed:A:2"); await newer.value
        await fixture.release("installed:A:1"); await older.value
        precondition(state.installed.first?["name"].string == "A:2", "An old installed read overwrote a newer revision")

        let oldProfile = Task { await state.refreshInstalled(profile: "A", revision: 3) }
        await fixture.waitFor("installed:A:3")
        state.selectProfile("B")
        let newProfile = Task { await state.refreshInstalled(profile: "B", revision: 1) }
        await fixture.waitFor("installed:B:1")
        await fixture.release("installed:B:1"); await newProfile.value
        await fixture.release("installed:A:3"); await oldProfile.value
        await state.refreshInstalled(profile: "A", revision: 4)
        precondition(state.profileID == "B" && state.installed.first?["name"].string == "B:1", "An old Hub reader selected its previous profile")

        let catalog = Task { await state.load(profile: "B") }
        await fixture.waitFor("catalog:B:1")
        let install = Task { await state.perform("install", skill: MarketSkill(identifier: "owner/repo/admitted"), profile: "B", loader: loader) }
        await fixture.waitFor("install:B:1")
        await fixture.release("install:B:1")
        let installed = await install.value; precondition(installed)
        await fixture.release("catalog:B:1"); await catalog.value
        precondition(state.installed.first?["name"].string == "admitted", "A cancelled catalog replaced the native installation result")
        precondition(!state.loading && !state.refreshing && state.actionID == nil)

        state.selectProfile("default")
        state.installed = [.object(["name": .string("same-name"), "install_path": .string("category/same-name")])]
        func record(_ url: URL) -> SkillRecord {
            .init(url: url, name: "same-name", description: "", author: "fixture", version: "", modified: .distantPast, identifier: nil)
        }
        let managed = record(PiRuntime.home.appendingPathComponent("skills/category/same-name/SKILL.md"))
        let local = record(PiRuntime.home.appendingPathComponent("skills/other/same-name/SKILL.md"))
        let plugin = record(FileManager.default.temporaryDirectory.appendingPathComponent("plugin/skills/same-name/SKILL.md"))
        precondition(state.hubEntry(for: managed) != nil && state.hubEntry(for: local) == nil && state.hubEntry(for: plugin) == nil,
                     "Hub management matched a local/plugin skill by name instead of its exact admitted path")
        let provider = MarketSkill(.object(["repo": .string("owner/repo"), "source": .string("github"), "extra": .object(["provider": .string("Anthropic")])]))
        precondition(provider.provider == "Anthropic")
        let library = SkillLibraryState(); library.marketplace.selectProfile("B")
        let cancelled = Task { await library.load(revision: 1, profile: "A") }; cancelled.cancel(); await cancelled.value
        precondition(library.marketplace.profileID == "B", "A cancelled library load took ownership of an old profile")
        print("PASS: installed revisions/latest-profile wins; cancelled native catalog cannot overwrite installation; exact Hub path ownership; native provider metadata; cancelled library ownership")
    }

    @MainActor private static func skillTrials() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let suite = "customization-trials-" + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: folder) }
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: folder.appendingPathComponent("index.json"))
        defer { store.shutdown() }
        let skill = MarketSkill(.object(["identifier": .string("official/fixture"), "name": .string("Untrusted display name")]))
        store.page = .customize; store.customizationDestination = "Skills"
        store.draft = "现有任务"; store.attachments = [.init(url: folder.appendingPathComponent("attachment.png"), block: .string("fixture"))]
        store.quoteDrafts[store.composerQuoteKey] = [.init(text: "保留引用", source: "fixture")]
        let attachmentID = store.attachments.first!.id, initialFocus = store.composerFocusRevision
        let ready = TrialFixture(.ready)
        store.isSubmitting = true
        let refused = await store.tryDiscoveredSkill(skill, profile: store.profile, loader: { try await ready.read($0, $1, $2) })
        precondition(!refused && store.draft == "现有任务" && store.attachments.first?.id == attachmentID)
        let refusedCalls = await ready.calls; precondition(refusedCalls.isEmpty)
        store.isSubmitting = false
        let prepared = await store.tryDiscoveredSkill(skill, profile: store.profile, loader: { try await ready.read($0, $1, $2) })
        precondition(prepared && store.draft == "请使用「category/exact-load-name」技能：\n现有任务")
        precondition(store.attachments.first?.id == attachmentID && store.quoteDrafts[store.composerQuoteKey].first?.text == "保留引用")
        precondition(store.page == .conversation && store.sessionID == nil && store.mode == .chat && !store.isRunning && !store.isSubmitting)
        precondition(store.composerFocusRevision == initialFocus + 1 && store.skillTrialID == nil)

        store.page = .customize; store.sessionID = "trial-existing"; store.mode = .code; store.draft = "原会话草稿"
        let installed = TrialFixture(.missing), revision = store.skillsRevision
        let added = await store.tryDiscoveredSkill(skill, profile: store.profile, loader: { try await installed.read($0, $1, $2) })
        precondition(added && store.skillsRevision == revision + 1)
        precondition(store.draft == "请使用「category/exact-load-name」技能：" && store.codeConversationSnapshot("trial-existing").draft == "原会话草稿")
        let installActions = await installed.calls, installIdentifiers = await installed.identifiers
        precondition(installActions == ["trial_ready", "install", "trial_ready"] && installIdentifiers.last == "official/category/canonical")

        store.page = .customize; store.draft = "不能丢"
        let denied = TrialFixture(.denied)
        let scanRefusal = await store.tryDiscoveredSkill(skill, profile: store.profile, loader: { try await denied.read($0, $1, $2) })
        precondition(!scanRefusal && store.page == .customize && store.draft == "不能丢" && store.skillTrialError == "Native scan refused fixture" && store.skillTrialFailedID == skill.id && store.skillTrialID == nil)
        await denied.setReady()
        let retry = await store.tryDiscoveredSkill(skill, profile: store.profile, loader: { try await denied.read($0, $1, $2) })
        precondition(retry && store.skillTrialError == nil && store.skillTrialFailedID == nil)
        store.page = .customize
        let disabled = TrialFixture(.disabled)
        let disabledRefusal = await store.tryDiscoveredSkill(skill, profile: store.profile, loader: { try await disabled.read($0, $1, $2) })
        let disabledActions = await disabled.calls
        precondition(!disabledRefusal && disabledActions == ["trial_ready"] && store.skillTrialError == "Native skill is disabled")

        store.draft = "取消后保留"
        let pending = TrialFixture(.missing, blockedAction: "install"), beforeCancelledInstall = store.skillsRevision
        let request = Task { await store.tryDiscoveredSkill(skill, profile: store.profile, loader: { try await pending.read($0, $1, $2) }) }
        await pending.waitUntilBlocked()
        precondition(store.skillTrialID == skill.id)
        let duplicate = await store.tryDiscoveredSkill(skill, profile: store.profile, loader: { try await pending.read($0, $1, $2) })
        precondition(!duplicate)
        store.page = .projects; store.page = .customize
        await pending.resume()
        let cancelled = await request.value
        precondition(!cancelled && store.page == .customize && store.draft == "取消后保留" && store.skillTrialID == nil)
        precondition(store.skillsRevision == beforeCancelledInstall + 1, "Cancelled navigation hid a completed native installation")

        let changed = TrialFixture(.ready, blockedAction: "trial_ready")
        let oldDraftRequest = Task { await store.tryDiscoveredSkill(skill, profile: store.profile, loader: { try await changed.read($0, $1, $2) }) }
        await changed.waitUntilBlocked(); store.draft = "新的输入"; await changed.resume()
        let expired = await oldDraftRequest.value
        precondition(!expired && store.draft == "新的输入" && store.page == .customize && store.skillTrialID == nil)
        let switched = TrialFixture(.missing, blockedAction: "install"), beforeProfile = store.skillsRevision
        let oldProfileRequest = Task { await store.tryDiscoveredSkill(skill, profile: store.profile, loader: { try await switched.read($0, $1, $2) }) }
        await switched.waitUntilBlocked(); store.profile = "other-profile"; await switched.resume()
        let oldProfile = await oldProfileRequest.value
        precondition(!oldProfile && store.draft == "新的输入" && store.page == .customize && store.skillsRevision == beforeProfile + 1 && store.skillTrialID == nil)
        print("PASS: ready/add+scan/canonical readiness; no automatic send; pending draft/attachments/quotes and parked session retained; refusal/retry; disabled ownership; duplicate/leave-return/changed-input/profile expiry")
    }
}
