import AppKit

/// A bounded AppKit route for the built-in apps that a user explicitly asks to open.
@MainActor
enum PiriNativeApps {
    enum App: String, CaseIterable {
        case music, podcasts, maps, notes, calendar, reminders, clock, weather, photos
        case contacts, mail, messages, phone, facetime, home, books, finder, settings, shortcuts, calculator, dictionary, safari
        case findMy = "find_my"
        case voiceMemos = "voice_memos"
        case systemInformation = "system_information"
        case activityMonitor = "activity_monitor"

        var bundleID: String {
            switch self {
            case .music: "com.apple.Music"
            case .podcasts: "com.apple.podcasts"
            case .maps: "com.apple.Maps"
            case .notes: "com.apple.Notes"
            case .calendar: "com.apple.iCal"
            case .reminders: "com.apple.reminders"
            case .clock: "com.apple.clock"
            case .weather: "com.apple.weather"
            case .photos: "com.apple.Photos"
            case .contacts: "com.apple.AddressBook"
            case .mail: "com.apple.mail"
            case .messages: "com.apple.MobileSMS"
            case .phone: "com.apple.mobilephone"
            case .facetime: "com.apple.FaceTime"
            case .home: "com.apple.Home"
            case .books: "com.apple.iBooksX"
            case .finder: "com.apple.finder"
            case .settings: "com.apple.systempreferences"
            case .shortcuts: "com.apple.shortcuts"
            case .calculator: "com.apple.calculator"
            case .dictionary: "com.apple.Dictionary"
            case .safari: "com.apple.Safari"
            case .findMy: "com.apple.findmy"
            case .voiceMemos: "com.apple.VoiceMemos"
            case .systemInformation: "com.apple.SystemProfiler"
            case .activityMonitor: "com.apple.ActivityMonitor"
            }
        }
    }

    static func launch(_ args: [String: Any], valid: () -> Bool,
                       onOpened: (@MainActor (NSRunningApplication) -> Void)? = nil) async -> PiToolResult {
        guard let key = args["app"] as? String, let app = App(rawValue: key) else {
            return .init(text: "请指定要打开的 macOS 原生应用。", ok: false)
        }
        do {
            let launched = try await open(app, valid: valid)
            onOpened?(launched)
            let name = launched.localizedName ?? key
            return .init(text: "已打开「\(name)」。",
                         replyCard: .action(.init(title: name, detail: "已打开", symbol: "macwindow")))
        } catch { return failure(error) }
    }

    static func maps(_ args: [String: Any], valid: () -> Bool,
                     onOpened: (@MainActor (NSRunningApplication) -> Void)? = nil) async -> PiToolResult {
        do {
            let url = try mapURL(args)
            let launched = try await open(.maps, url: url, valid: valid)
            onOpened?(launched)
            let directions = url.path == "/directions"
            let title = string(args[directions ? "destination" : "query"]) ?? "Apple 地图"
            return .init(text: directions ? "已在 Apple 地图中打开路线。" : "已在 Apple 地图中打开地点搜索。",
                         replyCard: .action(.init(title: title, detail: directions ? "Apple 地图 · 路线" : "Apple 地图",
                                                 symbol: "map", destination: url)))
        } catch { return failure(error) }
    }

    static func mapURL(_ args: [String: Any]) throws -> URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "maps.apple.com"
        switch args["action"] as? String {
        case "search":
            guard let query = string(args["query"]) else { throw Failure("请提供地点或搜索词。") }
            components.path = "/search"
            components.queryItems = [.init(name: "query", value: query)]
        case "directions":
            guard let destination = string(args["destination"]) else { throw Failure("请提供路线的目的地。") }
            var items = [URLQueryItem(name: "destination", value: destination)]
            if let value = args["source"] {
                guard let source = string(value) else { throw Failure("请提供有效的路线起点。") }
                items.append(.init(name: "source", value: source))
            }
            if let mode = args["mode"] as? String {
                guard ["driving", "walking", "transit", "cycling"].contains(mode) else {
                    throw Failure("请选择驾车、步行、公交或自行车。")
                }
                items.append(.init(name: "mode", value: mode))
            }
            components.path = "/directions"
            components.queryItems = items
        default:
            throw Failure("请选择搜索地点或查看路线。")
        }
        guard let url = components.url else { throw Failure("无法构建 Apple 地图地址。") }
        return url
    }

    private static func string(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty, text.count <= 300 else { return nil }
        return text
    }

    private static func open(_ app: App, url: URL? = nil, valid: () -> Bool) async throws -> NSRunningApplication {
        let workspace = NSWorkspace.shared
        guard valid(), !Task.isCancelled else { throw CancellationError() }
        guard let target = workspace.urlForApplication(withBundleIdentifier: app.bundleID),
              Bundle(url: target)?.bundleIdentifier == app.bundleID else {
            throw Failure("本机找不到对应的 macOS 应用。")
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        let running: NSRunningApplication
        if let url {
            running = try await workspace.open([url], withApplicationAt: target, configuration: configuration)
        } else {
            running = try await workspace.openApplication(at: target, configuration: configuration)
        }
        guard running.bundleIdentifier == app.bundleID else { throw Failure("macOS 未返回指定应用。") }
        return running
    }

    private static func failure(_ error: Error) -> PiToolResult {
        .init(text: error is CancellationError ? "本次请求已结束。" : error.localizedDescription, ok: false)
    }

    private struct Failure: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }
}
