import SwiftUI
import WebKit
import QuartzCore
import PiKit

/// Window-local geometry for an actual user turn. No part of the request or
/// the transcript waits for the presentation, and nothing here is persisted.
@MainActor final class ConversationSendMotion {
    private final class Send {
        let id: String
        let profile: String
        let mode: WorkspaceMode
        let created = ProcessInfo.processInfo.systemUptime
        let source: CGRect?
        weak var window: NSWindow?
        weak var web: WKWebView?

        init(id: String, profile: String, mode: WorkspaceMode, source: CGRect?, window: NSWindow?) {
            self.id = id; self.profile = profile; self.mode = mode; self.source = source; self.window = window
        }
    }

    private final class Flight {
        let id: String
        weak var view: ConversationWelcomeFlightView?
        weak var source: ConversationMotionAnchorView?
        var destination: CGRect?
        var revision = 0
        var releasing = false
        var deadline: Task<Void, Never>?

        init(id: String, view: ConversationWelcomeFlightView, source: ConversationMotionAnchorView) {
            self.id = id; self.view = view; self.source = source
        }
    }

    private let anchors = NSHashTable<ConversationMotionAnchorView>.weakObjects()
    private let overlays = NSHashTable<ConversationWelcomeFlightView>.weakObjects()
    private var send: Send?
    private var flight: Flight?

    func add(_ anchor: ConversationMotionAnchorView) { anchors.add(anchor) }
    func add(_ overlay: ConversationWelcomeFlightView) { overlays.add(overlay) }

    func admitted(_ id: String, profile: String, mode: WorkspaceMode, fromHome: Bool) {
        cancelWelcome()
        guard mode == .chat || mode == .code || mode == .duet else { send = nil; return }

        let markers = anchors.allObjects.filter { $0.mode == mode && $0.usable }
        let windows = markers.compactMap(\.window)
        let front = windows.first(where: \.isKeyWindow) ?? (windows.allSatisfy { $0 === windows.first } ? windows.first : nil)
        let composer = markers.first { $0.kind == .composer && $0.window === front }
        send = Send(id: id, profile: profile, mode: mode, source: composer?.windowRect, window: front)

        guard fromHome, let front,
              let source = markers.first(where: { $0.kind == .welcome && $0.window === front && !$0.reduced }),
              let overlay = overlays.allObjects.first(where: { $0.window === front }),
              overlay.show(at: source.windowRect) else { return }
        source.hideArtwork(true)
        let next = Flight(id: id, view: overlay, source: source)
        flight = next
        setDeadline(for: next, duration: .milliseconds(360))
    }

    func projection(profile: String, mode: WorkspaceMode, items: [TranscriptItem], view: WKWebView,
                    focused: Bool, reduced: Bool) -> [String: Any]? {
        guard focused, let send, send.profile == profile, send.mode == mode,
              let window = view.window, send.window == nil || send.window === window,
              send.web == nil || send.web === view else { return nil }
        guard ProcessInfo.processInfo.systemUptime - send.created < 1.2 else { return nil }
        guard items.contains(where: { $0.id == send.id && $0.kind == .user }), !reduced else {
            cancelWelcome(); return nil
        }
        send.web = view
        var result: [String: Any] = ["id": send.id, "welcome": flight?.id == send.id]
        if let source = send.source, !view.bounds.isEmpty {
            let rect = view.convert(source, from: nil)
            result["source"] = ["x": rect.minX - view.bounds.minX,
                                "y": view.isFlipped ? rect.minY - view.bounds.minY : view.bounds.maxY - rect.maxY,
                                "width": rect.width, "height": rect.height,
                                "viewportWidth": view.bounds.width, "viewportHeight": view.bounds.height]
        }
        return result
    }

    func target(id: String, body: [String: Any], web: WKWebView) {
        guard let flight, flight.id == id, let send, send.id == id, send.web === web,
              !flight.releasing, let view = flight.view, let window = web.window, view.window === window else { return }
        if body["finished"] as? Bool == true { cancelWelcome(); return }
        guard !web.isHiddenOrHasHiddenAncestor, !web.visibleRect.isEmpty,
              let target = Self.windowTarget(body, in: web) else { return }
        if let last = flight.destination, abs(last.midX - target.midX) < 1, abs(last.midY - target.midY) < 1,
           abs(last.width - target.width) < 1 { return }
        if flight.revision == 0 { setDeadline(for: flight, duration: .milliseconds(450)) }
        flight.destination = target
        flight.revision += 1
        let revision = flight.revision
        view.fly(to: target, retargeting: revision > 1) { [weak self, weak flight] in
            guard let self, let flight, self.flight === flight, revision == flight.revision else { return }
            self.releaseAfterPaint(flight)
        }
    }

    private func releaseAfterPaint(_ arrived: Flight) {
        guard let web = send?.web else { cancelWelcome(); return }
        arrived.releasing = true
        setDeadline(for: arrived, duration: .milliseconds(100))
        Task { @MainActor [weak self, weak arrived, weak web] in
            guard let arrived, let web else { return }
            // Keep the native mark at the very same location until WebKit
            // has had a chance to paint the released original status mark.
            _ = try? await web.callAsyncJavaScript("""
                window.plaudeFinishWelcomeSpark?.(id);
                await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
                """, arguments: ["id": arrived.id], in: nil, contentWorld: .page)
            guard let self, self.flight === arrived else { return }
            self.removeWelcome(fade: false, notify: false)
        }
    }

    private func setDeadline(for flight: Flight, duration: Duration) {
        flight.deadline?.cancel()
        flight.deadline = Task { @MainActor [weak self, weak flight] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled, let self, let flight, self.flight === flight else { return }
            self.cancelWelcome(fade: flight.destination == nil)
        }
    }

    func cancelWelcome(fade: Bool = false) { removeWelcome(fade: fade, notify: true) }

    private func removeWelcome(fade: Bool, notify: Bool) {
        guard let prior = flight else { return }
        flight = nil
        prior.deadline?.cancel()
        // Only ask the owned transcript to release its own presentation ID.
        if notify, let web = send?.web {
            let id = prior.id
            Task { @MainActor [weak web] in
                _ = try? await web?.callAsyncJavaScript("window.plaudeFinishWelcomeSpark?.(id)", arguments: ["id": id], in: nil, contentWorld: .page)
            }
        }
        prior.view?.hide(fade: fade)
        prior.source?.hideArtwork(false)
    }

    func invalidate() {
        cancelWelcome()
        send = nil
    }

    private static func windowTarget(_ body: [String: Any], in view: WKWebView) -> CGRect? {
        func number(_ key: String) -> CGFloat? {
            guard let value = body[key] as? NSNumber, value.doubleValue.isFinite else { return nil }
            return CGFloat(value.doubleValue)
        }
        guard let x = number("x"), let y = number("y"), let width = number("width"), let height = number("height"),
              let viewportWidth = number("viewportWidth"), let viewportHeight = number("viewportHeight"),
              viewportWidth > 0, viewportHeight > 0, (8...80).contains(width), (8...80).contains(height),
              x >= 0, y >= 0, x + width <= viewportWidth + 1, y + height <= viewportHeight + 1 else { return nil }
        let box = view.bounds
        let sx = box.width / viewportWidth, sy = box.height / viewportHeight
        guard (0.5...2).contains(sx), (0.5...2).contains(sy) else { return nil }
        let local = CGRect(x: box.minX + sx * x, y: view.isFlipped ? box.minY + sy * y : box.maxY - sy * (y + height),
                           width: sx * width, height: sy * height)
        return view.convert(local, to: nil)
    }
}

struct ConversationMotionAnchor: NSViewRepresentable {
    let motion: ConversationSendMotion
    let mode: WorkspaceMode
    let kind: ConversationMotionAnchorView.Kind
    @Environment(\.plaudeReduceMotion) private var reduced

    func makeNSView(context: Context) -> ConversationMotionAnchorView {
        let view = ConversationMotionAnchorView()
        view.setAccessibilityElement(false)
        motion.add(view)
        return view
    }
    func updateNSView(_ view: ConversationMotionAnchorView, context: Context) {
        view.mode = mode; view.kind = kind; view.reduced = reduced
        if kind == .welcome { view.installArtwork() }
    }
}

final class ConversationMotionAnchorView: NSView {
    enum Kind { case welcome, composer }
    var mode = WorkspaceMode.chat
    var kind = Kind.welcome
    var reduced = false
    private var artwork: NSImageView?
    var usable: Bool { window?.isVisible == true && !isHiddenOrHasHiddenAncestor && !visibleRect.isEmpty && !bounds.isEmpty }
    var windowRect: CGRect { convert(bounds, to: nil) }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func installArtwork() {
        guard artwork == nil, let image = OfficialSparkCache.idle else { return }
        let view = NSImageView(frame: bounds)
        view.image = image
        view.imageScaling = .scaleProportionallyUpOrDown
        view.autoresizingMask = [.width, .height]
        view.setAccessibilityElement(false)
        addSubview(view)
        artwork = view
    }

    func hideArtwork(_ hidden: Bool) { artwork?.isHidden = hidden }
}

struct ConversationWelcomeMotionLayer: NSViewRepresentable {
    let motion: ConversationSendMotion
    func makeNSView(context: Context) -> ConversationWelcomeFlightView {
        let view = ConversationWelcomeFlightView()
        motion.add(view)
        return view
    }
    func updateNSView(_ view: ConversationWelcomeFlightView, context: Context) {}
}

struct ConversationWelcomePresentation: ViewModifier {
    @EnvironmentObject private var store: AppStore
    let reduced: Bool

    func body(content: Content) -> some View {
        content.overlay {
            ConversationWelcomeMotionLayer(motion: store.conversationSendMotion)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
        .onChange(of: store.mode) { _, _ in store.conversationSendMotion.invalidate() }
        .onChange(of: store.profile) { _, _ in store.conversationSendMotion.invalidate() }
        .onChange(of: store.page) { _, page in if page != .conversation { store.conversationSendMotion.invalidate() } }
        .onChange(of: reduced) { _, value in if value { store.conversationSendMotion.cancelWelcome() } }
        .onChange(of: obscured) { _, hidden in if hidden { store.conversationSendMotion.cancelWelcome() } }
    }

    private var obscured: Bool {
        store.isCancelling || store.previewFile != nil || store.showSettings || store.showSearch || store.attachmentPreview != nil
    }
}

/// The same official welcome artwork spans the AppKit/WebKit boundary. Only
/// this noninteractive layer moves; no native editor or Web row is mirrored.
final class ConversationWelcomeFlightView: NSView {
    let flyingMark = CALayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(false)
        wantsLayer = true
        flyingMark.contentsGravity = .resizeAspect
        flyingMark.opacity = 0
        layer?.addSublayer(flyingMark)
    }
    required init?(coder: NSCoder) { return nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(at source: CGRect) -> Bool {
        guard !source.isEmpty, let image = OfficialSparkCache.idle else { return false }
        let scale = max(1, window?.backingScaleFactor ?? 2)
        var raster = CGRect(x: 0, y: 0, width: 48 * scale, height: 48 * scale)
        guard let bitmap = image.cgImage(forProposedRect: &raster, context: nil, hints: nil) else { return false }
        flyingMark.removeAllAnimations()
        withoutImplicitAnimation {
            flyingMark.contents = bitmap
            flyingMark.contentsScale = scale
            flyingMark.frame = convert(source, from: nil)
            flyingMark.opacity = 1
        }
        return true
    }

    func fly(to destination: CGRect, retargeting: Bool, completion: @escaping () -> Void) {
        let target = convert(destination, from: nil)
        let visible = flyingMark.presentation() ?? flyingMark
        let start = visible.position, size = visible.bounds.size
        let end = CGPoint(x: target.midX, y: target.midY)
        let path = CGMutablePath(); path.move(to: start)
        let travel = hypot(end.x - start.x, end.y - start.y)
        let bend = retargeting ? 0 : min(16, travel * 0.055)
        path.addQuadCurve(to: end, control: CGPoint(x: (start.x + end.x) / 2 + bend, y: (start.y + end.y) / 2))
        let position = CAKeyframeAnimation(keyPath: "position"); position.path = path
        let bounds = CABasicAnimation(keyPath: "bounds.size")
        bounds.fromValue = NSValue(size: size); bounds.toValue = NSValue(size: target.size)
        let group = CAAnimationGroup(); group.animations = [position, bounds]
        group.duration = retargeting ? 0.18 : min(0.36, 0.24 + travel / 2200)
        group.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.8, 0.25, 1)
        CATransaction.begin(); CATransaction.setCompletionBlock(completion)
        withoutImplicitAnimation { flyingMark.frame = target }
        flyingMark.add(group, forKey: "welcomeFlight")
        CATransaction.commit()
    }

    func hide(fade: Bool) {
        let visible = flyingMark.presentation()
        let frame = visible?.frame ?? flyingMark.frame, opacity = visible?.opacity ?? flyingMark.opacity
        flyingMark.removeAllAnimations()
        withoutImplicitAnimation { flyingMark.frame = frame; flyingMark.opacity = 0 }
        if fade && opacity > 0 {
            let dissolve = CABasicAnimation(keyPath: "opacity")
            dissolve.fromValue = opacity; dissolve.toValue = 0; dissolve.duration = 0.12
            flyingMark.add(dissolve, forKey: "welcomeDissolve")
        }
    }

    private func withoutImplicitAnimation(_ update: () -> Void) {
        CATransaction.begin(); CATransaction.setDisableActions(true); update(); CATransaction.commit()
    }
}
