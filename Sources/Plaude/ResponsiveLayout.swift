import SwiftUI
import AppKit

struct SidebarResizeHandle: NSViewRepresentable {
    @Binding var width: Double
    let maximum: Double
    let expanded: Bool
    var interactive = true
    let onResize: (Double?) -> Void
    let onVisibilityChange: (Bool) -> Void
    let onToggle: () -> Void
    @Environment(\.plaudeReduceMotion) private var reduced
    @Environment(\.locale) private var locale
    func makeNSView(context: Context) -> InputView { InputView() }
    func updateNSView(_ view: InputView, context: Context) {
        view.savedWidth = width; view.maximum = maximum; view.expanded = expanded; view.reduced = reduced; view.interactive = interactive
        view.onResize = onResize; view.onVisibilityChange = onVisibilityChange; view.onToggle = onToggle
        view.onCommit = { width = $0 }
        view.setAccessibilityElement(interactive); view.setAccessibilityHidden(!interactive)
        if !interactive && view.window?.firstResponder === view { view.window?.makeFirstResponder(nil) }
        view.setAccessibilityLabel(InterfaceLanguage.text("调整侧栏宽度",locale:locale.identifier))
        view.setAccessibilityHelp(InterfaceLanguage.text(expanded ? "单击收起侧栏，拖动调整宽度。" : "单击展开侧栏，或向右拖动。",locale:locale.identifier))
        view.setAccessibilityValue(NSNumber(value:expanded ? Int(width) : 0))
        view.toolTip = interactive ? InterfaceLanguage.text(expanded ? "收起侧栏 · ⌘B\n拖动调整宽度" : "展开侧栏 · ⌘B\n拖动调整宽度",locale:locale.identifier) : nil
        view.refreshAppearance()
    }
    static func dismantleNSView(_ view: InputView, coordinator: ()) { view.cancelResize() }
    final class InputView: NSView {
        var savedWidth = 288.0, maximum = 420.0
        var expanded = true, reduced = false, interactive = true
        var onResize: ((Double?) -> Void)?, onVisibilityChange: ((Bool) -> Void)?
        var onToggle: (() -> Void)?, onCommit: ((Double) -> Void)?
        private var session: SidebarResizeSession?
        private var originX = 0.0
        private var hovered = false
        private var hoverDelay: DispatchWorkItem?
        private var escapeMonitor: Any?, blurObserver: NSObjectProtocol?
        private let baseline = CALayer(), highlight = CALayer()
        override init(frame frameRect: NSRect) {
            super.init(frame:frameRect); wantsLayer = true
            focusRingType = .none
            layer?.addSublayer(baseline); layer?.addSublayer(highlight); highlight.opacity = 0
            setAccessibilityElement(true); setAccessibilityRole(.splitter)
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override var acceptsFirstResponder: Bool { interactive }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard interactive else { return nil }
            let local = convert(point,from:superview)
            // Match the original 12px handle's 37.5% leading clip.
            if expanded && local.x < bounds.width*0.375 { return nil }
            return super.hitTest(point)
        }
        override func resetCursorRects() {
            guard interactive else { return }
            let inset = expanded ? bounds.width*0.375 : 0
            addCursorRect(NSRect(x:inset,y:0,width:bounds.width-inset,height:bounds.height),cursor:.resizeLeftRight)
        }
        override func updateTrackingAreas() {
            super.updateTrackingAreas(); trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect:.zero,options:[.mouseEnteredAndExited,.activeInActiveApp,.inVisibleRect],owner:self,userInfo:nil))
        }
        override func layout() { super.layout(); refreshAppearance() }
        override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); refreshAppearance() }
        func refreshAppearance() {
            CATransaction.begin(); CATransaction.setDisableActions(true)
            baseline.frame = CGRect(x:bounds.midX-0.25,y:0,width:0.5,height:bounds.height)
            baseline.backgroundColor = NSColor(Theme.border).cgColor; baseline.opacity = expanded ? 1 : 0
            let focused = interactive && window?.firstResponder === self
            // shared-15 Kt is the centered 3 × 48 pill shown in the original
            // sidebar. qt is a different full-height panel rule. Keep the pill
            // short on keyboard focus too, using the requested orange accent.
            let pillHeight = min(48,bounds.height)
            highlight.frame = CGRect(x:bounds.midX-1.5,y:bounds.midY-pillHeight/2,width:3,height:pillHeight)
            highlight.cornerRadius = 1.5
            highlight.backgroundColor = NSColor(Theme.activity).cgColor
            CATransaction.commit()
            let target: Float = interactive && (hovered || session != nil || focused) ? 1 : 0
            guard highlight.opacity != target else { return }
            let from = highlight.presentation()?.opacity ?? highlight.opacity
            CATransaction.begin(); CATransaction.setDisableActions(true); highlight.opacity = target; CATransaction.commit()
            highlight.removeAnimation(forKey:"hover")
            if !reduced {
                let fade = CABasicAnimation(keyPath:"opacity"); fade.fromValue = from; fade.toValue = target
                fade.duration = session == nil ? 0.2 : 0.06
                fade.timingFunction = CAMediaTimingFunction(name:.easeInEaseOut)
                highlight.add(fade,forKey:"hover")
            }
        }
        override func mouseEntered(with event: NSEvent) {
            hoverDelay?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.hovered = true; self?.refreshAppearance() }
            hoverDelay = work; DispatchQueue.main.asyncAfter(deadline:.now()+0.2,execute:work)
        }
        override func mouseExited(with event: NSEvent) { hoverDelay?.cancel(); hovered = false; refreshAppearance() }
        override func becomeFirstResponder() -> Bool { DispatchQueue.main.async { [weak self] in self?.refreshAppearance() }; return true }
        override func resignFirstResponder() -> Bool { DispatchQueue.main.async { [weak self] in self?.refreshAppearance() }; return true }
        override func mouseDown(with event: NSEvent) {
            guard interactive,event.buttonNumber == 0,event.clickCount == 1 else { return }
            cancelResize(); originX = event.locationInWindow.x
            session = SidebarResizeSession(width:SidebarInteraction.clamped(savedWidth,maximum:maximum),expanded:expanded)
            escapeMonitor = NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] event in
                guard event.keyCode == 53,self?.session != nil else { return event }
                self?.cancelResize(); return nil
            }
            blurObserver = NotificationCenter.default.addObserver(forName:NSWindow.didResignKeyNotification,object:window,queue:.main) { [weak self] _ in self?.cancelResize() }
            refreshAppearance()
        }
        override func mouseDragged(with event: NSEvent) { move(event) }
        private func move(_ event: NSEvent) {
            guard var drag = session else { return }
            drag.update(delta:event.locationInWindow.x-originX,maximum:maximum); session = drag
            guard drag.moved else { return }
            if drag.expanded { onResize?(drag.proposedWidth) }
            if expanded != drag.expanded { onVisibilityChange?(drag.expanded) }
        }
        override func mouseUp(with event: NSEvent) {
            move(event); guard let drag = session else { return }
            clearTracking()
            if !drag.moved { onToggle?() }
            else if drag.expanded { onCommit?(drag.proposedWidth) }
            onResize?(nil); refreshAppearance()
        }
        func cancelResize() {
            guard let drag = session else { return }
            clearTracking(); onResize?(nil); onVisibilityChange?(drag.beganExpanded); refreshAppearance()
        }
        private func clearTracking() {
            session = nil
            if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor); self.escapeMonitor = nil }
            if let blurObserver { NotificationCenter.default.removeObserver(blurObserver); self.blurObserver = nil }
        }
        override func keyDown(with event: NSEvent) {
            guard interactive else { super.keyDown(with:event); return }
            guard event.modifierFlags.intersection([.command,.control,.option]).isEmpty else { super.keyDown(with:event); return }
            switch event.keyCode {
            case 36,49: if !event.isARepeat && !event.modifierFlags.contains(.shift) { onToggle?() }
            case 123,124:
                let delta = SidebarInteraction.keyboardStep(shift:event.modifierFlags.contains(.shift)) * (event.keyCode == 123 ? -1 : 1)
                if expanded { onCommit?(SidebarInteraction.clamped(savedWidth+delta,maximum:maximum)) }
                else if delta > 0 { onVisibilityChange?(true) }
            case 115: onCommit?(SidebarInteraction.minimum)
            case 119: onCommit?(maximum)
            default: super.keyDown(with:event)
            }
        }
        override func accessibilityPerformPress() -> Bool { onToggle?(); return true }
        override func accessibilityPerformIncrement() -> Bool {
            if expanded { onCommit?(SidebarInteraction.clamped(savedWidth+8,maximum:maximum)) } else { onVisibilityChange?(true) }
            return true
        }
        override func accessibilityPerformDecrement() -> Bool {
            if expanded { onCommit?(SidebarInteraction.clamped(savedWidth-8,maximum:maximum)) }
            return true
        }
    }
}

/// One interpolated layout owns the content offset, sidebar rail and peek
/// position. A sidebar GeometryReader receives this exact live rail width.
struct WorkspaceSidebarLayout: Layout {
    var railWidth: CGFloat
    var occupiedWidth: CGFloat
    var sidebarOffset: CGFloat
    var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { .init(railWidth, .init(occupiedWidth, sidebarOffset)) }
        set { railWidth = newValue.first; occupiedWidth = newValue.second.first; sidebarOffset = newValue.second.second }
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.width ?? 0, height: proposal.height ?? 0)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        let occupied = min(bounds.width, max(0, occupiedWidth))
        subviews[0].place(at: CGPoint(x: bounds.minX + occupied, y: bounds.minY), anchor: .topLeading,
            proposal: .init(width: max(0, bounds.width - occupied), height: bounds.height))
        subviews[1].place(at: CGPoint(x: bounds.minX + sidebarOffset, y: bounds.minY), anchor: .topLeading,
            proposal: .init(width: max(0, railWidth), height: bounds.height))
    }
}

private struct ContentWidthKey: EnvironmentKey { static let defaultValue: CGFloat = 950 }
private struct SidebarWidthKey: EnvironmentKey { static let defaultValue: CGFloat = 288 }
private struct SidebarChromeWidthKey: EnvironmentKey { static let defaultValue: CGFloat = 288 }
private struct WindowSizeKey: EnvironmentKey { static let defaultValue = CGSize(width: 1240, height: 820) }
extension EnvironmentValues {
    var plaudeContentWidth: CGFloat { get { self[ContentWidthKey.self] } set { self[ContentWidthKey.self] = newValue } }
    var plaudeSidebarWidth: CGFloat { get { self[SidebarWidthKey.self] } set { self[SidebarWidthKey.self] = newValue } }
    var plaudeSidebarChromeWidth: CGFloat { get { self[SidebarChromeWidthKey.self] } set { self[SidebarChromeWidthKey.self] = newValue } }
    var plaudeWindowSize: CGSize { get { self[WindowSizeKey.self] } set { self[WindowSizeKey.self] = newValue } }
}
struct WrappingChips: Layout {
    var spacing: CGFloat = 8
    private func rows(_ subviews: Subviews, width: CGFloat) -> [[(Int, CGSize)]] {
        var result: [[(Int, CGSize)]] = [[]], used: CGFloat = 0
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if used > 0 && used + spacing + size.width > width { result.append([]); used = 0 }
            result[result.count - 1].append((index, size)); used += (used == 0 ? 0 : spacing) + size.width
        }
        return result
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 600, lines = rows(subviews, width: width)
        return CGSize(width: width, height: lines.reduce(0) { $0 + ($1.map { $0.1.height }.max() ?? 0) } + CGFloat(max(0, lines.count - 1)) * spacing)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(subviews, width: bounds.width) {
            let width = row.reduce(0) { $0 + $1.1.width } + CGFloat(max(0, row.count - 1)) * spacing
            var x = bounds.minX + max(0, (bounds.width - width) / 2)
            for (index, size) in row { subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size)); x += size.width + spacing }
            y += (row.map { $0.1.height }.max() ?? 0) + spacing
        }
    }
}
