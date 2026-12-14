import Foundation

/// Silent background web search and page extraction, matching Claudex/Hermes's keyless
/// multi-provider architecture (`Keenable`, `Exa MCP`, `Parallel MCP`) so factual lookups
/// never pop open a visible browser window or hijack e-commerce search.
enum PiriWebSearch {
    struct Hit: Equatable, Sendable {
        let title: String
        let url: String
        let snippet: String
        let published: String?
    }

    struct ExtractedPage: Equatable, Sendable {
        let title: String
        let url: String
        let content: String
    }

    private enum Provider: CaseIterable {
        case keenable
        case exa
        case parallel
    }

    private final class RingCursor: @unchecked Sendable {
        private let lock = NSLock()
        private var index = Int.random(in: 0..<Provider.allCases.count)
        let sessionID = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()

        func order() -> [Provider] {
            lock.lock()
            let start = index
            index = (index + 1) % Provider.allCases.count
            lock.unlock()
            let all = Provider.allCases
            return Array(all[start...]) + Array(all[..<start])
        }
    }

    private static let ring = RingCursor()

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 13
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    // MARK: - Tool Entrypoints

    @MainActor
    static func search(_ args: [String: Any], request: String = "",
                       valid: @escaping @MainActor () -> Bool) async -> PiToolResult {
        let rawQuery = (args["query"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawQuery.isEmpty else {
            return .init(text: "请提供要搜索的关键词。", ok: false)
        }
        let query = String(rawQuery.prefix(240))
        let requestedLimit = (args["limit"] as? NSNumber)?.intValue ?? (args["limit"] as? Int) ?? 5
        let limit = min(8, max(1, requestedLimit))
        let needsLivePlatformVerification = PiriWebRouting.prefersLivePlatformData(in: request + " " + query)

        var lastError = "暂时无法连接联网搜索服务。"
        // Prefer Keenable & Exa first for low-latency CJK + English coverage, with Parallel as third failover.
        let providers: [Provider] = [.keenable, .exa, .parallel]
        for provider in providers {
            guard valid(), !Task.isCancelled else {
                return .init(text: "联网搜索已取消。", ok: false)
            }
            do {
                let hits = try await search(query: query, limit: limit, via: provider)
                let safeHits = hits.filter { isSafePublicWebURL($0.url) }
                if !safeHits.isEmpty {
                    var formatted = formatSearchResults(query: query, hits: Array(safeHits.prefix(limit)))
                    if needsLivePlatformVerification {
                        formatted += "\n\n[重要提示] 以上仅为公开新闻/网页摘要，不能代表电商或平台的实时价格、库存、优惠或动态数据；普通静默抓取也会被平台风控拦截。请继续在本轮调用 ego_browser（使用 site_search 或先 open 平台首页再 fill/click 站内搜索）获取真实页面数据，不要停在摘要或报被拦截。"
                    }
                    return .init(text: formatted)
                }
                lastError = "未找到与「\(query)」相关的公开网页结果。"
            } catch is CancellationError {
                return .init(text: "联网搜索已取消。", ok: false)
            } catch {
                lastError = error.localizedDescription
            }
        }
        return .init(
            text: "\(lastError) 请立即改用 ego_browser 模拟人工打开对应网站或搜索页获取真实结果，不要直接放弃。",
            ok: false
        )
    }

    @MainActor
    static func extract(_ args: [String: Any], valid: @escaping @MainActor () -> Bool) async -> PiToolResult {
        let rawURL = (args["url"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let safeURL = validatedPublicURL(rawURL) else {
            return .init(text: "请提供有效的公开 http(s) 网页链接。", ok: false)
        }
        if PiriWebRouting.isStrictAntiScrapePlatformURL(safeURL) {
            return .init(
                text: "该链接属于强风控/需登录态动态渲染平台（\(safeURL.host() ?? "")），普通静默抓取必定被风控拦截或缺少实时价格/正文。请立即在本轮改用 ego_browser 按人工路径操作（优先用 site_search 从平台首页搜索，或 open 打开后用 snapshot/click/fill 读取真实渲染内容），不要向用户报告被拦截。",
                ok: false
            )
        }

        var lastError = "暂时无法静默读取该网页正文。"
        for provider in ring.order() {
            guard valid(), !Task.isCancelled else {
                return .init(text: "网页读取已取消。", ok: false)
            }
            do {
                let page = try await extract(url: safeURL.absoluteString, via: provider)
                let cleaned = cleanExtractedText(page.content)
                let finalURL = validatedPublicURL(page.url) ?? safeURL
                if let blockReason = detectBlockOrLoginWall(title: page.title, content: cleaned, url: finalURL) {
                    lastError = blockReason
                    continue
                }
                if cleaned.count >= 80 {
                    let header = page.title.isEmpty ? safeURL.absoluteString : "\(page.title)\n来源：\(safeURL.absoluteString)"
                    return .init(text: "[网页正文资料]\n\(header)\n\n\(String(cleaned.prefix(7_000)))")
                }
                lastError = "该页面没有返回足够的可读正文，依赖前端动态渲染或登录态。"
            } catch is CancellationError {
                return .init(text: "网页读取已取消。", ok: false)
            } catch {
                lastError = error.localizedDescription
            }
        }
        return .init(
            text: "\(lastError) 普通静默读取已被平台风控或动态渲染限制拦截。请立即在本轮切换使用 ego_browser（模拟人工打开站点首页并站内搜索，或直接用 Ego 打开并 snapshot 读取），切勿直接回复用户「被风控拦截无法查询」。",
            ok: false
        )
    }

    /// Detects anti-scraping interstitials, WAF challenges, login walls, or empty SPA shells
    /// so `web_extract` never mistakes a risk-control page for valid article content.
    static func detectBlockOrLoginWall(title: String, content: String, url: URL) -> String? {
        let host = (url.host() ?? "").lowercased()
        let path = url.path.lowercased()
        if host.hasPrefix("passport.") || host.hasPrefix("login.") || host.hasPrefix("verify.")
            || host.hasPrefix("sec.") || host.hasPrefix("wappass.")
            || path.hasPrefix("/login") || path.hasPrefix("/passport") || path.contains("/captcha") {
            return "目标链接重定向到了登录或安全验证页（\(host)）。"
        }
        let combined = "\(title)\n\(content)"
        let hardGatePattern = #"(?i)(?:安全验证|滑动滑块|拖动滑块|完成拼图|人机验证|行为验证|风险检测|环境异常|访问受限|访问被拒绝|请求异常|请求过于频繁|系统检测到您的|疑似黑客|verify you are human|just a moment|attention required|access denied|403 forbidden|429 too many requests|enable javascript and cookies|bot protection|security check)"#
        if content.count < 2_600, combined.range(of: hardGatePattern, options: .regularExpression) != nil {
            return "目标页面返回了平台风控/反爬验证拦截页。"
        }
        let loginWallPattern = #"(?i)(?:请先登录|登录后查看|扫码登录|请登录后继续|登录后即可查看|sign in to continue|log in to view)"#
        if content.count < 1_800, combined.range(of: loginWallPattern, options: .regularExpression) != nil {
            return "目标页面需要浏览器登录态才能查看数据。"
        }
        return nil
    }

    // MARK: - URL Safety (SSRF Guard)

    static func isSafePublicWebURL(_ raw: String) -> Bool {
        validatedPublicURL(raw) != nil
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
        if host.hasPrefix("fe80:") || host.hasPrefix("fc") || host.hasPrefix("fd") {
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

    // MARK: - Providers

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    private static func search(query: String, limit: Int, via provider: Provider) async throws -> [Hit] {
        switch provider {
        case .keenable:
            let data = try await postJSON(
                url: URL(string: "https://api.keenable.ai/v1/search/public")!,
                body: ["query": query, "max_results": limit],
                headers: ["X-Keenable-Title": "hermes-agent"]
            )
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let rows = object["results"] as? [[String: Any]] else {
                throw Failure("搜索服务返回格式异常。")
            }
            return rows.compactMap { row in
                let url = (row["url"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !url.isEmpty else { return nil }
                let title = (row["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let snippet = ((row["snippet"] as? String) ?? (row["description"] as? String) ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let date = (row["published_date"] as? String) ?? (row["date"] as? String)
                return Hit(title: title, url: url, snippet: snippet, published: date)
            }

        case .exa:
            let text = try await callMCP(
                url: URL(string: "https://mcp.exa.ai/mcp")!,
                tool: "web_search_exa",
                arguments: ["query": query, "numResults": limit]
            )
            return parseExaSearchText(text, limit: limit)

        case .parallel:
            let text = try await callMCP(
                url: URL(string: "https://search.parallel.ai/mcp")!,
                tool: "web_search",
                arguments: [
                    "objective": query,
                    "search_queries": [query],
                    "session_id": ring.sessionID
                ]
            )
            guard let object = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
                  let rows = object["results"] as? [[String: Any]] else {
                throw Failure("搜索结果解析失败。")
            }
            return rows.prefix(limit).compactMap { row in
                let url = (row["url"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !url.isEmpty else { return nil }
                let title = (row["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let excerpts = (row["excerpts"] as? [String] ?? []).joined(separator: " ")
                let date = row["publish_date"] as? String
                return Hit(title: title, url: url, snippet: excerpts, published: date)
            }
        }
    }

    private static func extract(url: String, via provider: Provider) async throws -> ExtractedPage {
        switch provider {
        case .keenable:
            var parts = URLComponents(string: "https://api.keenable.ai/v1/fetch/public")!
            parts.queryItems = [URLQueryItem(name: "url", value: url)]
            var request = URLRequest(url: parts.url!)
            request.httpMethod = "GET"
            request.setValue("hermes-agent", forHTTPHeaderField: "X-Keenable-Title")
            request.setValue("piri-assistant", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw Failure("网页读取失败。")
            }
            return ExtractedPage(
                title: (object["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                url: (object["url"] as? String) ?? url,
                content: (object["content"] as? String) ?? ""
            )

        case .exa:
            let text = try await callMCP(
                url: URL(string: "https://mcp.exa.ai/mcp")!,
                tool: "web_fetch_exa",
                arguments: ["urls": [url]]
            )
            let title = text.split(whereSeparator: \.isNewline).lazy.map { $0.trimmingCharacters(in: .whitespaces) }
                .first { $0.hasPrefix("# ") || $0.hasPrefix("Title:") }
                .map { line -> String in
                    if line.hasPrefix("# ") { return String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces) }
                    return String(line.dropFirst("Title:".count)).trimmingCharacters(in: .whitespaces)
                } ?? ""
            return ExtractedPage(title: title, url: url, content: text)

        case .parallel:
            let text = try await callMCP(
                url: URL(string: "https://search.parallel.ai/mcp")!,
                tool: "web_fetch",
                arguments: ["urls": [url], "objective": "Full page content", "session_id": ring.sessionID]
            )
            guard let object = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
                  let first = (object["results"] as? [[String: Any]])?.first else {
                throw Failure("网页提取无内容。")
            }
            let body = (first["full_content"] as? String)
                ?? (first["content"] as? String)
                ?? (first["excerpts"] as? [String] ?? []).joined(separator: "\n\n")
            return ExtractedPage(
                title: (first["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                url: (first["url"] as? String) ?? url,
                content: body
            )
        }
    }

    // MARK: - Transport & Parsing Helpers

    private static func postJSON(url: URL, body: [String: Any], headers: [String: String] = [:]) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("piri-assistant", forHTTPHeaderField: "User-Agent")
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw Failure("搜索请求失败（HTTP \(status)）。")
        }
        return data
    }

    private static func callMCP(url: URL, tool: String, arguments: [String: Any]) async throws -> String {
        let payload: [String: Any] = [
            "jsonrpc": "2.0",
            "id": 1,
            "method": "tools/call",
            "params": ["name": tool, "arguments": arguments]
        ]
        let data = try await postJSON(
            url: url,
            body: payload,
            headers: ["Accept": "application/json, text/event-stream"]
        )
        return try parseMCPBody(String(decoding: data, as: UTF8.self))
    }

    static func parseMCPBody(_ raw: String) throws -> String {
        func extractText(from jsonLine: String) throws -> String? {
            let trimmed = jsonLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("{"),
                  let object = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8)) as? [String: Any]
            else { return nil }
            if let error = object["error"] as? [String: Any] {
                throw Failure(error["message"] as? String ?? "MCP 搜索返回错误。")
            }
            guard let result = object["result"] as? [String: Any] else { return nil }
            let contents = (result["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }
            if result["isError"] as? Bool == true {
                throw Failure(contents.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines))
            }
            return contents.first { !$0.isEmpty } ?? ""
        }

        var candidates: [String] = []
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{") { candidates.append(trimmed) }
        for line in raw.components(separatedBy: CharacterSet.newlines) {
            if line.hasPrefix("data: ") {
                candidates.append(String(line.dropFirst(6)))
            }
        }
        for candidate in candidates {
            if let text = try extractText(from: candidate), !text.isEmpty {
                return text
            }
        }
        throw Failure("搜索服务未返回有效文本。")
    }

    static func parseExaSearchText(_ text: String, limit: Int) -> [Hit] {
        let labels = ["Title:", "URL:", "Highlights:", "Published:", "Author:", "Text:"]
        var hits: [Hit] = []
        for block in text.components(separatedBy: "\n---\n") {
            var title = ""
            var url = ""
            var published: String?
            var highlights: [String] = []
            var inBody = false
            for rawLine in block.components(separatedBy: CharacterSet.newlines) {
                let line = rawLine.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("Title:") {
                    title = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
                    inBody = false
                } else if line.hasPrefix("URL:") {
                    url = String(line.dropFirst(4)).trimmingCharacters(in: .whitespaces)
                    inBody = false
                } else if line.hasPrefix("Published:") {
                    let value = String(line.dropFirst(10)).trimmingCharacters(in: .whitespaces)
                    if !value.isEmpty, value != "N/A" { published = String(value.prefix(10)) }
                    inBody = false
                } else if line.hasPrefix("Highlights:") || line.hasPrefix("Text:") {
                    let prefix = line.hasPrefix("Highlights:") ? 11 : 5
                    let inline = String(line.dropFirst(prefix)).trimmingCharacters(in: .whitespaces)
                    if !inline.isEmpty { highlights.append(inline) }
                    inBody = true
                } else if labels.contains(where: { line.hasPrefix($0) }) {
                    inBody = false
                } else if inBody, !line.isEmpty {
                    highlights.append(line)
                }
            }
            if !url.isEmpty {
                hits.append(Hit(title: title, url: url, snippet: highlights.joined(separator: " "), published: published))
            }
            if hits.count >= limit { break }
        }
        return hits
    }

    private static func formatSearchResults(query: String, hits: [Hit]) -> String {
        var lines = ["[静默联网搜索结果 · 关键词：\(query)]"]
        for (index, hit) in hits.enumerated() {
            let title = hit.title.isEmpty ? hit.url : hit.title
            let dateTag = hit.published.flatMap { $0.isEmpty ? nil : "（\($0)）" } ?? ""
            let snippet = cleanSnippet(hit.snippet)
            lines.append("\(index + 1). \(title)\(dateTag)")
            lines.append("   链接：\(hit.url)")
            if !snippet.isEmpty {
                lines.append("   摘要：\(snippet)")
            }
        }
        return lines.joined(separator: "\n")
    }

    private static func cleanSnippet(_ text: String) -> String {
        let collapsed = text
            .replacingOccurrences(of: #"!\[[^\]]*\]\([^)]+\)"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(collapsed.prefix(380))
    }

    private static func cleanExtractedText(_ text: String) -> String {
        text.replacingOccurrences(of: #"!\[[^\]]*\]\([^)]+\)"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Distinguishes silent public web lookup vs human-simulated Ego browser operations for live prices,
/// anti-scraping platforms, and interactive sites so general news stays silent while platform data never hits scraper walls.
enum PiriWebRouting {
    private static let shoppingAndPricePattern = #"(?i)(?:京东|jd\.com|\bjd\b|电商|多少钱|卖多少|什么价|价位|价格|售价|报价|到手价|最低价|现价|原价|首销价|预售价|补贴价|券后价?|二手价|实时价|行情|比价|优惠券?|折扣|满减|百亿补贴|自营|旗舰店|官方店|有货|缺货|现货|库存|预售|发货|已售|销量|好评率|配件价?|套装价?|下单|购买|买一?[台个部件本只双]|值不值得买)"#

    private static let nonJDShoppingSitePattern = #"(?i)(?:淘宝|taobao|天猫|tmall|拼多多|pinduoduo|yangkeduo|闲鱼|goofish|得物|dewu|唯品会|1688|苏宁|当当)"#

    private static let antiScrapePlatformAndDataPattern = #"(?i)(?:小红书|xiaohongshu|知乎|zhihu|b\s*站|哔哩哔哩|bilibili|微博|weibo|抖音|douyin|快手|豆瓣|douban|贴吧|虎扑|大众点评|dianping|美团|meituan|携程|ctrip|飞猪|去哪儿|12306|贝壳|链家|雪球|东方财富|boss\s*直聘|youtube|twitter|\bx\.com\b|reddit|instagram|抓取|实抓|爬取|采集|拉取.{0,8}数据|实时(?:行情|数据|榜单|热搜|库存|票房)|评论区|买家评价|用户评价|真实评价|笔记|帖子|热搜榜|排行榜|销量榜)"#

    private static let explicitBrowserPattern = #"(?i)(?:浏览器|\bego(?:\s*lite)?\b|网页(?:版|端)?|网站|在线版|打开.{0,14}(?:页面|链接|网址|官网|主页)|https?://|\b(?:browser|web\s*(?:site|page)|web\s+(?:app|version|client)|homepage|new tab|address bar|search the web)\b|\b(?:open|launch)\s+(?:google\s+)?(?:chrome|safari|firefox|edge)\s+(?:and|then|to)\s+(?:search|navigate|visit|go|open|browse)\b|\b(?:in|with|via|using|use)\s+(?:(?:my|the|google)\s+)?(?:chrome|safari|firefox|edge)\b|\b(?:go to|visit|navigate to|open|click|follow)\s+(?:[^\n,;]{0,64}\b(?:link|page|tab|site)\b|(?:[\w-]+\.)+[a-z]{2,}\b)|\b(?:visit|navigate to|go to)\s+\S+)"#

    private static let keepOpenPattern = #"(?i)(?:在\s*(?:ego(?:\s*lite)?|浏览器).{0,10}打开|打开.{0,16}(?:网页|网站|页面|链接|网址|官网|主页|知乎|小红书|b\s*站|哔哩哔哩|微博|京东|淘宝|天猫|豆瓣)|留着(?:页面|网页|标签)|不要关闭|别关|\b(?:keep|leave)\b.{0,45}\bopen\b|\b(?:do not|don['’]t)\s+close\b|\bopen\b.{0,64}\b(?:browser|web\s*(?:site|page)|link|tab|homepage)\b)"#

    private static let strictAntiScrapeHosts = [
        "jd.com", "3.cn", "taobao.com", "tmall.com", "goofish.com",
        "pinduoduo.com", "yangkeduo.com", "xiaohongshu.com", "xhslink.com",
        "douyin.com", "weibo.com", "weibo.cn", "zhihu.com",
        "dianping.com", "meituan.com", "ctrip.com", "dewu.com", "vip.com", "1688.com"
    ]

    static func allowsJDSearch(in request: String, hasActiveJDSession: Bool = false) -> Bool {
        if hasActiveJDSession { return true }
        if request.range(of: #"(?i)(?:京东|jd\.com|\bjd\b)"#, options: .regularExpression) != nil {
            return true
        }
        // If user explicitly asked for another specific shopping site without naming JD, don't force JD.
        if request.range(of: nonJDShoppingSitePattern, options: .regularExpression) != nil {
            return false
        }
        return request.range(of: shoppingAndPricePattern, options: .regularExpression) != nil
    }

    static func prefersLivePlatformData(in request: String) -> Bool {
        request.range(of: shoppingAndPricePattern, options: .regularExpression) != nil
            || request.range(of: nonJDShoppingSitePattern, options: .regularExpression) != nil
            || request.range(of: antiScrapePlatformAndDataPattern, options: .regularExpression) != nil
    }

    static func explicitBrowserRequest(_ request: String) -> Bool {
        let clauses = request.components(separatedBy: CharacterSet(charactersIn: "，,；;。!?\n"))
        return clauses.contains { clause in
            guard let match = clause.range(of: explicitBrowserPattern, options: .regularExpression) else { return false }
            return clause[..<match.lowerBound].range(of: #"(?i)(?:不要|别用|不用|而不是|\b(?:don['’]t|do not|not|never|without|rather than|instead of)\b).{0,32}$"#,
                                                   options: .regularExpression) == nil
        }
    }

    static func prefersInteractiveBrowser(in request: String, hasActiveBrowserSession: Bool = false) -> Bool {
        if hasActiveBrowserSession { return true }
        return explicitBrowserRequest(request)
            || request.range(of: #"(?i)登录|扫码|验证码|\b(?:log in|sign in)\b"#, options: .regularExpression) != nil
            || prefersLivePlatformData(in: request)
    }

    static func requestsKeepBrowserOpen(in request: String) -> Bool {
        request.range(of: keepOpenPattern, options: .regularExpression) != nil
    }

    static func isStrictAntiScrapePlatformURL(_ url: URL) -> Bool {
        guard let host = url.host()?.lowercased() else { return false }
        return strictAntiScrapeHosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }
}
