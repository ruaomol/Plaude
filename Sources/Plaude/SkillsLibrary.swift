import SwiftUI
import AppKit
import PiKit

@MainActor
final class SkillLibraryState: ObservableObject {
    @Published private(set) var installed: [SkillRecord] = []
    @Published private(set) var loading = false
    @Published private(set) var profileID = ""
    let catalogCache = CustomizationCatalogCache()
    lazy var marketplace = SkillMarketplaceState(cache: catalogCache)
    lazy var integrations = CustomizationIntegrationState(cache: catalogCache)
    private let cache = SkillCatalogCache()
    private var loadedKey = ""
    private var requestID = UUID()
    private var scanRevision = 0
    func load(revision: Int, profile: String) async {
        guard !Task.isCancelled else { return }
        // Establish ownership before the first suspension. A cancelled caller
        // must never select its old profile from a later installed-Hub read.
        marketplace.selectProfile(profile)
        if profileID != profile { installed = []; profileID = profile; loadedKey = "" }
        let key = "\(profile):\(revision)"
        guard loadedKey != key else { return }
        if !loadedKey.isEmpty && loadedKey != key { catalogCache.invalidate(profile: profile) }
        let request = UUID(); requestID = request; loading = true
        // A profile may be changed by a native operation while another profile
        // is visible. Re-entry re-reads its local files instead of reviving a
        // pre-mutation scan with the same public revision.
        scanRevision += 1; let scan = scanRevision
        defer { if requestID == request { loading = false } }
        var records = await cache.records(root: SkillRecord.installedRoot, discover: false, revision: scan)
        for folder in ["skills", "official-skills"] {
            let bundled = await cache.records(root: DesktopBridge.resources.appendingPathComponent(folder), discover: false, revision: scan)
            let names = Set(records.map { $0.name.lowercased() })
            records += bundled.filter { !names.contains($0.name.lowercased()) }
        }
        guard requestID == request, !Task.isCancelled else { return }
        installed = records; loading = false
        // Local skills are visible immediately. Plugin metadata and Hub ownership
        // are independent reads; neither gates the first list.
        async let hub: Void = marketplace.refreshInstalled(profile: profile, revision: revision)
        if let plugins = try? await catalogCache.value("customizations", fields: ["profile": .string(profile), "action": .string("skill_sources"), "cachedOnly": .bool(true)], revision: revision) {
            for source in plugins["sources"].array {
                let name = source["name"].string, path = source["path"].string
                guard !name.isEmpty, path.hasPrefix("/") else { continue }
                guard requestID == request, !Task.isCancelled else { return }
                let batch = await cache.records(root: URL(fileURLWithPath: path), discover: false, revision: scan)
                let present = Set(records.map { $0.url.standardizedFileURL })
                records += batch.filter { !present.contains($0.url.standardizedFileURL) }
            }
        }
        await hub
        guard requestID == request, !Task.isCancelled else { return }
        installed = records; loadedKey = key
    }
}

@MainActor
struct CustomizationView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduced
    @ObservedObject var catalog: SkillLibraryState
    @ObservedObject private var market: SkillMarketplaceState
    @ObservedObject private var integrations: CustomizationIntegrationState
    @ViewState private var tab = "Skills"
    @ViewState private var discover = false
    @ViewState private var query = ""
    @ViewState private var newest = false
    @ViewState private var grouped = true
    @ViewState private var selected: SkillRecord?
    @ViewState private var selectedMarket: MarketSkill?
    @ViewState private var showImport = false
    @ViewState private var error: String?
    init(catalog: SkillLibraryState) { self.catalog = catalog; market = catalog.marketplace; integrations = catalog.integrations }
    private var records: [SkillRecord] {
        guard catalog.profileID == store.profile else { return [] }
        let filtered = catalog.installed.filter { query.isEmpty || ($0.name + " " + $0.description).localizedCaseInsensitiveContains(query) }
        return newest ? filtered.sorted { $0.modified > $1.modified } : filtered
    }
    // Editing has a stable page identity, so consecutive keystrokes do not
    // invalidate each other before WebKit paints the native acknowledgement.
    // Item actions additionally resolve against the current filtered result.
    private var scope: String { "\(store.profile):\(tab):\(discover)" }
    private var visibleSkills: [MarketSkill] { market.profileID == store.profile && market.hasCurrentResults ? market.skills : [] }
    private var integrationKind: String { tab == "插件" ? "plugin" : "connector" }
    private var integrationCurrent: Bool { integrations.profileID == store.profile && integrations.kind == integrationKind && integrations.discover == discover }
    private var trialScope: String { "\(store.profile):\(tab):\(discover):\(query):\(market.requestKey)" }
    private var snapshot: [String: Any] {
        let skills = tab == "Skills"
        var icons:[String:String] = [:]
        let entries = integrationCurrent ? integrations.currentItems.map { IntegrationImageCache.project($0,scope:scope,icons:&icons).customizationObject } : []
        var detail = integrationCurrent ? integrations.detailSnapshot : .null
        if case .object(var data) = detail {
            data["entry"] = IntegrationImageCache.project(data["entry"] ?? .null,scope:scope,icons:&icons);detail = .object(data)
        }
        return ["scene": "customization", "sessionID": scope, "locale": store.interfaceLocale,
         "tab": tab, "discover": discover, "query": skills ? (discover ? market.query : query) : integrations.query,
         "source": skills ? market.source : integrations.source, "sort": skills ? market.sort : integrations.sort, "grouped": grouped, "newest": newest,
         "loading": skills ? (discover ? market.loading || (market.refreshing && market.skills.isEmpty) || (!market.hasCurrentResults && market.error == nil) : catalog.loading || catalog.profileID != store.profile) : !integrationCurrent || integrations.loading || (integrations.refreshing && integrations.currentItems.isEmpty) || (!integrations.hasCurrentResults && integrations.error == nil),
         "refreshing": skills ? market.refreshing : integrations.refreshing,
         "error": error ?? (skills ? market.error : integrations.error) ?? "", "notice": skills ? (discover ? InterfaceLanguage.text(market.notice, locale:store.interfaceLocale) : "") : (integrationCurrent ? [integrations.notice,integrations.runtimeNotice].filter { !$0.isEmpty }.map { InterfaceLanguage.text($0,locale:store.interfaceLocale) }.joined(separator:"\n") : ""),
         "page": skills ? market.page : integrations.page, "pages": skills ? market.pages : integrations.pages, "total": skills ? market.total : integrations.total,
         "busy": skills ? market.actionID != nil || store.skillTrialID != nil : integrations.actionID != nil || integrations.mutating,
         "trialID": store.skillTrialID ?? "", "trialError": store.skillTrialError.map { InterfaceLanguage.text($0, locale: store.interfaceLocale) } ?? "",
         "trialRetryID": store.skillTrialFailedID ?? "", "canTrial": !store.busy && !store.isSubmitting && market.actionID == nil,
         "actionID": skills ? market.actionID ?? "" : integrations.actionID ?? "",
         "skills": visibleSkills.map { skill -> [String: Any] in
             ["id": skill.id, "name": skill.name, "description": skill.summary, "source": skill.source,
              "provider": skill.provider, "installed": market.installedName(skill) != nil, "metadataOnly": skill.metadataOnly]
         }, "installedSkills": records.map { skill -> [String: Any] in
             ["id": skill.id, "name": skill.name, "description": skill.description, "author": skill.author,
              "modified": skill.modified.timeIntervalSince1970 * 1000, "managed": market.hubEntry(for: skill) != nil]
         }, "entries": entries,"integrationIcons": icons,
         "discovery": skills ? ["cursorBased": market.partialPage, "kind": market.kind?.rawValue ?? "all"] : integrationCurrent ? integrations.discoverySnapshot.customizationObject : [:],
         "detail": detail.customizationObject]
    }
    var body: some View {
        let owner = store.profile, scope = scope
        ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                WindowDragArea().frame(height: 44)
                CodePanelWebSurface(snapshot: snapshot, onAction: { action, value in
                    guard store.profile == owner, self.scope == scope, store.page == .customize,
                          selected == nil, selectedMarket == nil, !showImport,
                          !store.showSettings, store.confirmation == nil else { return }
                    handle(action, value: value)
                }, desktopReference: true)
            }.opacity(selected == nil ? 1 : 0).allowsHitTesting(selected == nil).accessibilityHidden(selected != nil)
            if let selected {
                SkillDetailView(skill: selected) { self.selected = nil }
                    .transition(AppMotion.detail(reduced: reduced))
            }
        }.background(Theme.canvas)
        .animation(reduced ? nil : AppMotion.layout, value: selected?.id)
        .task(id: store.customizationDestination) {
            if tab != store.customizationDestination {
                store.cancelCustomizationIntegration(); tab = store.customizationDestination; query = ""; discover = false
                if tab != "Skills" { integrations.select(profile:store.profile,kind:integrationKind,discover:discover) }
            }
        }
        .task(id: "\(store.skillsRevision):\(store.profile)") { await catalog.load(revision: store.skillsRevision, profile: store.profile) }
        .task(id: "\(tab):\(discover):\(store.profile):\(store.skillsRevision):\(integrations.requestKey)") {
            if tab != "Skills" {
                integrations.select(profile:store.profile,kind:integrationKind,discover:discover)
                await integrations.load(revision:store.skillsRevision)
            }
        }
        .task(id: "\(tab):\(discover):\(market.requestKey):\(store.profile)") {
            if tab == "Skills", discover { await market.load(profile: store.profile, debounce: true) }
        }
        .sheet(item: $selectedMarket) { MarketSkillDetail(market: market, skill: $0) }
        .sheet(isPresented: $showImport) { ImportSkillSheet(market: market) }
        .onChange(of: store.profile) { _, _ in error = nil }
        .onChange(of: trialScope) { _, _ in store.cancelSkillTrial() }
        .onDisappear { store.cancelSkillTrial(); store.cancelCustomizationIntegration(); integrations.closeDetail() }
        .accessibilityIdentifier("customization.reference")
    }
    private func handle(_ action: String, value: String) {
        if ["tab", "scope", "query", "source", "skillKind", "sort", "page", "selectMarket", "selectSkill", "import", "addEntry", "entrySource", "entryCategory", "entrySort"].contains(action) {
            store.cancelSkillTrial(); store.cancelCustomizationIntegration()
        }
        switch action {
        case "tab":
            guard ["Skills", "连接器", "插件"].contains(value) else { return }
            if value != tab { store.playInterfaceCue(.discovery) }
            tab = value; store.customizationDestination = value; query = ""; error = nil
            if tab != "Skills" { integrations.select(profile:store.profile,kind:integrationKind,discover:discover) }
        case "scope":
            guard ["mine", "discover"].contains(value) else { return }
            if discover != (value == "discover") { store.playInterfaceCue(.discovery) }
            discover = value == "discover"; error = nil
            if tab != "Skills" { integrations.select(profile:store.profile,kind:integrationKind,discover:discover) }
        case "query":
            guard value.utf8.count <= 2000 else { return }
            if tab != "Skills" { integrations.query = value; integrations.page = 1 }
            else if discover { market.query = value; market.page = 1 } else { query = value }
        case "source":
            guard ["all", "pi"].contains(value) else { return }
            market.source = value; market.page = 1
        case "skillKind":
            guard tab == "Skills", discover, value == "all" || PiCommunityCatalog.Kind(rawValue: value) != nil else { return }
            market.kind = PiCommunityCatalog.Kind(rawValue: value); market.page = 1
        case "sort":
            guard ["relevance", "name"].contains(value) else { return }; market.sort = value; market.page = 1
        case "page":
            let maximum = tab == "Skills" ? market.pages : integrations.pages
            if let page = Int(value), (1...max(1,maximum)).contains(page) { if tab == "Skills" { market.page = page } else { integrations.page = page } }
        case "grouped": grouped = value == "true"
        case "newest": newest.toggle()
        case "refresh":
            if tab == "Skills", discover { Task { await market.load(profile: store.profile, force: true) } }
            else if tab == "Skills" { store.skillsRevision += 1 }
            else { Task { await integrations.load(revision:store.skillsRevision,force:true) } }
        case "import": guard market.actionID == nil, integrations.actionID == nil else { return }; showImport = true
        case "addEntry":
            guard tab != "Skills", !integrations.mutating else { return }
            Task { await store.openCustomizationDetail("__custom__",form:"install") }
        case "openFolder":
            let folder = SkillRecord.installedRoot
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                NSWorkspace.shared.open(folder)
            } catch { self.error = error.localizedDescription }
        case "updateAll": Task { if await market.perform("update", profile: store.profile) { store.skillsRevision += 1 } }
        case "selectMarket", "install", "trySkill":
            guard tab == "Skills", discover, let skill = visibleSkills.first(where: { $0.id == value }) else { return }
            if skill.metadataOnly {
                if action == "selectMarket", let url = skill.snapshotPackageURL { NSWorkspace.shared.open(url) }
                return
            }
            if action == "selectMarket" { selectedMarket = skill }
            else if action == "install" {
                guard store.skillTrialID == nil else { return }
                let owner = store.profile
                Task { if await market.perform("install", skill: skill, profile: owner) { store.playInterfaceCue(.installed); store.skillsRevision += 1 } }
            }
            else if market.actionID == nil {
                let owner = store.profile
                Task { await store.tryDiscoveredSkill(skill, profile: owner) }
            }
        case "selectSkill", "skillReveal", "skillCopy", "skillUpdate", "skillRemove":
            guard catalog.profileID == store.profile, let skill = records.first(where: { $0.id == value }) else { return }
            switch action {
            case "selectSkill": selected = skill
            case "skillReveal": NSWorkspace.shared.activateFileViewerSelecting([skill.url])
            case "skillCopy": NSPasteboard.general.clearContents(); NSPasteboard.general.setString(skill.folder.path, forType: .string)
            default:
                guard let entry = market.hubEntry(for: skill) else { return }
                let profile = store.profile, name = entry["name"].string
                if action == "skillUpdate" { Task { if await market.perform("update", name: name, profile: profile) { store.skillsRevision += 1 } } }
                else { store.presentConfirmation(.init(title: "卸载 Skill？", detail: name, confirmLabel: "卸载", destructive: true) { _ in
                    guard store.profile == profile, await market.perform("uninstall", name: name, profile: profile) else { throw RPCError(market.error ?? "操作未完成，请重试。") }
                    store.skillsRevision += 1
                }) }
            }
        case "entrySource", "entryCategory", "entrySort":
            guard tab != "Skills" else { return }
            if action == "entrySort" {
                guard ["relevance","name"].contains(value) else { return }; integrations.sort = value
            } else {
                let options = integrations.discoverySnapshot[action == "entrySource" ? "sources":"categories"].array
                guard value == "all" || options.contains(where: { $0["id"].string == value }) else { return }
                if action == "entrySource" { integrations.source = value } else { integrations.category = value }
            }
            integrations.page = 1
        case "entryAdd", "entryDetails", "entryToggle", "entryTest", "entryConfigure", "entryLogin", "entryRemove", "entryTry":
            guard tab != "Skills", integrationCurrent, integrations.entry(value) != nil else { return }
            let owner = integrations.ownerKey
            Task { guard integrations.ownerKey == owner else { return }; await store.performCustomization(action,id:value) }
        case "detailClose": store.cancelCustomizationIntegration(); integrations.closeDetail()
        case "detailFormClose": store.cancelCustomizationIntegration(); integrations.closeForm()
        case "detailRetry":
            guard let id = integrations.detailID else { return }; let form = integrations.formOperation
            Task { await store.openCustomizationDetail(id,form:form) }
        case "detailSubmit":
            let owner = integrations.ownerKey
            Task { guard integrations.ownerKey == owner else { return }; await store.submitCustomizationForm(value) }
        case "error": error = InterfaceLanguage.text("自定义页面加载失败，请重新打开此页面。", locale: store.interfaceLocale)
        default: break
        }
    }
}
