import AppKit
import Foundation

/// Operates the user's installed Ego Lite browser (`ego-browser` v2.2+) using real human-like
/// TaskSpace & Page interactions: homepage entry -> search-box click/fill/submit, semantic `@ref`
/// snapshots, real pointer clicks with popup-tab adoption, scroll, dynamic render waits, and clean handoff.
@MainActor
final class PiriEgoBrowser {
    private struct Session {
        var owner: UUID
        var id: Int?
        var tab: String = "p1"
        var links: Set<String> = []
        var pageKey: Int?
        var lastClick: Int?
        var stalledScroll: Int?
        var awaitingResume = false
        var retryURL: String?
        var observed = false
    }

    private struct Receipt: Decodable {
        let kind: String
        let space: Int?
        let tab: String?
        let tabsSummary: String?
        let title: String?
        let url: String?
        let text: String?
        let snapshot: String?
        let scrollMoved: Bool?
        let links: [Link]?
        let code: String?
        let canResume: Bool?
        let retryURL: String?
    }

    private struct Link: Decodable {
        let title: String
        let url: String
    }

    private enum Action: String {
        case siteSearch = "site_search"
        case search
        case searchJD = "search_jd"
        case open
        case navigate
        case snapshot
        case read
        case click
        case follow
        case fill
        case press
        case scroll
        case tabs
        case selectTab = "select_tab"
        case handOff = "hand_off"
        case resume
        case close
    }

    struct SitePreset {
        let key: String
        let name: String
        let homeURL: String
        let hostSuffix: String
    }

    private static let presets: [SitePreset] = [
        .init(key: "jd", name: "京东", homeURL: "https://www.jd.com/", hostSuffix: "jd.com"),
        .init(key: "taobao", name: "淘宝", homeURL: "https://www.taobao.com/", hostSuffix: "taobao.com"),
        .init(key: "tmall", name: "天猫", homeURL: "https://www.tmall.com/", hostSuffix: "tmall.com"),
        .init(key: "xiaohongshu", name: "小红书", homeURL: "https://www.xiaohongshu.com/", hostSuffix: "xiaohongshu.com"),
        .init(key: "bilibili", name: "哔哩哔哩", homeURL: "https://www.bilibili.com/", hostSuffix: "bilibili.com"),
        .init(key: "zhihu", name: "知乎", homeURL: "https://www.zhihu.com/", hostSuffix: "zhihu.com"),
        .init(key: "weibo", name: "微博", homeURL: "https://s.weibo.com/", hostSuffix: "weibo.com"),
        .init(key: "douban", name: "豆瓣", homeURL: "https://www.douban.com/", hostSuffix: "douban.com"),
        .init(key: "xianyu", name: "闲鱼", homeURL: "https://www.goofish.com/", hostSuffix: "goofish.com"),
        .init(key: "bing", name: "必应", homeURL: "https://cn.bing.com/", hostSuffix: "bing.com")
    ]

    private var session: Session?
    // A worker belongs to one conversation lifetime. The space survives an
    // utterance, but its selectors and any running SDK command do not.
    private var lease: URL?
    var context: String? {
        guard let session, session.id != nil else { return nil }
        return session.awaitingResume ? "Ego 等待用户接管结束后 resume。" :
            "Ego 已打开，当前标签 \(session.tab)。继续操作时用 snapshot 更新页面引用，关闭受控空间用 close。"
    }
    private var working: UUID?
    private var process: Process?

    private static var executable: URL? {
        let files = FileManager.default
        let defaults = [
            files.homeDirectoryForCurrentUser.appending(path: ".local/bin/ego-browser").path,
            "/opt/homebrew/bin/ego-browser", "/usr/local/bin/ego-browser"
        ]
        // Only the browser host needs the installed CLI. Pi does not receive the user's home.
        return defaults.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath() }.first { url in
            guard files.isExecutableFile(atPath: url.path),
                  let attrs = try? files.attributesOfItem(atPath: url.path),
                  attrs[.type] as? FileAttributeType == .typeRegular,
                  let owner = attrs[.ownerAccountID] as? NSNumber,
                  let mode = attrs[.posixPermissions] as? NSNumber else { return false }
            // The Ego Lite installer uses an admin-owned group for the versioned helper.
            let trustedGroup = mode.intValue & 0o020 == 0 || attrs[.groupOwnerAccountName] as? String == "admin"
            return (owner.uint32Value == 0 || owner.uint32Value == getuid()) && trustedGroup && mode.intValue & 0o002 == 0
        }
    }

    func handle(_ args: [String: Any], owner: UUID, userRequest: String = "",
                valid: @escaping @MainActor () -> Bool) async -> PiToolResult {
        guard valid(), !Task.isCancelled else { return .init(text: "浏览任务已取消。", ok: false) }
        guard working == nil else { return .init(text: "请等上一步网页操作完成。", ok: false) }
        guard let rawAction = args["action"] as? String, var action = Action(rawValue: rawAction) else {
            return .init(text: "请选择 Ego 支持的网页操作（如 site_search、open、snapshot、click、fill、press、scroll、tabs、select_tab、hand_off、resume、close）。", ok: false)
        }
        if action == .navigate { action = .open }
        if action == .read { action = .snapshot }

        if action == .close {
            guard let id = session?.id else { return .init(text: "当前没有正在控制的 Ego 网页。") }
            let result = await Self.finish(id)
            if result.ok, session?.id == id { session = nil }
            return result
        }
        if session?.id != nil { session?.owner = owner }

        // Resolve target site for site_search / search_jd / search.
        var resolvedPreset: SitePreset?
        if action == .searchJD {
            resolvedPreset = Self.preset(named: "jd")
        } else if action == .search {
            resolvedPreset = Self.preset(named: "bing")
        } else if action == .siteSearch {
            let rawSite = (args["site"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            resolvedPreset = Self.preset(named: rawSite) ?? Self.inferPreset(from: userRequest)
        }

        var effectiveAction = action
        var effectiveQuery = (args["query"] as? String ?? args["text"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var effectiveURL: URL?

        if effectiveAction == .open {
            guard let raw = args["url"] as? String, let url = Self.pageURL(raw) else {
                return .init(text: "请提供有效的公开 http(s) 网页链接（不含结账、下单或登出路径）。", ok: false)
            }
            // Upgrade direct scraper-style search URLs (e.g. search.jd.com/Search?keyword=...) into
            // human-simulated homepage -> search input -> submit flow so platform risk control isn't triggered.
            if let upgraded = Self.upgradeDirectSearchURL(url) {
                effectiveAction = .siteSearch
                resolvedPreset = upgraded.preset
                effectiveQuery = upgraded.query
            } else {
                effectiveURL = url
            }
        }

        guard let cli = Self.executable else {
            return .init(text: "找不到 Ego 浏览器工具。请确认 Ego Lite 已安装并完成初始化。", ok: false)
        }

        var request: [String: Any] = [
            "action": effectiveAction.rawValue,
            "name": "Plaude 网页助手 \(owner.uuidString.prefix(8))",
            "fullPage": args["full_page"] as? Bool == true
        ]

        switch effectiveAction {
        case .siteSearch, .search, .searchJD:
            guard !effectiveQuery.isEmpty, effectiveQuery.count <= 200 else {
                return .init(text: "请提供要在站内搜索框中输入的关键词（query）。", ok: false)
            }
            request["action"] = Action.siteSearch.rawValue
            request["query"] = effectiveQuery
            if let customRaw = args["url"] as? String, let customHome = Self.pageURL(customRaw) {
                request["homeURL"] = customHome.absoluteString
                request["siteHost"] = customHome.host() ?? ""
            } else {
                let preset = resolvedPreset ?? Self.preset(named: "bing")!
                request["homeURL"] = preset.homeURL
                request["siteHost"] = preset.hostSuffix
                request["siteKey"] = preset.key
            }

        case .open, .navigate:
            guard let url = effectiveURL else {
                return .init(text: "请提供有效的网页链接。", ok: false)
            }
            request["action"] = Action.open.rawValue
            request["url"] = url.absoluteString

        case .click, .follow:
            let selector = (args["selector"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let rawURL = (args["url"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !selector.isEmpty, selector.count <= 512 {
                request["action"] = Action.click.rawValue
                request["selector"] = Self.normalizedSelector(selector)
            } else if let url = Self.pageURL(rawURL) {
                if effectiveAction == .follow,
                   session?.links.contains(url.absoluteString) != true {
                    return .init(text: "请优先使用当前 snapshot 返回的 @数字 引用调用 click，或使用当前页面列出的链接。", ok: false)
                }
                request["action"] = Action.follow.rawValue
                request["url"] = url.absoluteString
            } else {
                return .init(text: "click 操作请提供当前快照中的 selector（如 \"@18\" 或 \"text=...\"）。", ok: false)
            }

        case .fill:
            let selector = (args["selector"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !selector.isEmpty, selector.count <= 512 else {
                return .init(text: "fill 操作请提供输入框 selector（如当前快照中的 \"@12\"）。", ok: false)
            }
            guard args["text"] != nil || args["query"] != nil, (args["text"] as? String ?? effectiveQuery).count <= 2_000 else {
                return .init(text: "fill 操作请提供要输入的 text。", ok: false)
            }
            request["selector"] = Self.normalizedSelector(selector)
            request["text"] = args["text"] as? String ?? effectiveQuery
            request["submit"] = args["submit"] as? Bool == true

        case .press:
            let key = (args["key"] as? String ?? "Enter").trimmingCharacters(in: .whitespacesAndNewlines)
            let allowedKeys: Set<String> = [
                "Enter", "Tab", "Escape", "Space", "Backspace",
                "ArrowUp", "ArrowDown", "ArrowLeft", "ArrowRight",
                "PageUp", "PageDown", "Home", "End"
            ]
            guard allowedKeys.contains(key) else {
                return .init(text: "press 仅支持常用页面按键（如 Enter、Tab、Escape、ArrowDown、PageDown）。", ok: false)
            }
            request["key"] = key
            let selector = (args["selector"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !selector.isEmpty, selector.count <= 512 {
                request["selector"] = Self.normalizedSelector(selector)
            }

        case .scroll:
            let direction = (args["direction"] as? String ?? "down").lowercased()
            guard ["up", "down"].contains(direction) else {
                return .init(text: "scroll 请选择 up 或 down。", ok: false)
            }
            request["direction"] = direction

        case .selectTab:
            let tab = (args["tab"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard tab.range(of: #"^p[1-9][0-9]*$"#, options: .regularExpression) != nil else {
                return .init(text: "请提供 tabs 返回的页面标签（如 p1、p2）。", ok: false)
            }
            request["tab"] = tab

        case .resume:
            guard let active = session, active.id != nil, active.awaitingResume else {
                return .init(text: "当前没有等待继续的 Ego 网页任务。", ok: false)
            }
            if let url = active.retryURL { request["url"] = url }
            session?.awaitingResume = false
            session?.retryURL = nil

        case .snapshot, .read, .tabs, .handOff, .close:
            request["action"] = effectiveAction == .read ? Action.snapshot.rawValue : effectiveAction.rawValue
        }

        if session?.owner != owner {
            guard [.open, .siteSearch, .search, .searchJD, .resume].contains(effectiveAction) else {
                return .init(text: "当前对话尚未打开 Ego 页面。请先用 site_search（模拟人工从首页搜索）或 open 打开目标站点。", ok: false)
            }
            session = Session(owner: owner)
        }

        if session?.awaitingResume == true, effectiveAction != .resume {
            return .init(text: "Ego 页面当前已交由用户完成登录或验证，待用户确认完成后再用 action=\"resume\" 继续。", ok: false)
        }

        if let selector = request["selector"] as? String, selector.hasPrefix("@"), session?.observed != true {
            return .init(text: "请先用 snapshot 读取当前标签页的控件编号。", ok: false)
        }
        let input = request["action"] as? String ?? ""
        let interaction = ["click", "follow", "scroll", "fill", "press"].contains(input)
        let targetKey = [session?.pageKey ?? 0, (request["selector"] as? String ?? request["url"] as? String ?? "").hashValue].hashValue
        let scrollKey = [session?.pageKey ?? 0, (request["direction"] as? String ?? "").hashValue].hashValue
        if (input == "click" && session?.lastClick == targetKey) ||
            (input == "scroll" && session?.stalledScroll == scrollKey) {
            return .init(text: "当前页面已执行过此操作，未重复发送。请核对最新页面或选择其他目标。")
        }
        if let id = session?.id { request["space"] = id }
        if effectiveAction != .selectTab, let tab = session?.tab { request["tab"] = tab }

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("plaude-ego-" + UUID().uuidString)
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]) }
        catch { return .init(text: "无法登记本轮浏览器操作。", ok: false) }
        lease = folder
        defer {
            if lease == folder { lease = nil }
            try? FileManager.default.removeItem(at: folder)
        }
        request["lease"] = folder.path
        guard let source = Self.script(request, program: Self.browserProgram) else {
            return .init(text: "无法准备 Ego 网页操作脚本。", ok: false)
        }

        working = owner
        defer { if working == owner { working = nil } }

        let output: String
        do {
            // A missing response after dispatch cannot prove that a browser
            // click or keystroke failed. Never replay it on reconnection.
            output = try await interaction ? invoke(cli, source: source) : invokeWithAutoLaunch(cli, source: source)
        } catch {
            return .init(text: "无法连接 Ego 浏览器。请确认 Ego Lite 已安装并打开后重试。", ok: false)
        }

        let receipts = Self.receipts(output)
        let space = receipts.compactMap(\.space).first ?? session?.id
        let latestTab = receipts.compactMap(\.tab).last ?? session?.tab ?? "p1"

        guard valid(), !Task.isCancelled, session?.owner == owner else {
            return .init(text: "浏览任务已取消。", ok: false)
        }
        if effectiveAction != .tabs {
            session?.observed = false
            session?.links.removeAll()
        }
        session?.id = space
        session?.tab = latestTab

        guard let receipt = receipts.last, receipt.kind != "space" else {
            session?.awaitingResume = false
            session?.retryURL = request["url"] as? String ?? request["homeURL"] as? String
            return .init(text: "Ego 网页等待超时，尚未取得稳定渲染内容。可稍后重试或换用分步 open + snapshot。", ok: false)
        }

        if receipt.kind == "error" {
            session?.awaitingResume = receipt.canResume == true
            session?.retryURL = receipt.retryURL.flatMap(Self.pageURL)?.absoluteString
            return .init(text: receipt.text ?? "Ego 暂时无法操作此网页。", ok: false)
        }

        if receipt.kind == "tabs" {
            return .init(text: receipt.text ?? "当前空间没有可用标签页。")
        }

        if receipt.kind == "handoff" {
            session?.awaitingResume = true
            return .init(text: receipt.text ?? "已将当前 Ego 页面交由用户处理登录或验证。", ok: false)
        }

        let links = (receipt.links ?? []).compactMap { link -> Link? in
            guard let url = Self.pageURL(link.url) else { return nil }
            return Link(title: link.title, url: url.absoluteString)
        }
        session?.links = Set(links.map(\.url))
        session?.observed = !(receipt.snapshot ?? "").isEmpty

        let title = receipt.title ?? "网页"
        let url = receipt.url ?? ""
        let content = (receipt.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let snapshot = (receipt.snapshot ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        let pageKey = [latestTab, url, snapshot.isEmpty ? content : snapshot].hashValue
        session?.pageKey = pageKey
        if input == "click" { session?.lastClick = targetKey }
        if input == "scroll" { session?.stalledScroll = receipt.scrollMoved == false ? scrollKey : nil }

        var sections: [String] = [
            "Ego 真实页面（标签 \(latestTab)）：\(title)",
            "当前地址：\(url)"
        ]
        if let moved = receipt.scrollMoved {
            sections.append(moved ? "已核对网页滚动位置变化。" : "滚动位置未变化，请核对内容区域或页末，勿重复滚动。")
        }
        if let tabsSummary = receipt.tabsSummary, !tabsSummary.isEmpty {
            sections.append("空间标签：\(tabsSummary)")
        }
        if !content.isEmpty {
            sections.append("【结构化提取摘要】\n\(content)")
        }
        if !snapshot.isEmpty {
            sections.append("【Ego 语义快照（可用 @数字 引用继续 click / fill / press）】\n\(snapshot)")
        }
        if snapshot.isEmpty, !links.isEmpty {
            sections.append("页面可点击链接：\n" + links.prefix(15).map { "• \($0.title) — \($0.url)" }.joined(separator: "\n"))
        }

        let card = (content.isEmpty && snapshot.isEmpty) ? nil : Self.jdProductURL(url).map(PiriReplyCard.link)
        return .init(text: sections.joined(separator: "\n\n"), replyCard: card)
    }

    func endTurn(_ owner: UUID) {
        guard session?.owner == owner else { return }
        if working == owner {
            if let lease {
                // Ego registers the actual space before issuing any page action.
                let record = lease.appendingPathComponent("space")
                if let raw = try? String(contentsOf: record, encoding: .utf8), let id = Int(raw) {
                    session?.id = id
                }
                try? FileManager.default.removeItem(at: lease)
                self.lease = nil
            }
            if let process, process.isRunning { process.terminate() }
            working = nil
        }
        session?.links.removeAll()
        session?.observed = false
    }

    func reset() async {
        if let owner = session?.owner { endTurn(owner) }
        guard let id = session?.id else { return }
        session = nil
        _ = await Self.finish(id)
    }

    // MARK: - Process & Ego Lite Auto-Launch

    private func invokeWithAutoLaunch(_ cli: URL, source: String) async throws -> String {
        let first = try await invoke(cli, source: source)
        try Task.checkCancellation()
        let parsed = Self.receipts(first)
        let connectionFailed = parsed.isEmpty || (parsed.last?.kind == "error" && Self.looksDisconnected(first, receipt: parsed.last))
        guard connectionFailed, !Self.isEgoAppRunning else { return first }
        guard await Self.launchEgoAppIfInstalled() else { return first }
        return try await invoke(cli, source: source)
    }

    private static var isEgoAppRunning: Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.citrolabs.ego.lite")
            .contains { !$0.isTerminated }
    }

    private static func looksDisconnected(_ raw: String, receipt: Receipt?) -> Bool {
        let combined = raw + "\n" + (receipt?.text ?? "") + "\n" + (receipt?.code ?? "")
        return combined.range(of: #"(?i)(?:ECONNREFUSED|ENOENT|not running|connect|disconnected|EGO_CONNECTION|EGO_BROWSER_NOT)"#,
                              options: .regularExpression) != nil
    }

    private static func launchEgoAppIfInstalled() async -> Bool {
        let files = FileManager.default
        let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.citrolabs.ego.lite")
            ?? [
                URL(fileURLWithPath: "/Applications/ego lite.app"),
                files.homeDirectoryForCurrentUser.appending(path: "Applications/ego lite.app")
            ].first { files.fileExists(atPath: $0.path) }
        guard let appURL else { return false }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        do {
            _ = try await NSWorkspace.shared.openApplication(at: appURL, configuration: config)
        } catch {
            return false
        }
        for _ in 0..<12 {
            try? await Task.sleep(for: .milliseconds(250))
            if isEgoAppRunning {
                try? await Task.sleep(for: .milliseconds(600))
                return true
            }
        }
        return false
    }

    private func invoke(_ cli: URL, source: String) async throws -> String {
        try Task.checkCancellation()
        let command = Process()
        let stream = Pipe()
        let input = Pipe()
        command.executableURL = cli
        command.arguments = ["nodejs"]
        command.standardInput = input
        command.standardOutput = stream
        command.standardError = stream
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try command.run()
        let payload = Data(source.utf8)
        let writer = input.fileHandleForWriting
        DispatchQueue.global(qos: .userInitiated).async {
            defer { try? writer.close() }
            try? writer.write(contentsOf: payload)
        }
        process = command
        defer { if process === command { process = nil } }
        return await withTaskCancellationHandler {
            await Self.collect(command, stream: stream, seconds: 60)
        } onCancel: {
            if command.isRunning { command.terminate() }
        }
    }

    // MARK: - Site Presets & URL Guards

    static func preset(named raw: String) -> SitePreset? {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return nil }
        switch key {
        case "jd", "jd.com", "京东": return presets.first { $0.key == "jd" }
        case "taobao", "taobao.com", "淘宝": return presets.first { $0.key == "taobao" }
        case "tmall", "tmall.com", "天猫": return presets.first { $0.key == "tmall" }
        case "xiaohongshu", "xhs", "小红书": return presets.first { $0.key == "xiaohongshu" }
        case "bilibili", "b站", "b 站", "哔哩哔哩": return presets.first { $0.key == "bilibili" }
        case "zhihu", "知乎": return presets.first { $0.key == "zhihu" }
        case "weibo", "微博": return presets.first { $0.key == "weibo" }
        case "douban", "豆瓣": return presets.first { $0.key == "douban" }
        case "xianyu", "goofish", "闲鱼": return presets.first { $0.key == "xianyu" }
        case "bing", "必应", "web": return presets.first { $0.key == "bing" }
        default:
            return presets.first { key.contains($0.key) || key.contains($0.hostSuffix) || key.contains($0.name) }
        }
    }

    static func inferPreset(from text: String) -> SitePreset? {
        let lower = text.lowercased()
        let rules: [(String, String)] = [
            (#"(?:京东|jd\.com|\bjd\b)"#, "jd"),
            (#"(?:天猫|tmall)"#, "tmall"),
            (#"(?:淘宝|taobao)"#, "taobao"),
            (#"(?:闲鱼|goofish)"#, "xianyu"),
            (#"(?:小红书|xiaohongshu)"#, "xiaohongshu"),
            (#"(?:b\s*站|哔哩哔哩|bilibili)"#, "bilibili"),
            (#"(?:知乎|zhihu)"#, "zhihu"),
            (#"(?:微博|weibo)"#, "weibo"),
            (#"(?:豆瓣|douban)"#, "douban")
        ]
        for (pattern, key) in rules where lower.range(of: pattern, options: .regularExpression) != nil {
            return preset(named: key)
        }
        return nil
    }

    /// Converts direct scraper-style search URLs (such as `https://search.jd.com/Search?keyword=...`)
    /// into human-simulated homepage search parameters so direct URL risk-control blocks are avoided.
    static func upgradeDirectSearchURL(_ url: URL) -> (preset: SitePreset, query: String)? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = components.host?.lowercased() else { return nil }
        let items = components.queryItems ?? []
        func param(_ names: [String]) -> String? {
            for name in names {
                if let val = items.first(where: { $0.name.lowercased() == name })?.value?
                    .trimmingCharacters(in: .whitespacesAndNewlines), !val.isEmpty {
                    return val
                }
            }
            return nil
        }
        if (host == "search.jd.com" || host == "so.m.jd.com"), let q = param(["keyword", "wq", "key"]),
           let jd = preset(named: "jd") {
            return (jd, q)
        }
        if host == "s.taobao.com", let q = param(["q", "keyword"]), let tb = preset(named: "taobao") {
            return (tb, q)
        }
        if host == "list.tmall.com", let q = param(["q", "keyword"]), let tm = preset(named: "tmall") {
            return (tm, q)
        }
        if host == "search.bilibili.com", let q = param(["keyword", "q"]), let bili = preset(named: "bilibili") {
            return (bili, q)
        }
        return nil
    }

    private static func normalizedSelector(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.range(of: #"^\d+$"#, options: .regularExpression) != nil {
            return "@" + trimmed
        }
        return trimmed
    }

    static func validatedPublicURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 2_000,
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme),
              components.user == nil, components.password == nil,
              let rawHost = components.host?.lowercased(), !rawHost.isEmpty,
              let url = components.url
        else { return nil }

        let host = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host == "localhost" || host == "0.0.0.0" || host == "::1" || host == "::"
            || host.hasSuffix(".local") || host.hasSuffix(".internal") || host.hasSuffix(".localhost") {
            return nil
        }
        if host.contains(":"), host.hasPrefix("fe80:") || host.hasPrefix("fc") || host.hasPrefix("fd") {
            return nil
        }
        let parts = host.split(separator: ".").compactMap { Int($0) }
        if parts.count == 4 && parts.allSatisfy({ (0...255).contains($0) }) {
            let a = parts[0], b = parts[1]
            if a == 0 || a == 10 || a == 127 || (a == 169 && b == 254)
                || (a == 172 && (16...31).contains(b)) || (a == 192 && b == 168) {
                return nil
            }
        }
        return url
    }

    static func pageURL(_ raw: String) -> URL? {
        guard let url = validatedPublicURL(raw),
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = parts.host else { return nil }
        let forbidden = #"(?i)(?:^|[/_.-])(?:add[-_]?to[-_]?cart|add[-_]?cart|cart|checkout|cashier|payments?|buy|purchase|orders?|logout|signout)(?:$|[/_.-])"#
        guard (host + parts.path).range(of: forbidden, options: .regularExpression) == nil else { return nil }
        return url
    }

    private static func jdProductURL(_ raw: String) -> URL? {
        guard let url = pageURL(raw), let host = url.host()?.lowercased(),
              ["item.jd.com", "item.m.jd.com", "npcitem.jd.hk"].contains(host),
              url.path.range(of: #"^/(?:product/)?\d+\.html$"#, options: .regularExpression) != nil else { return nil }
        return url
    }

    private nonisolated static func collect(_ process: Process, stream: Pipe, seconds: Double) async -> String {
        await withCheckedContinuation { completion in
            DispatchQueue.global(qos: .userInitiated).async {
                let deadline = DispatchWorkItem { if process.isRunning { process.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + seconds, execute: deadline)
                let data = stream.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                deadline.cancel()
                completion.resume(returning: String(decoding: data.suffix(120_000), as: UTF8.self))
            }
        }
    }

    private static let receiptPrefix = "PIRI_EGO_V2="

    private static func script(_ request: [String: Any], program: String) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: request, options: [.sortedKeys]),
              let json = String(data: data, encoding: .utf8) else { return nil }
        return "const request = \(json);\n" + program
    }

    private static func receipts(_ output: String) -> [Receipt] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            guard line.hasPrefix(receiptPrefix) else { return nil }
            return try? JSONDecoder().decode(Receipt.self, from: Data(line.dropFirst(receiptPrefix.count).utf8))
        }
    }

    // Claudex releases only the recorded task space and checks ownership in a
    // separate SDK round. finish must be the final operation of its round.
    private static func finish(_ id: Int) async -> PiToolResult {
        let failure = PiToolResult(text: "未能确认 Ego 空间已释放。请重试 close。", ok: false)
        guard let cli = executable else { return failure }
        func run(_ script: String) async -> String? {
            let command = Process(), output = Pipe()
            command.executableURL = cli
            command.arguments = ["nodejs", "-e", script]
            command.standardOutput = output
            command.standardError = output
            guard (try? command.run()) != nil else { return nil }
            let log = await collect(command, stream: output, seconds: 12)
            return command.terminationStatus == 0 ? log : nil
        }
        guard let result = await run("""
        const entry = (await listTaskSpaces()).find(s => s.id === \(id));
        if (entry?.ownership === "agent") {
          const task = await taskSpace(\(id));
          const keep = [];
          for (const tab of await task.tabs()) {
            if (tab.openedBy !== "agent") keep.push(tab.label || (await task.adopt(tab.page)).label);
          }
          if (keep.some(label => !label)) throw new Error("Unable to protect user pages");
          console.log("PLAUDE_EGO_KEEP=" + keep.length);
          await task.finish({keep});
        }
        """), let check = await run("""
        const entry = (await listTaskSpaces()).find(s => s.id === \(id));
        console.log("PLAUDE_EGO_STATE=" + (entry ? entry.ownership : "closed"));
        """) else { return failure }
        let lines = check.components(separatedBy: .newlines)
        if lines.contains("PLAUDE_EGO_STATE=closed") && result.contains("PLAUDE_EGO_KEEP=0") {
            return .init(text: "已关闭本次通话打开的 Ego 浏览器空间。")
        }
        if lines.contains("PLAUDE_EGO_STATE=closed") { return .init(text: "当前 Ego 空间已关闭。") }
        if lines.contains("PLAUDE_EGO_STATE=user") || lines.contains("PLAUDE_EGO_STATE=agentDelegatedToUser") {
            return .init(text: "已停止控制，用户接管的页面仍保留。")
        }
        return failure
    }

    // MARK: - Ego Browser Node.js Program (v2.2.1 SDK)

    private static let browserProgram = #"""
    const emit = receipt => console.log("PIRI_EGO_V2=" + JSON.stringify(receipt));
    // Adapted from Claudex call_browser.wrap_script. Recheck after SDK
    // waits, including the callbacks of Page arrays. Keep native receivers.
    const fs = await import("node:fs");
    function live() {
      if (!fs.existsSync(request.lease)) throw new Error("Browser turn interrupted");
    }
    const handles = new WeakMap();
    function scoped(value) {
      if (!value || typeof value !== "object") return value;
      if (handles.has(value)) return handles.get(value);
      const proxy = new Proxy(value, { get(target, key) {
        const field = Reflect.get(target, key, target);
        if (typeof field !== "function") return scoped(field);
        return (...args) => {
          live();
          const result = Reflect.apply(field, Array.isArray(target) ? proxy : target, args);
          return result && typeof result.then === "function" ?
            result.then(next => { live(); return scoped(next); }) : scoped(result);
        };
      }});
      handles.set(value, proxy); handles.set(proxy, proxy);
      return proxy;
    }
    let task;
    let page;
    let activeLabel = request.tab || "p1";
    let scrollMoved;

    async function resolveActivePage(space, preferredLabel) {
      const tabs = await space.tabs();
      let match = preferredLabel ? tabs.find(t => t.label === preferredLabel) : undefined;
      if (!match) match = tabs.find(t => t.active) ?? tabs[0];
      if (!match) {
        const created = await space.newPage();
        return { page: created, label: created.label };
      }
      if (match.label) {
        return { page: space.page(match.label), label: match.label };
      }
      const adopted = await space.adopt(match.page);
      return { page: adopted, label: adopted.label };
    }

    async function adoptPopupOrActiveTab(space, beforeTargetIds, actionReceipt, currentPage, currentLabel) {
      const popupLabel = actionReceipt?.popups?.[0]?.label;
      if (popupLabel) {
        return { page: space.page(popupLabel), label: popupLabel };
      }
      await currentPage.waitForTimeout(380).catch(() => {});
      const afterTabs = await space.tabs();
      const newest = [...afterTabs].reverse().find(t => !beforeTargetIds.has(t.targetId));
      if (newest) {
        if (newest.label) return { page: space.page(newest.label), label: newest.label };
        const adopted = await space.adopt(newest.page);
        return { page: adopted, label: adopted.label };
      }
      return { page: currentPage, label: currentLabel };
    }

    async function waitForPageHydration(targetPage, timeoutMs = 4500) {
      await targetPage.waitForLoadState("domcontentloaded", { timeout: Math.min(timeoutMs, 5000) }).catch(() => {});
      await targetPage.waitForFunction(() => {
        if (!document.body) return false;
        const host = location.hostname.toLowerCase();
        if (/(^|\.)(passport|login|verify|sec|wappass)\./.test(host)) return true;
        const text = (document.body.innerText || "").trim();
        if (/(^|\.)(jd|taobao|tmall|goofish)\.com$/.test(host) && /search|list|item|detail|s\.taobao/i.test(location.href)) {
          return /[¥￥]\s*\d|\b\d+\.\d{2}\b|已售|评价|自营|旗舰店/.test(text) && text.length >= 240;
        }
        return document.readyState === "complete" && text.length >= 180;
      }, undefined, { timeout: timeoutMs, polling: 160 }).catch(() => {});
    }

    async function locateSearchTargets(targetPage, siteKey) {
      return await targetPage.evaluate((key) => {
        const isVisible = el => {
          if (!el || el.disabled) return false;
          const style = getComputedStyle(el);
          if (style.visibility === "hidden" || style.display === "none" || Number(style.opacity) === 0) return false;
          const rect = el.getBoundingClientRect();
          return rect.width >= 40 && rect.height >= 16 && rect.bottom > 0 && rect.top < innerHeight;
        };
        const cssPath = el => {
          if (el.id && document.querySelectorAll("#" + CSS.escape(el.id)).length === 1) {
            return "#" + CSS.escape(el.id);
          }
          const parts = [];
          let cur = el;
          while (cur && cur.nodeType === 1 && cur !== document.body && parts.length < 5) {
            let seg = cur.tagName.toLowerCase();
            if (cur.id && document.querySelectorAll("#" + CSS.escape(cur.id)).length === 1) {
              parts.unshift("#" + CSS.escape(cur.id));
              break;
            }
            const parent = cur.parentElement;
            if (parent) {
              const siblings = [...parent.children].filter(c => c.tagName === cur.tagName);
              if (siblings.length > 1) seg += `:nth-of-type(${siblings.indexOf(cur) + 1})`;
            }
            parts.unshift(seg);
            cur = parent;
          }
          return parts.join(" > ");
        };

        const preferredInputs = {
          jd: ["#key", "input.text", "input[aria-label*='搜索']", "input[placeholder*='搜索']"],
          taobao: ["#q", "input[name='q']", "input[aria-label*='搜索']"],
          tmall: ["#mq", "#q", "input[name='q']"],
          bilibili: ["input.nav-search-input", "#nav-searchform input", "input[placeholder*='搜索']"],
          xiaohongshu: ["#search-input", "input.search-input", "input[placeholder*='搜索']"],
          zhihu: ["input.SearchBar-input", "input[type='search']", "input[placeholder*='搜索']"],
          weibo: ["input[type='search']", ".woo-input-main", "input[placeholder*='搜索']"],
          douban: ["#inp-query", "input[name='q']"],
          xianyu: ["input.search-input", "input[placeholder*='搜索']", "input[type='search']"],
          bing: ["#sb_form_q", "textarea#sb_form_q", "input[name='q']"]
        }[key || ""] || [];

        const genericInputs = [
          ...preferredInputs,
          "input[type='search']",
          "input[role='searchbox']",
          "input[name='q']",
          "input[name='keyword']",
          "input[name='wd']",
          "input[placeholder*='搜']",
          "input[placeholder*='Search' i]",
          "textarea[name='q']",
          "header input[type='text']",
          "nav input[type='text']",
          "input[type='text']"
        ];

        let inputEl = null;
        for (const sel of genericInputs) {
          const found = [...document.querySelectorAll(sel)].find(isVisible);
          if (found) { inputEl = found; break; }
        }
        if (!inputEl) return { inputSelector: null, buttonSelector: null };

        const preferredButtons = {
          jd: ["#search button.button", ".form button.button", "button[aria-label*='搜索']"],
          taobao: [".btn-search", "button[type='submit']"],
          tmall: ["button[type='submit']", ".mallSearch-input button"],
          bilibili: [".nav-search-btn", "#nav-searchform .nav-search-btn"],
          xiaohongshu: [".search-icon", "div[class*='search-icon']"],
          zhihu: ["button.SearchBar-searchButton", "button[aria-label*='搜索']"],
          douban: [".inp-btn input[type='submit']", "input[type='submit']"],
          xianyu: ["button[class*='search']", "div[class*='search-btn']"],
          bing: ["#search_icon", "#sb_form_go", "label[for='sb_form_go']"]
        }[key || ""] || [];

        let btnEl = null;
        for (const sel of preferredButtons) {
          const found = [...document.querySelectorAll(sel)].find(isVisible);
          if (found) { btnEl = found; break; }
        }
        if (!btnEl) {
          const form = inputEl.closest("form, [role='search'], .search, #search");
          if (form) {
            btnEl = [...form.querySelectorAll("button, input[type='submit'], [role='button']")]
              .find(el => isVisible(el) && /搜|search|查找|go/i.test((el.innerText || el.value || el.getAttribute("aria-label") || el.className || "")));
          }
        }

        return {
          inputSelector: cssPath(inputEl),
          buttonSelector: btnEl ? cssPath(btnEl) : null
        };
      }, request.siteKey || "");
    }

    try {
      live();
      if (request.space === undefined) {
        task = await taskSpace(request.name);
      } else {
        const entry = (await listTaskSpaces()).find(space => space.id === request.space);
        live();
        if (!entry) {
          if (["open", "site_search"].includes(request.action)) {
            task = await taskSpace(request.name);
          } else {
            emit({kind:"error", text:"原来的 Ego 网页空间已关闭，请重新用 site_search 或 open 发起操作。"});
          }
        } else if (request.action === "resume" && entry.ownership === "agentDelegatedToUser") {
          task = await takeOverTaskSpace(entry.id);
        } else if (request.action === "resume" && entry.ownership === "user") {
          task = await claimTaskSpace(entry.id);
        } else if (entry.ownership === "agent") {
          task = await taskSpace(entry.id);
        } else {
          emit({kind:"error", space:entry.id, text:"Ego 浏览器空间当前由用户控制。操作完成后请告诉 Plaude 继续。", canResume:true});
        }
      }

      if (task) {
        fs.writeFileSync(request.lease + "/space", String(task.spaceId), {mode:0o600});
        task = scoped(task);
        emit({kind:"space", space:task.spaceId});

        if (request.action === "hand_off") {
          await task.handOff();
          emit({kind:"handoff", space:task.spaceId, tab:activeLabel, code:"HANDOFF",
                text:"已将当前 Ego 页面交给你操作，完成登录或验证后请告诉 Plaude 继续。", canResume:true});
        } else if (request.action === "tabs") {
          const allTabs = await task.tabs();
          const lines = allTabs.map(t => `${t.active ? "●" : "○"} ${t.label ?? "(未接管)"} — ${t.title || "无标题"} (${t.url || ""})`);
          emit({kind:"tabs", space:task.spaceId, tab:activeLabel, text:lines.join("\n") || "当前没有打开的标签页。"});
        } else {
          let resolved = await resolveActivePage(task, request.action === "resume" ? undefined : activeLabel);
          page = resolved.page;
          activeLabel = resolved.label;
          if (request.action === "resume") {
            const uPage = task.userPage();
            if (uPage) {
              const tabs = await task.tabs();
              const uTab = tabs.find(t => t.active) ?? tabs[0];
              if (uTab && !uTab.label) {
                page = await task.adopt(uTab.page);
                activeLabel = page.label;
              } else if (uTab?.label) {
                page = task.page(uTab.label);
                activeLabel = uTab.label;
              }
            }
          }

          let navigationError;

          if (request.action === "site_search") {
            const currentURL = await page.url().catch(() => "");
            const currentHost = (() => { try { return new URL(currentURL).hostname.toLowerCase(); } catch { return ""; } })();
            const targetHost = String(request.siteHost || "").toLowerCase();
            const alreadyOnSite = targetHost && (currentHost === targetHost || currentHost.endsWith("." + targetHost))
              && !/(^|\.)(passport|login|verify|sec)\./.test(currentHost);

            if (!alreadyOnSite && request.homeURL) {
              try {
                await page.goto(request.homeURL, { waitUntil: "domcontentloaded", timeout: 14_000 });
              } catch (err) {
                navigationError = String(err.message ?? err);
              }
              await page.waitForTimeout(700).catch(() => {});
            }

            let targets = await locateSearchTargets(page, request.siteKey);
            if (!targets.inputSelector && request.homeURL && alreadyOnSite) {
              await page.goto(request.homeURL, { waitUntil: "domcontentloaded", timeout: 14_000 }).catch(() => {});
              await page.waitForTimeout(700).catch(() => {});
              targets = await locateSearchTargets(page, request.siteKey);
            }

            if (targets.inputSelector) {
              const beforeIds = new Set((await task.tabs()).map(t => t.targetId));
              const urlBefore = await page.url().catch(() => "");
              await page.click(targets.inputSelector, { label: "点击站内搜索框", timeout: 4000 }).catch(() => {});
              await page.fill(targets.inputSelector, request.query, { clearFirst: true, timeout: 4500 });
              let actionReceipt;
              if (targets.buttonSelector) {
                actionReceipt = await page.click(targets.buttonSelector, { label: "点击搜索按钮", timeout: 4000 }).catch(() => undefined);
              }
              const switchedAfterClick = await adoptPopupOrActiveTab(task, beforeIds, actionReceipt, page, activeLabel);
              page = switchedAfterClick.page;
              activeLabel = switchedAfterClick.label;

              const urlMid = await page.url().catch(() => "");
              if (switchedAfterClick.label === resolved.label && urlMid === urlBefore) {
                const enterReceipt = await page.press(targets.inputSelector, "Enter", { timeout: 3500 }).catch(() => undefined);
                const switchedAfterEnter = await adoptPopupOrActiveTab(task, beforeIds, enterReceipt, page, activeLabel);
                page = switchedAfterEnter.page;
                activeLabel = switchedAfterEnter.label;
              }
              await waitForPageHydration(page, 5500);
              navigationError = undefined;
            } else if (!navigationError) {
              navigationError = "在首页未定位到可见搜索框，请查看快照后用 click/fill 手动选择输入位置";
            }
          } else if (request.action === "open" && request.url) {
            const prevURL = await page.url().catch(() => "");
            const referer = /^https?:\/\//.test(prevURL) ? prevURL : undefined;
            try {
              await page.goto(request.url, { waitUntil: "domcontentloaded", timeout: 14_000, ...(referer ? { referer } : {}) });
            } catch (error) {
              navigationError = String(error.message ?? error);
            }
            await waitForPageHydration(page, 4800);
          } else if (request.action === "click") {
            const beforeIds = new Set((await task.tabs()).map(t => t.targetId));
            const clickReceipt = await page.click(request.selector, { label: "点击页面元素", timeout: 5000 });
            const next = await adoptPopupOrActiveTab(task, beforeIds, clickReceipt, page, activeLabel);
            page = next.page;
            activeLabel = next.label;
            await waitForPageHydration(page, 4800);
          } else if (request.action === "follow" && request.url) {
            const beforeIds = new Set((await task.tabs()).map(t => t.targetId));
            const matchingSelector = await page.evaluate((targetUrl) => {
              const anchors = [...document.querySelectorAll("a[href]")];
              const hit = anchors.find(a => a.href === targetUrl && a.getBoundingClientRect().width > 0);
              if (!hit) return null;
              if (hit.id) return "#" + CSS.escape(hit.id);
              return null;
            }, request.url).catch(() => null);
            if (matchingSelector) {
              const clickReceipt = await page.click(matchingSelector, { label: "打开页面内链接", timeout: 4000 });
              const next = await adoptPopupOrActiveTab(task, beforeIds, clickReceipt, page, activeLabel);
              page = next.page;
              activeLabel = next.label;
            } else {
              const prevURL = await page.url().catch(() => "");
              const referer = /^https?:\/\//.test(prevURL) ? prevURL : undefined;
              await page.goto(request.url, { waitUntil: "domcontentloaded", timeout: 14_000, ...(referer ? { referer } : {}) })
                .catch(e => { navigationError = String(e.message ?? e); });
            }
            await waitForPageHydration(page, 4800);
          } else if (request.action === "fill") {
            const beforeIds = new Set((await task.tabs()).map(t => t.targetId));
            await page.click(request.selector, { label: "点击输入框", timeout: 4000 }).catch(() => {});
            await page.fill(request.selector, request.text, { clearFirst: true, timeout: 4500 });
            if (request.submit) {
              const pressReceipt = await page.press(request.selector, "Enter", { timeout: 4000 });
              const next = await adoptPopupOrActiveTab(task, beforeIds, pressReceipt, page, activeLabel);
              page = next.page;
              activeLabel = next.label;
              await waitForPageHydration(page, 5000);
            } else {
              await page.waitForTimeout(250).catch(() => {});
            }
          } else if (request.action === "press") {
            const beforeIds = new Set((await task.tabs()).map(t => t.targetId));
            let pressReceipt;
            if (request.selector) {
              pressReceipt = await page.press(request.selector, request.key, { timeout: 4000 });
            } else {
              await page.keyboard.press(request.key);
            }
            if (request.key === "Enter") {
              const next = await adoptPopupOrActiveTab(task, beforeIds, pressReceipt, page, activeLabel);
              page = next.page;
              activeLabel = next.label;
              await waitForPageHydration(page, 4500);
            } else {
              await page.waitForTimeout(300).catch(() => {});
            }
          } else if (request.action === "scroll") {
            // Use the same visible scroll container for hit testing and
            // readback. Never scroll the whole page behind a nested pane.
            const probe = (position) => {
              const x = position?.x ?? Math.floor(innerWidth * 0.55);
              const y = position?.y ?? Math.floor(innerHeight * 0.60);
              let node = document.elementFromPoint(x, y);
              while (node && node !== document.body && node !== document.documentElement) {
                if (node.scrollHeight > node.clientHeight + 1 && /auto|scroll|overlay/.test(getComputedStyle(node).overflowY)) break;
                node = node.parentElement;
              }
              if (!node || node === document.body || node === document.documentElement) node = document.scrollingElement;
              if (!node) return {x, y, h:innerHeight};
              const box = node.getBoundingClientRect();
              const h = Math.min(node.clientHeight, innerHeight, Math.min(innerHeight, box.bottom) - Math.max(0, box.top));
              return {x, y, h:h > 0 ? h : innerHeight, top:node.scrollTop, root:node === document.scrollingElement};
            };
            const viewport = await page.evaluate(probe, null);
            await page.mouse.move(viewport.x, viewport.y, { label: "定位网页浏览区域" });
            const pixels = Math.max(1, Math.min(680, Math.round(viewport.h * 0.80)));
            await page.mouse.wheel(0, request.direction === "up" ? -pixels : pixels, { label: "滚动查看页面数据" });
            for (const delay of [95, 130]) {
              await page.waitForTimeout(delay).catch(() => {});
              const after = await page.evaluate(probe, viewport).catch(() => null);
              if (!after || after.root !== viewport.root || viewport.top == null || after.top == null) {
                scrollMoved = undefined;
                break;
              }
              scrollMoved = Math.abs(after.top - viewport.top) > 0.5;
              if (scrollMoved) break;
            }
          } else if (request.action === "resume" && request.url) {
            await page.goto(request.url, { waitUntil: "domcontentloaded", timeout: 14_000 }).catch(() => {});
            await waitForPageHydration(page, 4500);
          }

          let snapshotText = "";
          let capturedSnapshot = "";
          try {
            const rawSnap = await page.snapshot({ scope: request.fullPage ? "full_page" : "only_within_viewport" });
            capturedSnapshot = String(rawSnap ?? "").trim().slice(0, request.fullPage ? 7_200 : 4_800);
          } catch {}

          let data;
          try {
            data = await page.evaluate((hasSnap) => {
              const root = document.body;
              const content = root?.innerText ?? "";
              const title = document.title ?? "";
              const url = location.href;
              const host = location.hostname.toLowerCase();
              const path = location.pathname.toLowerCase();
              const visible = node => {
                const box = node.getBoundingClientRect();
                return box.width > 0 && box.height > 0 && getComputedStyle(node).visibility !== "hidden";
              };
              const blocked = document.documentURI.startsWith("chrome-error:") ||
                (content.length < 900 && /ERR_[A-Z_]+/.test(content));

              const rows = new Set();
              const main = document.querySelector("main") ?? root;
              if (/(^|\.)jd\.com$/.test(host)) {
                for (const item of main?.querySelectorAll("[data-sku], .gl-item, .plugin_goodsCardWrapper, [class*='goodsCard']") ?? []) {
                  if (rows.size >= 12 || !visible(item)) continue;
                  const itemText = item.innerText?.trim().replace(/\n{3,}/g, "\n").slice(0, 380);
                  const itemLink = item.querySelector('a[href*="item.jd.com/"], a[href*="npcitem.jd.hk/"]');
                  if (itemText && /[¥￥]|\b\d+[.]\d{2}\b/.test(itemText)) {
                    rows.add(itemText + (itemLink ? "\n" + itemLink.href : ""));
                  }
                }
              } else if (/(^|\.)(taobao|tmall)\.com$/.test(host)) {
                for (const item of main?.querySelectorAll("[class*='Card--doubleCard'], [class*='doubleCardWrapper'], [data-spm-anchor-id*='item']") ?? []) {
                  if (rows.size >= 12 || !visible(item)) continue;
                  const itemText = item.innerText?.trim().replace(/\n{3,}/g, "\n").slice(0, 360);
                  if (itemText && /[¥￥]|\b\d+[.]\d{2}\b/.test(itemText)) rows.add(itemText);
                }
              } else if (/(^|\.)bing\.com$/.test(host)) {
                for (const item of document.querySelectorAll("#b_results .b_algo") ?? []) {
                  if (rows.size >= 8 || !visible(item)) continue;
                  const itemText = item.innerText?.trim().slice(0, 340);
                  const itemLink = item.querySelector("h2 a[href]");
                  if (itemText) rows.add(itemText + (itemLink ? "\n" + itemLink.href : ""));
                }
              }

              const detail = [];
              if (/^(?:item(?:\.m)?\.jd\.com|npcitem\.jd\.hk)$/.test(host)) {
                const name = [...(main?.querySelectorAll(".sku-name, #name h1, h1") ?? [])]
                  .find(visible)?.innerText?.trim();
                if (name) detail.push(name.slice(0, 260));
                for (const price of main?.querySelectorAll(".p-price, .summary-price, [class*='price']") ?? []) {
                  if (detail.length >= 6 || !visible(price)) continue;
                  const label = price.innerText?.trim().slice(0, 160);
                  if (label && /[¥￥]|\b\d+[.]\d{2}\b/.test(label) && !detail.includes(label)) detail.push(label);
                }
              }

              const hasSearchBox = !![...document.querySelectorAll("input, textarea")].find(el => visible(el));
              const hasSubstantiveData = rows.size > 0 || detail.length > 0 || content.length >= 1_600 || hasSearchBox;
              const isDedicatedAuthRoute =
                /(^|\.)(passport|login|verify|sec|wappass)\./.test(host) ||
                /^\/(login|passport|captcha|verify)(\/|$)/.test(path);
              const isHardVerificationModal =
                !hasSubstantiveData && content.length < 1_600 &&
                /安全验证|滑动滑块|拖动滑块|完成拼图|人机验证|行为验证|请完成验证|扫码登录|登录后查看价格|verify you are human/i.test(title + "\n" + content);
              const manual = isDedicatedAuthRoute || isHardVerificationModal;

              const seen = new Set();
              const links = [];
              for (const node of main?.querySelectorAll("a[href]") ?? []) {
                const label = (node.innerText || node.getAttribute("aria-label") || "").trim();
                if (!label || seen.has(node.href) || !/^https?:\/\//.test(node.href) || !visible(node)) continue;
                seen.add(node.href);
                links.push({ title: label.replace(/\s+/g, " ").slice(0, 100), url: node.href.slice(0, 1_600) });
                if (links.length >= 16) break;
              }

              // Avoid duplicating raw innerText when a semantic snapshot is already present.
              const structured = rows.size && !detail.length
                ? [...rows].join("\n\n").slice(0, 2_400)
                : detail.length
                  ? [...detail, hasSnap ? "" : (main?.innerText ?? content).slice(0, 2_400)].filter(Boolean).join("\n\n")
                  : hasSnap
                    ? ""
                    : (main?.innerText ?? content).slice(0, 3_600);

              return {
                title, url, blocked, manual,
                text: structured.trim().slice(0, 3_600),
                error: content.match(/ERR_[A-Z_]+/)?.[0],
                links
              };
            }, Boolean(capturedSnapshot));
          } catch (error) {
            if (!navigationError && !capturedSnapshot) throw error;
          }

          const tabsNow = await task.tabs().catch(() => []);
          const tabsSummary = tabsNow.length > 1
            ? tabsNow.map(t => `${t.label === activeLabel ? "*" : ""}${t.label ?? "?"}:${(t.title || "").slice(0, 26)}`).join(" | ")
            : "";

          const code = data?.error ?? navigationError?.match(/ERR_[A-Z_]+/)?.[0];
          if (data?.manual) {
            await task.handOff();
            emit({
              kind: "error", space: task.spaceId, tab: activeLabel, code: "HANDOFF",
              text: "当前网页弹出登录或人工安全验证界面，已将 Ego 空间交给用户操作。请告知用户在 Ego Lite 中完成登录或验证后说「继续」，随后调用 resume 恢复读取。",
              canResume: true
            });
          } else if ((data?.blocked || (!data && !capturedSnapshot)) && navigationError) {
            const requested = request.url ?? request.homeURL ?? data?.url ?? "";
            emit({
              kind: "error", space: task.spaceId, tab: activeLabel, code,
              text: "Ego 未能打开 " + requested + (code ? "（" + code + "）" : "") + "：" + navigationError,
              canResume: true, retryURL: request.url ?? request.homeURL
            });
          } else {
            emit({
              kind: "page", scrollMoved,
              space: task.spaceId,
              tab: activeLabel,
              tabsSummary,
              title: data?.title ?? "网页",
              url: data?.url ?? (await page.url().catch(() => "")),
              text: data?.text ?? "",
              snapshot: capturedSnapshot,
              links: data?.links ?? []
            });
          }
        }
      }
    } catch (error) {
      const msg = String(error?.message ?? error ?? "");
      const code = String(error?.code ?? msg).match(/EGO_[A-Z_]+/)?.[0];
      emit({
        kind: "error",
        space: task?.spaceId,
        tab: activeLabel,
        code,
        canResume: false,
        text: "Ego 操作未能完成" + (code ? "（" + code + "）" : "") + "：" + msg.slice(0, 260) + "。可调用 snapshot 查看最新状态后调整 selector 重试。"
      });
    }
    """#
}
