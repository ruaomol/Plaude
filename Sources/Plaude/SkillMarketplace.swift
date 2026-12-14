import SwiftUI
import AppKit
import PiKit

struct MarketSkill: Identifiable, Equatable {
    let raw: JSON
    var id: String { raw["identifier"].string }
    var name: String { raw["name"].string.isEmpty ? id : raw["name"].string }
    var summary: String { raw["description"].string }
    var repository: String { raw["repo"].string }
    var source: String { raw["source"].string }
    var metadataOnly: Bool { raw["metadataOnly"] == .bool(true) }
    var snapshotPackageURL: URL? {
        let name = raw["npmName"].string
        guard metadataOnly, PiCommunityCatalog.validName(name) else { return nil }
        return URL(string: "https://www.npmjs.com/package/" + name)
    }
    init(snapshot row: PiCommunityCatalog.Package) {
        raw = .object(["identifier": .string("snapshot:" + row.name), "name": .string(row.name),
                       "npmName": .string(row.name), "description": .string(row.displayDescription),
                       "source": .string("pi"), "metadataOnly": .bool(true),
                       "extra": .object(["provider": .string(row.author.isEmpty ? "Pi · npm" : row.author)])])
    }
    var provider: String {
        let provider = raw["extra"]["provider"].string
        if !provider.isEmpty { return provider }
        return source == "official" ? "Pi" : repository.split(separator: "/").first.map(String.init) ?? source
    }
    var sourceURL: URL? {
        if !repository.isEmpty { return URL(string: "https://github.com/" + repository) }
        if let url = URL(string: raw["url"].string), url.host == "pi.dev", url.scheme == "https" { return url }
        guard let url = URL(string: id), url.scheme == "https" else { return nil }
        return url
    }
    init(_ raw: JSON) { self.raw = raw }
    init(identifier: String) { raw = .object(["identifier": .string(identifier), "name": .string(identifier)]) }
}

@MainActor
final class SkillMarketplaceState: ObservableObject {
    @Published var skills: [MarketSkill] = []
    @Published var installed: [JSON] = []
    @Published var loading = false
    @Published var refreshing = false
    @Published var error: String?
    @Published var notice = ""
    @Published private(set) var partialPage = false
    @Published var total = 0
    @Published var pages = 1
    @Published var page = 1
    @Published var query = ""
    @Published var source = "all"
    @Published var kind: PiCommunityCatalog.Kind?
    @Published var sort = "relevance"
    @Published var actionID: String?
    @Published var actionLog = ""
    @Published private(set) var profileID = ""
    let cache: CustomizationCatalogCache
    init(cache: CustomizationCatalogCache? = nil) { self.cache = cache ?? CustomizationCatalogCache() }
    private var displayedKey = ""
    private var snapshotCatalog: PiCommunityCatalog?
    private var displayingSnapshot = false
    private var requestID = UUID()
    private var installedRequestID = UUID()
    private var mutationID: UUID?
    var requestKey: String { "\(source):\(query):\(page):\(sort):\(kind?.rawValue ?? "all")" }
    var hasCurrentResults: Bool { displayedKey == requestKey }
    func load(profile: String, debounce: Bool = false, force: Bool = false) async {
        guard !Task.isCancelled else { return }
        selectProfile(profile)
        let request = UUID(); requestID = request
        let installedRequest = installedRequestID
        let key = requestKey
        let fields: [String: JSON] = ["profile": .string(profile), "action": .string("catalog"), "source": .string(source), "query": .string(query), "page": .number(Double(page)), "sort": .string(sort), "cachedOnly": .bool(true)]
        error = nil
        let onlySnapshot = kind != nil || (force && displayingSnapshot)
        if force { cache.allowRetry(profile: profile) }
        let cached = onlySnapshot ? nil : cache.cached("skills_market", fields: fields, maxAge: .infinity)
        defer { if requestID == request { loading = false; refreshing = false } }
        if let cached, cached["partial"] != .bool(true) {
            apply(cached, installedRequest: installedRequest); displayedKey = requestKey; loading = false
        } else {
            if displayedKey != key { skills = []; notice = "" }
            loading = skills.isEmpty
            await loadLocalSnapshotIfNeeded()
            guard !Task.isCancelled, requestID == request, profileID == profile else { return }
            if applySnapshot() { loading = false }
            else if let cached { apply(cached, installedRequest: installedRequest); displayedKey = requestKey }
        }
        if onlySnapshot {
            if force {
                refreshing = true
                do {
                    let catalog = try await PiCommunityCatalog.refresh(atLeast: snapshotCatalog?.date, cache: PiCommunityCatalog.cacheURL)
                    guard !Task.isCancelled, requestID == request, profileID == profile else { return }
                    snapshotCatalog = catalog
                    _ = applySnapshot()
                } catch {
                    guard !Task.isCancelled, requestID == request, profileID == profile else { return }
                    if snapshotCatalog != nil { notice = "未能刷新，继续显示上次可用的目录。" }
                    else { self.error = "目录暂不可用，可手动刷新。" }
                }
            } else if snapshotCatalog == nil { error = "目录暂不可用，可手动刷新。" }
            return
        }
        if debounce && !query.isEmpty && loading {
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
        }
        guard !Task.isCancelled, requestID == request else { return }
        do {
            let result = try await cache.value("skills_market", fields: fields, maxAge: 300, force: force)
            guard !Task.isCancelled, requestID == request, profileID == profile else { return }
            applyDiscovery(result, installedRequest: installedRequest)
            loading = false
            if force || result["refreshNeeded"] == .bool(true) {
                refreshing = true
                let refreshed = try await cache.refresh("skills_market", fields: fields, force: force)
                guard !Task.isCancelled, requestID == request, profileID == profile else { return }
                applyDiscovery(refreshed, installedRequest: installedRequest)
            }
        } catch {
            guard requestID == request, !Task.isCancelled, profileID == profile else { return }
            if hasCurrentResults, !skills.isEmpty, !displayingSnapshot { return }
            await loadLocalSnapshotIfNeeded()
            guard requestID == request, !Task.isCancelled, profileID == profile else { return }
            if !applySnapshot() { self.error = error.localizedDescription }
        }
    }

    private func loadLocalSnapshotIfNeeded() async {
        guard snapshotCatalog == nil else { return }
        let seed = DesktopBridge.resources.appendingPathComponent("PiCommunityCatalog/catalog-v1.json")
        let saved = await Task.detached(priority: .userInitiated) {
            try? PiCommunityCatalog.load(seed: seed, cache: PiCommunityCatalog.cacheURL).0
        }.value
        if snapshotCatalog == nil { snapshotCatalog = saved }
    }

    private func applyDiscovery(_ result: JSON, installedRequest: UUID) {
        if result["partial"] == .bool(true) || result["refreshNeeded"] == .bool(true) && result["items"].array.isEmpty {
            if applySnapshot() { return }
        }
        apply(result, installedRequest: installedRequest)
        displayedKey = requestKey
    }

    @discardableResult private func applySnapshot() -> Bool {
        guard let snapshotCatalog else { return false }
        let result = snapshotCatalog.results(query: query, kind: kind, page: page, sort: sort)
        skills = result.rows.map(MarketSkill.init(snapshot:))
        total = result.totalRows; pages = result.totalPages; page = result.number
        partialPage = false; notice = ""; error = nil; displayingSnapshot = true
        displayedKey = requestKey
        return true
    }

    private func apply(_ result: JSON, installedRequest: UUID) {
        displayingSnapshot = false
        skills = result["items"].array.map(MarketSkill.init)
        total = result["total"].integer ?? 0; pages = result["pages"].integer ?? 1
        page = result["page"].integer ?? page
        if installedRequestID == installedRequest, actionID == nil { installed = result["installed"].array }
        partialPage = result["partial"] == .bool(true)
        notice = result["notice"].string
    }
    func refreshInstalled(profile: String, revision: Int = 0) async {
        guard !Task.isCancelled, profileID == profile, actionID == nil else { return }
        let request = UUID(); installedRequestID = request
        if let result = try? await cache.value("skills_market", fields: ["profile": .string(profile), "action": .string("installed")], revision: revision),
           !Task.isCancelled, profileID == profile, installedRequestID == request, actionID == nil {
            installed = result["installed"].array
        }
    }
    func selectProfile(_ profile: String) {
        guard profileID != profile else { return }
        requestID = UUID(); installedRequestID = UUID(); mutationID = nil
        profileID = profile; installed = []; skills = []; displayedKey = ""; displayingSnapshot = false
        actionID = nil; actionLog = ""; error = nil; notice = ""
        loading = false; refreshing = false; total = 0; pages = 1; page = 1
    }
    func installedName(_ skill: MarketSkill) -> String? {
        installed.first { $0["identifier"].string == skill.id }?["name"].string
    }
    func hubEntry(for skill: SkillRecord) -> JSON? {
        guard !profileID.isEmpty else { return nil }
        let root = SkillRecord.installedRoot.resolvingSymlinksInPath().standardizedFileURL
        let actual = skill.url.resolvingSymlinksInPath().standardizedFileURL.path
        return installed.first { entry in
            let path = entry["install_path"].string
            guard !path.isEmpty, !path.hasPrefix("/") else { return false }
            let expected = root.appendingPathComponent(path).appendingPathComponent("SKILL.md").resolvingSymlinksInPath().standardizedFileURL.path
            return expected.hasPrefix(root.path + "/") && expected == actual
        }
    }
    @discardableResult func perform(_ action: String, skill: MarketSkill? = nil, name: String? = nil, profile: String,
                                   loader: CustomizationCatalogCache.Loader? = nil) async -> Bool {
        guard !Task.isCancelled, skill?.metadataOnly != true else { return false }
        if profileID.isEmpty { selectProfile(profile) }
        guard actionID == nil, profileID == profile else { return false }
        let mutation = UUID(); mutationID = mutation
        installedRequestID = UUID(); requestID = UUID()
        loading = false; refreshing = false
        actionID = skill?.id ?? name ?? "update-all"; actionLog = ""; error = nil
        defer { if mutationID == mutation { mutationID = nil; actionID = nil } }
        var fields: [String: JSON] = ["profile": .string(profile), "action": .string(action)]
        if let skill { fields["identifier"] = .string(skill.id) }
        if let name { fields["name"] = .string(name) }
        do {
            let result: JSON
            if let loader { result = try await loader("skills_market", fields, 240) }
            else { result = try await DesktopBridge.call("skills_market", fields: fields, timeout: 240) }
            cache.invalidate(profile: profile)
            guard profileID == profile, mutationID == mutation else { return result["success"] == .bool(true) }
            installedRequestID = UUID()
            actionLog = result["log"].string; installed = result["installed"].array
            guard result["success"] == .bool(true) else {
                error = actionLog.isEmpty ? "操作未完成，请重试。" : actionLog
                return false
            }
            return true
        } catch { if profileID == profile, mutationID == mutation { self.error = error.localizedDescription }; return false }
    }
}

struct MarketSkillDetail: View {
    @EnvironmentObject var store: AppStore
    @ObservedObject var market: SkillMarketplaceState
    let skill: MarketSkill
    @Environment(\.dismiss) private var dismiss
    @ViewState private var preview: JSON?
    @ViewState private var error: String?
    @ViewState private var tab = "概览"
    @ViewState private var selectedFile = "SKILL.md"
    @ViewState private var fileContent: String?
    @ViewState private var fileError: String?
    @ViewState private var fileLoading = false
    private var resolvedSkill: MarketSkill { preview.map(MarketSkill.init) ?? skill }
    private var installedName: String? { market.installedName(resolvedSkill) }
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack { Text("Skill 详情").font(Theme.sans(14, weight: .medium)); Spacer(); IconButton(icon: "X", label: "关闭技能详情") { dismiss() } }
            HStack(alignment: .top, spacing: 16) {
                CatalogSkillArtwork(name: skill.name, size: 48)
                VStack(alignment: .leading, spacing: 7) {
                    Text(preview?["name"].string ?? skill.name).font(Theme.sans(20, weight: .semibold)).plaudeSelectableText()
                    Text(skill.repository.isEmpty ? skill.source : skill.repository).font(Theme.sans(13)).foregroundStyle(Theme.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
                if market.actionID != nil || store.skillTrialID != nil { SparkLoadingView(size:16,variant:.action).frame(width:20,height:20) }
                Button("试用") {
                    let owner = store.profile
                    Task { await store.tryDiscoveredSkill(resolvedSkill, profile: owner) }
                }.buttonStyle(OriginalLibraryButtonStyle())
                    .help(installedName == nil ? "添加并试用" : "在新对话中试用")
                    .disabled(preview == nil || preview?["bundleAvailable"] == .bool(false) || error != nil || market.actionID != nil || store.skillTrialID != nil || store.busy || store.isSubmitting)
                if market.actionID != nil || store.skillTrialID != nil { EmptyView() }
                else if let name = installedName {
                    Menu { Button("检查并更新") { perform("update", name: name) }; Button("卸载", role: .destructive) { requestRemoval(name) } } label: {
                        CDSLabel(title: "已添加", symbol: "Check", size: 14).font(Theme.sans(13))
                    }.menuStyle(.borderlessButton).fixedSize()
                } else {
                    Button("添加 Skill") { perform("install") }.buttonStyle(OriginalLibraryButtonStyle(primary: true))
                        .disabled(preview == nil || preview?["bundleAvailable"] == .bool(false) || error != nil)
                }
            }
            HStack(spacing: 8) {
                ForEach(["概览", "内容"], id: \.self) { name in
                    Button { tab = name } label: { Text(name).font(Theme.sans(13)).padding(.horizontal, 12).frame(height: 32).background(tab == name ? Theme.hover : .clear, in: RoundedRectangle(cornerRadius: 7)) }.buttonStyle(MotionButtonStyle())
                }
                Spacer()
                if let url = resolvedSkill.sourceURL { Link(destination: url) { CDSLabel(title: "查看来源", symbol: "ArrowOutSquare", size: 14).font(Theme.sans(12)) } }
            }
            Divider()
            if let error {
                Text(error).font(Theme.sans(13)).foregroundStyle(Theme.clay).plaudeSelectableText()
                Button("重试读取") { Task { await load() } }.buttonStyle(OriginalLibraryButtonStyle())
            } else if let preview {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if tab == "概览" {
                            if !preview["description"].string.isEmpty { Text(preview["description"].string).font(Theme.sans(14)).foregroundStyle(Theme.secondary) }
                            if preview["contentAvailable"] == .bool(false) { Text(preview["notice"].string.isEmpty ? "暂时只能读取技能信息，未取得 SKILL.md 正文。" : preview["notice"].string).font(Theme.sans(13)).foregroundStyle(Theme.secondary) }
                            else { MarkdownView(text: SkillRecord.body(preview["content"].string), document: true) }
                        } else {
                            Text("\(preview["files"].array.count) 个文件").font(Theme.sans(13, weight: .medium))
                            HStack(alignment: .top, spacing: 16) {
                                VStack(alignment: .leading, spacing: 3) {
                                    ForEach(preview["files"].array.map(\.string), id: \.self) { file in
                                        Button { selectedFile = file } label: {
                                            HStack(spacing: 7) { CDSIcon(symbol: "File", size: 15); Text(file).font(.system(size: 11, design: .monospaced)).lineLimit(2).truncationMode(.middle) }
                                                .frame(maxWidth: .infinity, alignment: .leading).padding(7)
                                                .background(selectedFile == file ? Theme.hover : .clear, in: RoundedRectangle(cornerRadius: 6))
                                        }.buttonStyle(MotionButtonStyle())
                                    }
                                }.frame(width: 180)
                                VStack(alignment: .leading, spacing: 10) {
                                    Text(selectedFile).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.quiet)
                                    if fileLoading { SparkLoadingView(size:16,variant:.inline).frame(width:20,height:20) }
                                    else if let fileError { Text(fileError).font(Theme.sans(12)).foregroundStyle(Theme.clay) }
                                    else if let fileContent {
                                        if selectedFile.lowercased().hasSuffix(".md") { MarkdownView(text: SkillRecord.body(fileContent), document: true) }
                                        else { Text(fileContent).font(.system(size: 11, design: .monospaced)).plaudeSelectableText() }
                                    }
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            } else { SparkLoadingView(label:"正在读取技能内容…",size:40,fillsRegion:true,variant:.region) }
            if let error = store.skillTrialError { Text(error).font(Theme.sans(12)).foregroundStyle(Theme.clay).lineLimit(5).plaudeSelectableText() }
            if let error = market.error { Text(error).font(Theme.sans(12)).foregroundStyle(Theme.clay).lineLimit(5).plaudeSelectableText() }
            if !market.actionLog.isEmpty { DisclosureGroup("操作日志") { ScrollView { Text(market.actionLog).font(.system(size: 11, design: .monospaced)).plaudeSelectableText().frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 100) }.font(Theme.sans(12)) }
        }.padding(24).frame(minWidth: 570, idealWidth: 720, maxWidth: 850, minHeight: 520, idealHeight: 640)
            .background(Theme.canvas).task(id: skill.id + ":" + store.profile) { await load() }
            .task(id: selectedFile + ":" + tab + ":" + store.profile) { if tab == "内容" { await loadFile() } }
            .onDisappear { store.cancelSkillTrial() }
            .appConfirmationHost("market-detail")
    }
    private func requestRemoval(_ name:String) {
        store.presentConfirmation(.init(host:"market-detail",title:"卸载 Skill？",detail:skill.name,confirmLabel:"卸载",destructive:true) { _ in
            guard await market.perform("uninstall",skill:resolvedSkill,name:name,profile:store.profile) else { throw RPCError(market.error ?? "操作未完成，请重试。") }
            store.skillsRevision += 1
        })
    }
    private func load() async {
        let owner = store.profile
        error = nil; preview = nil; fileContent = nil
        do {
            let result = try await DesktopBridge.call("skills_market", fields: ["profile": .string(owner), "action": .string("preview"), "identifier": .string(skill.id)], timeout: 100)
            guard !Task.isCancelled, store.profile == owner else { return }
            preview = result
        } catch { if !Task.isCancelled, store.profile == owner { self.error = error.localizedDescription } }
    }
    private func perform(_ action: String, name: String? = nil) {
        guard store.skillTrialID == nil else { return }
        let owner = store.profile
        Task { if await market.perform(action, skill: resolvedSkill, name: name, profile: owner) { store.playInterfaceCue(.installed); store.skillsRevision += 1 } }
    }
    private func loadFile() async {
        fileError = nil; fileContent = nil; fileLoading = true
        let path = selectedFile, owner = store.profile
        defer { if path == selectedFile, owner == store.profile { fileLoading = false } }
        if path == "SKILL.md", let preview { fileContent = preview["content"].string; return }
        do {
            let result = try await DesktopBridge.call("skills_market", fields: ["profile": .string(owner), "action": .string("preview"), "identifier": .string(resolvedSkill.id), "file": .string(path)], timeout: 100)
            guard !Task.isCancelled, selectedFile == path, store.profile == owner else { return }
            fileContent = result["binary"] == .bool(true) ? result["notice"].string : result["content"].string
        } catch { if !Task.isCancelled, selectedFile == path, store.profile == owner { fileError = error.localizedDescription } }
    }
}

struct ImportSkillSheet: View {
    @EnvironmentObject var store: AppStore
    @ObservedObject var market: SkillMarketplaceState
    @Environment(\.dismiss) private var dismiss
    @ViewState private var identifier = ""
    @ViewState private var candidate: MarketSkill?
    var body: some View {
        if let candidate { MarketSkillDetail(market: market, skill: candidate) }
        else {
            VStack(alignment: .leading, spacing: 18) {
                HStack { Text("从 Pi 添加 Skill").font(Theme.sans(20, weight: .semibold)); Spacer(); IconButton(icon: "X", label: "关闭添加技能") { dismiss() } }
                Text("输入 Pi 市场的 npm 包名，先预览技能内容，再添加到技能库。")
                    .font(Theme.sans(14)).foregroundStyle(Theme.secondary)
                TextField("npm:@owner/package", text: $identifier).textFieldStyle(.roundedBorder).font(Theme.sans(13))
                HStack {
                    Spacer()
                    Button("取消") { dismiss() }.buttonStyle(OriginalLibraryButtonStyle()).keyboardShortcut(.cancelAction)
                    Button("预览 Skill") { candidate = MarketSkill(identifier: identifier.trimmingCharacters(in: .whitespacesAndNewlines)) }
                        .buttonStyle(OriginalLibraryButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
                        .disabled(identifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }.padding(28).frame(width: 560)
        }
    }
}
