import AppKit
import SwiftUI
import WebKit
import PiKit

/// The Clawd renderer shared by Bot figures in the main interface. Appearance
/// is profile metadata; this view never owns a coworker or creates activity.
struct BotAvatarView: NSViewRepresentable {
    var shape = "none", state = "idle"
    var paused = false
    var ambient = false
    var hovered = false
    var attention: CGPoint?
    var pointer: CGPoint?
    var framing = "stage"
    var tracksNativePointer = true
    @Environment(\.plaudeReduceMotion) private var reduced
    @Environment(\.accessibilityReduceMotion) private var systemReduced
    @Environment(\.botCharacterPressed) private var pressed
    @Environment(\.isEnabled) private var enabled
    func makeNSView(context: Context) -> BotAvatarSurface { BotAvatarSurface(tracksNativePointer: tracksNativePointer) }
    func updateNSView(_ view: BotAvatarSurface, context: Context) {
        view.update(shape: shape, state: state, reduced: reduced || systemReduced, paused: paused, ambient: ambient, hovered: hovered && enabled, pressed: pressed && enabled,
                    attention: enabled ? attention : nil, pointer: enabled ? pointer : nil, framing: framing, interactionEnabled: enabled && !paused)
    }
    static func dismantleNSView(_ view: BotAvatarSurface, coordinator: ()) { view.stop() }
}

struct BotGroupAvatarView: NSViewRepresentable {
    var members: [BotCoworker]
    var working = false, expanded = false
    var maxMembers = 4
    @Environment(\.plaudeReduceMotion) private var reduced
    @Environment(\.accessibilityReduceMotion) private var systemReduced
    @Environment(\.botCharacterPressed) private var pressed
    func makeNSView(context: Context) -> BotAvatarSurface { BotAvatarSurface(tracksNativePointer: false) }
    func updateNSView(_ view: BotAvatarSurface, context: Context) {
        view.updateGroup(members: members, working: working, expanded: expanded, maxMembers: maxMembers,
                         reduced: reduced || systemReduced, pressed: pressed)
    }
    static func dismantleNSView(_ view: BotAvatarSurface, coordinator: ()) { view.stop() }
}

@MainActor final class BotAvatarSurface: NSView, WKNavigationDelegate {
    // All documents are local, deny network and carry no account state. Share
    // their ephemeral store across Bot figures in the main interface.
    private static let dataStore = WKWebsiteDataStore.nonPersistent()
    private let web: WKWebView
    private let tracksNativePointer: Bool
    private var ready = false
    private var document = 0
    private var projecting = false
    private var payload: [String: Any] = [:]
    private var encoded = Data()
    private var tracking: NSTrackingArea?
    private var stopped = false
    private var attention: CGPoint?
    private var projectedPointer: CGPoint?
    private var trackedPointer: CGPoint?
    private var interactionEnabled = true
    private var surfaceHidden = true
    private var geometryObservers: [NSObjectProtocol] = []
    private var geometryAncestors: [ObjectIdentifier] = []
    init(frame: NSRect = .zero, tracksNativePointer: Bool = true) {
        self.tracksNativePointer = tracksNativePointer
        let config = WKWebViewConfiguration()
        config.websiteDataStore = Self.dataStore
        BotAvatarAssets.install(on: config)
        web = BotAvatarWebView(frame: .zero, configuration: config)
        super.init(frame: frame)
        web.setValue(false, forKey: "drawsBackground")
        web.navigationDelegate = self; web.autoresizingMask = [.width, .height]
        addSubview(web)
        NotificationCenter.default.addObserver(self, selector: #selector(visibilityChanged), name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        let root = PlaudeEdition.resourceRoot
        let candidates = [Bundle.main.resourceURL?.appendingPathComponent("ChatSurface/bot-character.js"), root.appendingPathComponent(".build/ChatSurface/bot-character.js")].compactMap { $0 }
        guard let file = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }), let script = try? String(contentsOf: file, encoding: .utf8) else { return }
        let nonce = UUID().uuidString
        let html = """
        <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1"><meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'nonce-\(nonce)'; style-src 'unsafe-inline'; connect-src 'none'; img-src plaude-chat:; object-src 'none'; frame-src 'none'; base-uri 'none'"><style>html,body,#actor{width:100%;height:100%;margin:0;overflow:hidden;background:transparent}#actor>svg{width:100%;height:100%;overflow:visible;display:block}body{pointer-events:none}</style></head><body><div id="actor"></div><script nonce="\(nonce)">\(script)
        window.plaudeBotUpdate=options=>{
          const point=options.pointer;
          if(window.plaudeBot){
            window.plaudeBot.visible=!options.surfaceHidden;
            if(point)window.plaudeBot.setPointer(point.x,point.y,point.active);
            window.plaudeBot.update(options);
            return;
          }
          const Actor=options.group?PlaudeBot.BotGroupCharacter:PlaudeBot.BotCharacter;
          const actor=new Actor(document.getElementById('actor'),{...options,enter:options.state==='spawning'});
          window.plaudeBot=actor;
          if(point)actor.setPointer(point.x,point.y,point.active);
          actor.visible=!options.surfaceHidden;actor.paint(performance.now());actor.sync();
        };
        </script></body></html>
        """
        web.loadHTMLString(html, baseURL: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layout() { super.layout(); web.frame = bounds; observeGeometry(); visibilityChanged() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); observeGeometry(); visibilityChanged() }
    override func viewDidMoveToSuperview() { super.viewDidMoveToSuperview(); observeGeometry(); visibilityChanged() }
    override func viewDidHide() { super.viewDidHide(); visibilityChanged() }
    override func viewDidUnhide() { super.viewDidUnhide(); visibilityChanged() }
    private func observeGeometry() {
        var ancestors: [NSView] = [], node = superview
        while let view = node { ancestors.append(view); node = view.superview }
        let identities = ancestors.map(ObjectIdentifier.init)
        guard identities != geometryAncestors else { return }
        geometryObservers.forEach(NotificationCenter.default.removeObserver); geometryObservers = []; geometryAncestors = identities
        // A retained panel can reveal its clipped children without laying out
        // the avatar again. Track the actual ancestor geometry, not a timer or
        // the first (zero-width) mounting frame, to resume the same character.
        for view in ancestors {
            view.postsFrameChangedNotifications = true; view.postsBoundsChangedNotifications = true
            for name in [NSView.frameDidChangeNotification, NSView.boundsDidChangeNotification] {
                geometryObservers.append(NotificationCenter.default.addObserver(forName: name, object: view, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.visibilityChanged() }
                })
            }
        }
    }
    @objc private func visibilityChanged() {
        let hidden = isHiddenOrHasHiddenAncestor || window?.isVisible != true || window?.isMiniaturized == true || window?.occlusionState.contains(.visible) != true || visibleRect.isEmpty
        guard hidden != surfaceHidden else { return }; surfaceHidden = hidden
        if hidden {
            payload["hovered"] = false; payload["pressed"] = false
            trackedPointer = nil; projectedPointer = nil
        }
        flush()
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard tracksNativePointer else { return }
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area); tracking = area
    }
    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseMoved(with event: NSEvent) {
        guard tracksNativePointer, interactionEnabled, !surfaceHidden, !stopped else { return }
        let p = convert(event.locationInWindow, from: nil)
        let next = Self.normalized(CGPoint(x: (p.x - bounds.midX) / max(1, bounds.width / 2),
                                           y: -(p.y - bounds.midY) / max(1, bounds.height / 2)))
        guard trackedPointer != next else { return }
        trackedPointer = next
        flush()
    }
    override func mouseExited(with event: NSEvent) {
        guard trackedPointer != nil else { return }
        trackedPointer = nil
        flush()
    }
    private static func normalized(_ point: CGPoint) -> CGPoint? {
        guard point.x.isFinite, point.y.isFinite else { return nil }
        return CGPoint(x: min(1, max(-1, point.x)), y: min(1, max(-1, point.y)))
    }
    func update(shape: String, state: String, reduced: Bool, paused: Bool = false, ambient: Bool = false, hovered: Bool = false,
                pressed: Bool = false, attention: CGPoint? = nil, pointer: CGPoint? = nil, framing: String = "stage", interactionEnabled: Bool = true) {
        self.interactionEnabled = interactionEnabled
        self.attention = attention.flatMap(Self.normalized).flatMap { hypot($0.x, $0.y) > 0.01 ? $0 : nil }
        projectedPointer = pointer.flatMap(Self.normalized)
        if !interactionEnabled { trackedPointer = nil }
        payload = ["shape": shape, "state": state, "reduced": reduced, "paused": paused, "ambient": ambient,
                   "hovered": hovered, "pressed": pressed, "framing": framing]
        flush()
    }
    func updateGroup(members: [BotCoworker], working: Bool, expanded: Bool, maxMembers: Int, reduced: Bool, pressed: Bool = false) {
        payload = ["group": true, "members": members.map { ["id": $0.id, "avatarShape": $0.avatarShape] },
                   "state": working ? "working" : "idle", "expanded": expanded, "maxMembers": maxMembers,
                   "reduced": reduced, "pressed": pressed]
        flush()
    }
    private func flush() {
        guard ready, !stopped, !projecting, !payload.isEmpty else { return }
        var snapshot = payload
        snapshot["surfaceHidden"] = surfaceHidden
        snapshot["paused"] = surfaceHidden || (payload["paused"] as? Bool == true)
        let point = surfaceHidden || !interactionEnabled ? nil : projectedPointer ?? trackedPointer ?? attention
        snapshot["pointer"] = ["x": point?.x ?? 0, "y": point?.y ?? 0, "active": point != nil]
        if surfaceHidden { snapshot["hovered"] = false; snapshot["pressed"] = false }
        guard let data = try? JSONSerialization.data(withJSONObject: snapshot, options: .sortedKeys), data != encoded else { return }
        encoded = data; projecting = true
        let owner = document
        // A busy web process only needs the latest pointer and activity. Keep
        // one projection in flight and merge events at the same ownership edge.
        web.evaluateJavaScript("window.plaudeBotUpdate?.(" + String(decoding: data, as: UTF8.self) + ")") { [weak self] _, _ in
            guard let self, self.document == owner else { return }
            self.projecting = false
            self.flush()
        }
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        document += 1; ready = true; projecting = false; encoded = Data()
        flush()
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        document += 1; ready = false; projecting = false; encoded = Data()
        web.reload()
    }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.request.url?.absoluteString == "about:blank" ? .allow : .cancel)
    }
    func stop() {
        guard !stopped else { return }; stopped = true
        geometryObservers.forEach(NotificationCenter.default.removeObserver); geometryObservers = []; geometryAncestors = []
        NotificationCenter.default.removeObserver(self)
        web.evaluateJavaScript("window.plaudeBot?.destroy()", completionHandler: nil)
        web.navigationDelegate = nil; web.stopLoading()
    }
}

private final class BotAvatarWebView: WKWebView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var acceptsFirstResponder: Bool { false }
}
