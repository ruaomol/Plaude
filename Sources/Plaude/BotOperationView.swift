import SwiftUI
import AppKit
import WebKit
import ImageIO
import CryptoKit
import PiKit

/// A bounded projection of a native execution; never an operation controller.
struct BotOperationActivity: Equatable, Identifiable {
    let id: String
    let kind: String
    let action: String
    let status: String
    let occurredAt: Double
    let app: String

    init?(_ value: JSON, now: Double) {
        id = value["id"].string
        kind = value["kind"].string
        action = value["action"].string
        status = value["status"].string
        app = String(value["app"].string.prefix(160))
        guard !id.isEmpty, id.utf8.count <= 64, id.utf8.allSatisfy({ (45...122).contains($0) }),
              ["browser", "desktop", "background"].contains(kind),
              !action.isEmpty, action.utf8.count <= 32,
              ["pending", "running", "completed", "failed", "cancelled"].contains(status),
              case .number(let at) = value["occurredAt"], at.isFinite, (0..<3_602).contains(now - at) else { return nil }
        occurredAt = at
    }
}

struct BotOperationSnapshot: Equatable {
    var botID = "", sessionID = "", executionID = "", phase = "idle", kind = "", app = "", title = "", frameID = "", mime = ""
    var image: Data? = nil
    var capturedAt: Double = 0
    var aspectRatio: Double = 1.6
    var activity: [BotOperationActivity] = []
    var hasFrame: Bool { phase == "active" && image != nil }
    var active: Bool { hasFrame }
    var isRunning: Bool { phase == "active" || activity.contains { ["pending", "running"].contains($0.status) } }

    static func decode(_ value: JSON, bot: BotCoworker, previous: Self) -> Self? {
        let normalized: (String) -> String = { $0.hasPrefix("local-") ? String($0.dropFirst(6)) : $0 }
        guard value["botID"].string == bot.id, normalized(value["sessionID"].string) == normalized(bot.sessionID) else { return nil }
        let now = Date().timeIntervalSince1970
        var result = Self(botID: bot.id, sessionID: bot.sessionID)
        var activityIDs = Set<String>()
        result.activity = value["activity"].array.prefix(12).compactMap {
            guard let item = BotOperationActivity($0, now: now), activityIDs.insert(item.id).inserted else { return nil }
            return item
        }
        let phase = value["phase"].string
        result.phase = ["idle", "active", "unavailable"].contains(phase) ? phase : "idle"
        let frame = value["frameID"].string
        guard result.phase == "active", !frame.isEmpty else { return result }
        guard frame.utf8.count == 64, frame.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              ["browser", "desktop"].contains(value["kind"].string),
              case .number(let captured) = value["capturedAt"], captured.isFinite, (0..<16).contains(now - captured) else { return nil }
        let raw = value["image"].string
        let data: Data?
        if raw.isEmpty { data = previous.botID == bot.id && previous.sessionID == bot.sessionID && previous.frameID == frame ? previous.image : nil }
        else { data = raw.utf8.count <= 11_185_000 ? Data(base64Encoded: raw) : nil }
        guard let data else { return nil }
        let mime: String
        if raw.isEmpty { mime = previous.mime; result.aspectRatio = previous.aspectRatio }
        else {
        guard data.count <= 8 * 1024 * 1024, SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == frame,
              let image = CGImageSourceCreateWithData(data as CFData, nil), let type = CGImageSourceGetType(image) as String?, ["public.png", "public.jpeg"].contains(type),
              let info = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any], let width = info[kCGImagePropertyPixelWidth] as? Int, let height = info[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 40_000_000 / height else { return nil }
        mime = type == "public.png" ? "image/png" : "image/jpeg"
        result.aspectRatio = Double(width) / Double(height)
        }
        result.executionID = String(value["executionID"].string.prefix(64))
        result.kind = value["kind"].string
        result.app = String(value["app"].string.prefix(160))
        result.title = String(value["title"].string.prefix(200))
        result.frameID = frame; result.mime = mime; result.image = data; result.capturedAt = captured
        return result
    }
}

private final class OperationWebView: WKWebView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var acceptsFirstResponder: Bool { false }
}
private final class OperationMessagePort: NSObject, WKScriptMessageHandler {
    weak var owner: BotOperationPresentation?
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "operationReady", message.frameInfo.isMainFrame, message.frameInfo.request.url?.absoluteString == "about:blank" else { return }
        owner?.documentReady()
    }
}

/// One document is moved between two native slots. Expanding never resets the
/// original Codex component's decoded current/previous frame buffers.
@MainActor final class BotOperationPresentation: NSObject, WKNavigationDelegate {
    let web: WKWebView
    private weak var compact: NSView?, large: NSView?
    private var expanded = false, presented = false, ready = false
    private var payload: [String: Any] = [:]
    private var encoded = Data()
    private var stateKey: [String] = []
    private var frameKey: [String] = [], sentFrameKey: [String] = []
    private var imageSource: String?
    private var dirty = true
    override init() {
        let config = WKWebViewConfiguration(); config.websiteDataStore = .nonPersistent()
        BotAvatarAssets.install(on: config)
        let port = OperationMessagePort(); config.userContentController.add(port, name: "operationReady")
        web = OperationWebView(frame: .zero, configuration: config)
        super.init(); port.owner = self; web.navigationDelegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(slotVisibilityChanged), name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        web.setValue(false, forKey: "drawsBackground"); web.autoresizingMask = [.width, .height]
        let root = PlaudeEdition.resourceRoot
        let candidates = [Bundle.main.resourceURL?.appendingPathComponent("ChatSurface"), root.appendingPathComponent(".build/ChatSurface")].compactMap { $0 }
        guard let folder = candidates.first(where: { FileManager.default.fileExists(atPath: $0.appendingPathComponent("bot-operation.js").path) }),
              let script = try? String(contentsOf: folder.appendingPathComponent("bot-operation.js"), encoding: .utf8),
              let css = try? String(contentsOf: folder.appendingPathComponent("bot-operation.css"), encoding: .utf8) else { return }
        let nonce = UUID().uuidString
        web.loadHTMLString("""
        <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1"><meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'nonce-\(nonce)'; style-src 'unsafe-inline'; img-src data: plaude-chat:; connect-src 'none'; frame-src 'none'; object-src 'none'; base-uri 'none'"><style>\(css)</style></head><body><div id="root"></div><script nonce="\(nonce)">\(script)</script></body></html>
        """, baseURL: nil)
    }
    func attach(_ slot: NSView, expanded: Bool) {
        if expanded { large = slot } else { compact = slot }; place()
    }
    func detach(_ slot: NSView) {
        if compact === slot { compact = nil }; if large === slot { large = nil }; place()
    }
    private func place() {
        let target = expanded ? large : compact
        if let target, web.superview !== target { web.removeFromSuperview(); target.addSubview(web); web.frame = target.bounds }
        if target == nil { web.removeFromSuperview() }
        let paused = !presented || (target?.window.map { !$0.isVisible || $0.isMiniaturized || !$0.occlusionState.contains(.visible) } ?? true)
        if (payload["paused"] as? Bool) != paused { payload["paused"] = paused; dirty = true }; flush()
    }
    @objc func slotVisibilityChanged() { place() }
    func update(snapshot: BotOperationSnapshot, bot: BotCoworker, expanded: Bool, presented: Bool, reduced: Bool, dark: Bool, locale: String) {
        self.expanded = expanded
        self.presented = presented
        let image = snapshot.hasFrame && snapshot.botID == bot.id && snapshot.sessionID == bot.sessionID ? snapshot.image : nil
        let frame = image == nil ? "" : snapshot.frameID
        let key = [bot.id, bot.sessionID, snapshot.executionID, bot.avatarShape, snapshot.phase, snapshot.kind, frame, String(snapshot.isRunning), String(expanded), String(reduced), String(dark), locale]
        guard key != stateKey else { place(); return }; stateKey = key; dirty = true
        payload = ["botID": bot.id, "sessionID": bot.sessionID, "executionID": snapshot.executionID, "shape": bot.avatarShape, "phase": snapshot.phase,
                   "kind": snapshot.kind, "frameID": frame, "isRunning": snapshot.isRunning, "expanded": expanded, "reduced": reduced, "dark": dark, "locale": locale]
        let nextFrame = frame.isEmpty ? [] : [bot.id, bot.sessionID, snapshot.executionID, frame]
        if nextFrame != frameKey {
            frameKey = nextFrame
            imageSource = image.map { "data:" + snapshot.mime + ";base64," + $0.base64EncodedString() }
        }
        place()
    }
    func documentReady() { ready = true; encoded = Data(); sentFrameKey = []; dirty = true; flush() }
    private func flush() {
        guard ready, dirty, payload["botID"] != nil else { return }
        var update = payload
        if frameKey != sentFrameKey { update["imageSrc"] = imageSource }
        guard let data = try? JSONSerialization.data(withJSONObject: update, options: [.sortedKeys]) else { return }
        dirty = false
        guard data != encoded else { return }
        encoded = data
        sentFrameKey = frameKey
        web.evaluateJavaScript("window.plaudeBotOperationUpdate?.(" + String(decoding: data, as: UTF8.self) + ")", completionHandler: nil)
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { ready = false; encoded = Data(); web.reload() }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.targetFrame?.isMainFrame == true && action.request.url?.absoluteString == "about:blank" ? .allow : .cancel)
    }
}

private final class OperationSlot: NSView {
    weak var presentation: BotOperationPresentation?
    override func layout() { super.layout(); subviews.first?.frame = bounds }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); presentation?.slotVisibilityChanged() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
private struct BotOperationSurface: NSViewRepresentable {
    let presentation: BotOperationPresentation
    var expanded: Bool
    func makeNSView(context: Context) -> NSView {
        let slot = OperationSlot()
        slot.clipsToBounds = true
        slot.presentation = presentation
        presentation.attach(slot, expanded: expanded)
        return slot
    }
    func updateNSView(_ nsView: NSView, context: Context) { presentation.attach(nsView, expanded: expanded) }
    static func dismantleNSView(_ nsView: NSView, coordinator: ()) { (nsView as? OperationSlot)?.presentation?.detach(nsView) }
}

private extension BotOperationSnapshot {
    func owned(by bot: BotCoworker) -> Self {
        botID == bot.id && sessionID == bot.sessionID ? self : .init()
    }

    var latestActivity: BotOperationActivity? {
        if isRunning, let inFlight = activity.first(where: { ["pending", "running"].contains($0.status) }) { return inFlight }
        return activity.first
    }

    var sourceLabel: String {
        if hasFrame { return app.isEmpty ? operationKindLabel(kind) : app }
        guard let latestActivity else { return "" }
        return latestActivity.app.isEmpty ? operationKindLabel(latestActivity.kind) : latestActivity.app
    }

    var statusLabel: String {
        if phase == "unavailable" { return InterfaceLanguage.text("画面暂时不可用") }
        if isRunning || hasFrame { return InterfaceLanguage.text("正在处理") }
        return latestActivity?.statusLabel ?? InterfaceLanguage.text("休眠中")
    }
}

private func operationKindLabel(_ kind: String) -> String {
    switch kind {
    case "browser": InterfaceLanguage.text("浏览器")
    case "desktop": InterfaceLanguage.text("桌面应用")
    default: InterfaceLanguage.text("后台操作")
    }
}

private func operationKindIcon(_ kind: String) -> String {
    switch kind {
    case "browser": "Globe"
    case "desktop": "Computer"
    default: "Tool"
    }
}

private extension BotOperationActivity {
    var actionLabel: String {
        let label: String = switch action {
        case "navigate": "访问网页"
        case "interact": kind == "browser" ? "操作网页" : "操作桌面"
        case "read_page": "读取页面"
        case "open_page": "打开标签页"
        case "close_page": "关闭标签页"
        case "handoff": "交还浏览器"
        case "observe_window": "查看窗口"
        case "open_app": "打开应用"
        case "type_text": "输入文字"
        case "scroll": "滚动"
        case "press_key": "发送按键"
        case "desktop_tool": "操作桌面"
        case "run_command": "运行命令"
        case "search_web": "搜索网页"
        case "read_web": "读取网页"
        case "read_files": "读取文件"
        case "write_files": "写入文件"
        case "run_code": "执行代码"
        case "delegate": "交办任务"
        case "manage_task": "管理任务"
        case "schedule": "管理日程"
        case "create_image": "生成图片"
        default: "运行工具"
        }
        return InterfaceLanguage.text(label)
    }

    var statusLabel: String {
        let label: String = switch status {
        case "pending": "等待执行"
        case "running": "正在运行"
        case "completed": "已完成"
        case "failed": "失败"
        default: "已取消"
        }
        return InterfaceLanguage.text(label)
    }
}

struct BotOperationCard: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduced
    @Environment(\.accessibilityReduceMotion) private var systemReduced
    @Environment(\.colorScheme) private var scheme
    @ViewState private var cardWidth: CGFloat = 244
    let bot: BotCoworker
    private var snapshot: BotOperationSnapshot { store.botOperation.owned(by: bot) }
    private var previewHeight: CGFloat { min(200, max(96, cardWidth / CGFloat(snapshot.aspectRatio))) }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("屏幕").font(Theme.sans(12, weight: .medium)).foregroundStyle(Theme.quiet).padding(.horizontal, 12)
            Button { store.botOperationExpanded = true } label: {
                let hasFrame = snapshot.hasFrame
                GeometryReader { geometry in
                    ZStack(alignment: .topLeading) {
                        // Keep the WebKit document attached during preview layout changes.
                        surface
                            .frame(width: hasFrame ? geometry.size.width : 64, height: hasFrame ? previewHeight : 40)
                            .clipShape(RoundedRectangle(cornerRadius: hasFrame ? 0 : 9))
                            .offset(x: hasFrame ? 0 : max(0, geometry.size.width - 78), y: hasFrame ? 0 : 11)
                        description
                            .padding(.horizontal, 12)
                            .frame(width: hasFrame ? geometry.size.width : max(0, geometry.size.width - 78), height: hasFrame ? 32 : 62)
                            .offset(y: hasFrame ? previewHeight : 0)
                    }
                    .onChange(of: geometry.size.width, initial: true) { _, width in cardWidth = width }
                }.frame(height: hasFrame ? previewHeight + 32 : 62)
                    .animation(reduced || systemReduced ? nil : AppMotion.layout, value: hasFrame)
                    .animation(reduced || systemReduced ? nil : AppMotion.layout, value: previewHeight)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 0.5))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }.buttonStyle(ReferenceButtonStyle(radius: 12))
                .accessibilityLabel(InterfaceLanguage.text("展开屏幕"))
                .accessibilityValue(snapshot.statusLabel)
                .accessibilityIdentifier("bot.screen.open")
                .help("展开屏幕")
        }
        .onAppear { project() }
        .onChange(of: store.botOperation) { _, _ in project() }
        .onChange(of: store.botOperationExpanded) { _, _ in project() }
        .onChange(of: store.botInspectorVisible) { _, _ in project() }
        .onChange(of: bot) { _, _ in project() }
        .onChange(of: scheme) { _, _ in project() }
        .onChange(of: reduced || systemReduced) { _, _ in project() }
        .onChange(of: store.interfaceLocale) { _, _ in project() }
    }
    private var surface: some View { BotOperationSurface(presentation: store.botOperationPresentation, expanded: false).accessibilityHidden(true) }
    private var description: some View {
        HStack(spacing: 6) {
            if snapshot.hasFrame { CDSIcon(symbol: operationKindIcon(snapshot.kind), size: 13).foregroundStyle(Theme.quiet) }
            VStack(alignment: .leading, spacing: 3) {
                Text(snapshot.hasFrame ? snapshot.sourceLabel : snapshot.latestActivity?.actionLabel ?? InterfaceLanguage.format("%@的屏幕", bot.name))
                    .font(Theme.sans(12, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
                if !snapshot.hasFrame {
                    Text(snapshot.phase == "unavailable" ? snapshot.statusLabel : snapshot.latestActivity?.statusLabel ?? snapshot.statusLabel)
                        .font(Theme.sans(11)).foregroundStyle(Theme.quiet).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            CDSIcon(symbol: "Expand", size: 11).foregroundStyle(Theme.quiet)
        }
    }
    private func project() {
        store.botOperationPresentation.update(snapshot: snapshot, bot: bot, expanded: store.botOperationExpanded,
            presented: store.botInspectorVisible, reduced: reduced || systemReduced, dark: scheme == .dark, locale: store.interfaceLocale)
    }
}

struct BotOperationExpandedView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduced
    @Environment(\.accessibilityReduceMotion) private var systemReduced
    let bot: BotCoworker
    private var snapshot: BotOperationSnapshot { store.botOperation.owned(by: bot) }
    private var activityLeads: Bool { !snapshot.hasFrame && !snapshot.activity.isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                BotFigure(bot: bot, size: 30)
                VStack(alignment: .leading, spacing: 3) {
                    Text(InterfaceLanguage.format("%@的屏幕", bot.name)).font(Theme.sans(13, weight: .medium)).lineLimit(1)
                    HStack(spacing: 6) {
                        if !snapshot.sourceLabel.isEmpty {
                            Text(snapshot.sourceLabel).lineLimit(1)
                            Circle().fill(Theme.quiet).frame(width: 2, height: 2).accessibilityHidden(true)
                        }
                        Text(snapshot.statusLabel).lineLimit(1)
                    }.font(Theme.sans(11)).foregroundStyle(Theme.quiet)
                }
                Spacer()
                Text("仅查看").font(Theme.sans(11)).foregroundStyle(Theme.quiet)
                IconButton(icon: "X", label: "收起屏幕") { store.botOperationExpanded = false }
                    .keyboardShortcut(.cancelAction).accessibilityIdentifier("bot.screen.close")
            }.padding(.horizontal, 14).frame(height: 52)
            Rectangle().fill(Theme.border).frame(height: 0.5).accessibilityHidden(true)
            VStack(spacing: 0) {
                BotOperationSurface(presentation: store.botOperationPresentation, expanded: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .frame(height: activityLeads ? 164 : nil)
                    .clipped()
                    .accessibilityLabel("操作画面")
                if !snapshot.activity.isEmpty { activity }
            }.animation(reduced || systemReduced ? nil : AppMotion.layout, value: activityLeads)
        }.background(Theme.surface, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.border, lineWidth: 0.5)).clipShape(RoundedRectangle(cornerRadius: 16))
            .padding(18).background(Theme.canvas.opacity(0.92)).onExitCommand { store.botOperationExpanded = false }
    }

    private var activity: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(Theme.border).frame(height: 0.5).accessibilityHidden(true)
            Text("操作记录").font(Theme.sans(11, weight: .medium)).foregroundStyle(Theme.quiet)
                .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 4)
                .accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(snapshot.activity, id: \.id) { entry in
                        HStack(spacing: 8) {
                            CDSIcon(symbol: operationKindIcon(entry.kind), size: 13).frame(width: 18).foregroundStyle(Theme.quiet)
                                .accessibilityLabel(operationKindLabel(entry.kind))
                            Text(entry.actionLabel).font(Theme.sans(12, weight: .medium)).lineLimit(1)
                            if !entry.app.isEmpty {
                                Text(entry.app).foregroundStyle(Theme.quiet).lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            Text(entry.statusLabel).foregroundStyle(entry.status == "failed" ? Theme.clay : Theme.secondary).lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                            Text(Date(timeIntervalSince1970: entry.occurredAt), style: .time)
                                .monospacedDigit().foregroundStyle(Theme.quiet).lineLimit(1).fixedSize(horizontal: true, vertical: false)
                        }
                        .font(Theme.sans(11)).padding(.horizontal, 16).frame(height: 32)
                        .accessibilityElement(children: .combine)
                        if entry.id != snapshot.activity.last?.id {
                            Rectangle().fill(Theme.border.opacity(0.6)).frame(height: 0.5).padding(.horizontal, 16)
                                .accessibilityHidden(true)
                        }
                    }
                }
            }.frame(height: activityLeads ? nil : min(CGFloat(snapshot.activity.count) * 32.5, 130))
                .environment(\.locale, Locale(identifier: store.interfaceLocale))
                .accessibilityIdentifier("bot.screen.activity")
            Color.clear.frame(height: 5).accessibilityHidden(true)
        }.background(Theme.surface)
    }
}
