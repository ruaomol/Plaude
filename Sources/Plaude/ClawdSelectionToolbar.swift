import AppKit
import SwiftUI
import Combine

private final class ClawdSelectionPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Critically-damped native-window spring tailored for a compact floating
/// selection pill: quick initial response, zero overshoot wobble, velocity-
/// preserving retargeting on interrupted exits or nearby reselections.
private struct SelectionToolbarSpring {
    struct Sample {
        let position: SIMD4<Double>
        let velocity: SIMD4<Double>
        var frame: CGRect {
            CGRect(x: position.x - position.z * 0.5, y: position.y - position.w, width: max(1, position.z), height: max(1, position.w))
        }
    }
    private let origin: SIMD4<Double>
    private let initialVelocity: SIMD4<Double>
    private let target: SIMD4<Double>
    private let began: Double
    init(frame: CGRect, target: CGRect, velocity: SIMD4<Double> = .zero, at time: Double) {
        origin = Self.coords(frame)
        self.target = Self.coords(target)
        initialVelocity = velocity
        began = time
    }
    private static func coords(_ frame: CGRect) -> SIMD4<Double> {
        SIMD4(Double(frame.midX), Double(frame.maxY), Double(frame.width), Double(frame.height))
    }
    func sample(at time: Double) -> Sample {
        let t = max(0, time - began)
        let w = 28.0, zeta = 0.96
        let decay = w * zeta
        let omega = w * sqrt(1 - zeta * zeta)
        let a = origin - target
        let b = (initialVelocity + a * decay) / omega
        let env = exp(-decay * t)
        let c = cos(omega * t), s = sin(omega * t)
        let disp = (a * c + b * s) * env
        let vel = ((b * omega - a * decay) * c - (a * omega + b * decay) * s) * env
        return Sample(position: target + disp, velocity: vel)
    }
    func settled(at time: Double) -> Bool {
        let cur = sample(at: time)
        return time - began >= 0.45 || (0..<4).allSatisfy { abs(cur.position[$0] - target[$0]) < 0.08 && abs(cur.velocity[$0]) < 1.0 }
    }
}

/// Presentation only: the Orb host and AppStore still own selection and actions.
/// Keep one native surface so hover, menu anchors and interrupted exits survive
/// a new selection. Closing releases all input before its short visual exit.
@MainActor final class ClawdSelectionToolbar {
    private final class Presentation: ObservableObject {
        @Published var id: UUID?
        @Published var reduced = false
        @Published var side: ReferenceMenuSide = .bottom
    }
    let window: NSPanel
    private let store: AppStore
    private let preferences: InterfacePreferences
    private let presentation = Presentation()
    private var host: NSHostingView<Actions>!
    private var preferencesChanged: AnyCancellable?
    private var accessibilityChanged: NSObjectProtocol?
    private var screenChanged: NSObjectProtocol?
    private var anchor: [String: Double]?
    private var display: NSScreen?
    private var spring: SelectionToolbarSpring?
    private var target = CGRect.zero
    private var timer: Timer?
    private var closing = false
    private var alphaFrom: CGFloat = 0, alphaTarget: CGFloat = 1
    private var alphaBegan = 0.0
    private var refreshQueued = false
    var presented: Bool { presentation.id != nil }
    var animating: Bool { timer != nil }
    private var reduced: Bool { InterfaceMotion.reduced(mode: preferences.motion, system: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) }

    init(store: AppStore, preferences: InterfacePreferences, onAction: @escaping (String, UUID) -> Void) {
        self.store = store; self.preferences = preferences
        let panel = ClawdSelectionPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.identifier = NSUserInterfaceItemIdentifier("PlaudeExternalSelectionToolbar")
        panel.title = InterfaceLanguage.text("选文操作")
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.level = .floating
        // Hardware WindowServer shadow avoids per-frame offscreen shadow + blur
        // re-rasterization while keeping crisp macOS elevation around the pill.
        panel.hasShadow = true; panel.hidesOnDeactivate = false; panel.isReleasedWhenClosed = false
        panel.isMovable = false; panel.isMovableByWindowBackground = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window = panel
        host = NSHostingView(rootView: Actions(store: store, preferences: preferences, presentation: presentation, onAction: onAction))
        host.sizingOptions = [.intrinsicContentSize]
        host.safeAreaRegions = []
        host.wantsLayer = true
        panel.contentView = host
        preferencesChanged = preferences.objectWillChange.sink { [weak self] _ in self?.queueRefresh() }
        accessibilityChanged = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.queueRefresh() }
        }
        screenChanged = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.hide(immediate: true) }
        }
    }

    func show(id: UUID, anchor: [String: Double], screen: NSScreen) {
        closeOwnedMenu()
        self.anchor = anchor; display = screen
        presentation.id = id; presentation.reduced = reduced
        window.appearance = preferences.appearance == "system" ? nil : NSAppearance(named: preferences.appearance == "dark" ? .darkAqua : .aqua)
        guard let frame = destination() else { hide(immediate: true); return }
        let wasVisible = window.isVisible
        let far = hypot(window.frame.midX - frame.midX, window.frame.midY - frame.midY) > 180
        closing = false; window.ignoresMouseEvents = false
        // A distant selection belongs at its new text immediately; never sweep
        // a floating window across unrelated content or another display.
        if !wasVisible || far {
            stopAnimation(); target = frame
            let start = reduced ? frame : seed(frame)
            let resized = abs(window.frame.width - start.width) > 0.5 || abs(window.frame.height - start.height) > 0.5
            window.setFrame(start, display: !wasVisible || resized)
            if resized || !wasVisible { window.invalidateShadow() }
            window.alphaValue = reduced ? 1 : 0
        }
        if !wasVisible { window.orderFrontRegardless() }
        fade(to: 1); move(to: frame)
    }

    func hide(immediate: Bool = false) {
        if presentation.id != nil { presentation.id = nil }
        closeOwnedMenu()
        window.ignoresMouseEvents = true
        guard window.isVisible else { return }
        if immediate || reduced { finishHiding(); return }
        guard !closing else { return }
        closing = true; fade(to: 0); move(to: seed(target))
    }

    func contains(_ point: CGPoint) -> Bool {
        guard presented, !window.ignoresMouseEvents else { return false }
        return window.frame.contains(point) || window.childWindows?.contains(where: { $0.isVisible && $0.frame.contains(point) }) == true
    }

    private func queueRefresh() {
        guard !refreshQueued else { return }; refreshQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }; self.refreshQueued = false
            self.presentation.reduced = self.reduced
            guard self.presented else { if self.closing && self.reduced { self.finishHiding() }; return }
            self.window.appearance = self.preferences.appearance == "system" ? nil : NSAppearance(named: self.preferences.appearance == "dark" ? .darkAqua : .aqua)
            if let frame = self.destination() { self.move(to: frame) }
        }
    }

    private func destination() -> CGRect? {
        guard let anchor, let display else { return nil }
        // The actual localized controls determine geometry, including language.
        host.layoutSubtreeIfNeeded()
        let fitting = host.intrinsicContentSize
        guard fitting.width.isFinite, fitting.height.isFinite, fitting.width > 100, fitting.height >= 32 else { return nil }
        let size = CGSize(width: max(1, ceil(fitting.width)), height: max(1, ceil(fitting.height)))
        let area = ClawdOrbGeometry.toQuartz(display.visibleFrame.insetBy(dx: 6, dy: 6))
        guard let rect = ClawdOrbGeometry.toolbar(anchor: anchor, screen: area, size: size) else { return nil }
        presentation.side = rect.minY >= (anchor["y"] ?? 0) + (anchor["height"] ?? 0) ? .bottom : .top
        return ClawdOrbGeometry.fromQuartz(rect)
    }

    private func seed(_ frame: CGRect) -> CGRect {
        frame.offsetBy(dx: 0, dy: presentation.side == .bottom ? 5 : -5)
    }
    private func fade(to alpha: CGFloat) {
        alphaFrom = window.alphaValue; alphaTarget = alpha; alphaBegan = ProcessInfo.processInfo.systemUptime
    }
    private func applyWindowFrame(_ next: CGRect) {
        let current = window.frame
        if abs(current.width - next.width) < 0.25 && abs(current.height - next.height) < 0.25 {
            // Pure translation: move the GPU-composited window without forcing
            // a synchronous SwiftUI redraw on every frame.
            window.setFrameOrigin(next.origin)
        } else {
            window.setFrame(next, display: false)
            window.invalidateShadow()
        }
    }
    private func move(to frame: CGRect) {
        guard !reduced else {
            stopAnimation(); target = frame
            let resized = abs(window.frame.width - frame.width) > 0.25 || abs(window.frame.height - frame.height) > 0.25
            window.setFrame(frame, display: true)
            if resized { window.invalidateShadow() }
            window.alphaValue = alphaTarget
            if closing { finishHiding() }; return
        }
        if timer == nil, frame == window.frame, abs(window.alphaValue - alphaTarget) < 0.001 { target = frame; return }
        let now = ProcessInfo.processInfo.systemUptime, current = spring?.sample(at: now)
        spring = SelectionToolbarSpring(frame: current?.frame ?? window.frame, target: frame, velocity: current?.velocity ?? .zero, at: now)
        target = frame
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1 / 120, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        self.timer = timer; RunLoop.main.add(timer, forMode: .common)
    }
    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        if let spring { applyWindowFrame(spring.sample(at: now).frame) }
        let p = min(1, max(0, (now - alphaBegan) / (closing ? 0.09 : 0.13)))
        let eased = 1 - pow(1 - p, 3)
        window.alphaValue = alphaFrom + (alphaTarget - alphaFrom) * eased
        if p >= 1, spring?.settled(at: now) != false {
            applyWindowFrame(target)
            window.alphaValue = alphaTarget
            stopAnimation()
            if closing { finishHiding() }
        }
    }
    private func finishHiding() {
        stopAnimation(); window.orderOut(nil); window.alphaValue = 0; closing = false
    }
    private func stopAnimation() { timer?.invalidate(); timer = nil; spring = nil }
    private func closeOwnedMenu() {
        if let menu = store.referenceMenu, menu.sourceView?.window === window { menu.closePresentation?() }
    }
    deinit {
        timer?.invalidate()
        if let accessibilityChanged { NSWorkspace.shared.notificationCenter.removeObserver(accessibilityChanged) }
        if let screenChanged { NotificationCenter.default.removeObserver(screenChanged) }
    }

    private struct Actions: View {
        @ObservedObject var store: AppStore
        @ObservedObject var preferences: InterfacePreferences
        @ObservedObject var presentation: Presentation
        let onAction: (String, UUID) -> Void
        @Environment(\.colorSchemeContrast) private var contrast
        @ViewState private var languageOpened = false
        private var language: String { preferences.companionTranslationLanguage == "en" ? "English" : "中文" }
        private var activeSkin: ClawdProviderSkin { .active(mode: store.mode, provider: store.codeProvider) }
        var body: some View {
            let token = presentation.id
            let visible = token != nil
            let shape = RoundedRectangle(cornerRadius: 20, style: .circular)
            HStack(spacing: 3) {
                button("Search", "搜索", method: "search", token: token)
                divider
                HStack(spacing: 0) {
                    button("Globe", "翻译", method: "translate", token: token)
                    ReferenceMenuButton(accessibilityLabel: InterfaceLanguage.text("翻译目标语言"), items: [
                        .init(id: "zh", title: "中文", checked: preferences.companionTranslationLanguage == "zh"),
                        .init(id: "en", title: "English", checked: preferences.companionTranslationLanguage == "en")
                    ], minimumWidth: 144, side: presentation.side, radius: 15, presentation: .sourceWindow, onPresentationChange: { languageOpened = $0 }, onSelect: { value in
                        guard let token, presentation.id == token, ["zh", "en"].contains(value) else { return }
                        preferences.companionTranslationLanguage = value
                    }) {
                        HStack(spacing: 3.5) {
                            Text(language).font(Theme.sans(11.5, weight: .medium))
                            CDSIcon(symbol: "CaretDown", size: 10)
                                .rotationEffect(.degrees(languageOpened ? 180 : 0))
                                .animation(presentation.reduced ? nil : AppMotion.state, value: languageOpened)
                        }
                        .foregroundStyle(languageOpened ? Theme.text : Theme.secondary)
                        .padding(.horizontal, 8)
                        .frame(height: 32)
                        .background(languageOpened ? CallPaper.selected : .clear, in: Capsule())
                        .animation(presentation.reduced ? nil : .easeOut(duration: 0.14), value: languageOpened)
                    }
                    .accessibilityValue(language)
                    .accessibilityIdentifier("selection.external.language")
                }
                button("Chat", "发给小 C", method: "sendToAgent", token: token, accent: true)
            }
            .padding(4)
            .fixedSize()
            .foregroundStyle(Theme.text)
            .background(CallPaper.raised, in: shape)
            .overlay {
                shape.strokeBorder(contrast == .increased ? Theme.secondary : CallPaper.outline,
                                   lineWidth: contrast == .increased ? 1 : 0.8)
                    .allowsHitTesting(false)
            }
            .clipShape(shape)
            .allowsHitTesting(visible).accessibilityHidden(!visible)
            .environmentObject(store).environment(\.plaudeReduceMotion, presentation.reduced)
        }
        private var divider: some View { Rectangle().fill(CallPaper.outline).frame(width: 0.8, height: 14).accessibilityHidden(true) }
        private func button(_ icon: String, _ title: String, method: String, token: UUID?, accent: Bool = false) -> some View {
            Button {
                if let token, presentation.id == token { onAction(method, token) }
            } label: {
                HStack(spacing: 5) {
                    CDSIcon(symbol: icon, size: 15).foregroundStyle(accent ? activeSkin.bubbleAccent : Theme.secondary).accessibilityHidden(true)
                    Text(InterfaceLanguage.text(title))
                        .font(Theme.sans(12.5, weight: accent ? .medium : .regular))
                        .foregroundStyle(Theme.text)
                }
                .padding(.horizontal, accent ? 11 : 9)
                .frame(height: 32)
            }
            .buttonStyle(CallPaperButton(selected: accent))
            .accessibilityIdentifier("selection.external." + method)
        }
    }
}
