import SwiftUI
import AppKit
import PiKit

/// AppKit delivers drag and high-resolution wheel events without an async hop or
/// per-event RPC. Only a settled value reaches Pi.
struct EffortSlider: View {
    @Binding var value: Double
    var enabled = true
    var maximumIndex = 7
    var levels = ReasoningState.levels
    var theme: EffortPeakTheme = .plaude
    var onEditing: (Bool) -> Void
    var onCommit: (Int) -> Void
    @ViewState private var dragging = false
    @Environment(\.plaudeReduceMotion) private var reduceMotion
    private var stepCount: Int { max(2, levels.count) }
    private var maxStep: Int { max(1, min(maximumIndex, stepCount - 1)) }
    private var highlightsPeak: Bool {
        guard let last = levels.last else { return false }
        return ["xhigh", "max", "ultra"].contains(last)
    }
    var body: some View {
        EffortTrack(value: value, count: stepCount, dragging: dragging, highlightsPeak: highlightsPeak, theme: theme).frame(height: 20)
            .frame(height: 32)
            .overlay {
                EffortSliderInput(value: value, enabled: enabled, maximumIndex: maxStep, onChange: { next in
                    var transaction = Transaction(); transaction.disablesAnimations = true
                    withTransaction(transaction) { value = next }
                }, onEditing: { active in
                    dragging = active; onEditing(active)
                }, onCommit: { index in
                    let clamped = min(maxStep, max(0, index))
                    withAnimation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.78)) { value = Double(clamped) }
                    onCommit(clamped)
                })
            }
            .accessibilityElement(children: .ignore).accessibilityLabel("思考强度")
            .accessibilityValue(effortName(levels[min(levels.count - 1, Int(max(0, value.rounded())))]))
            .accessibilityAdjustableAction { direction in
                guard enabled else { return }
                let index = Int(min(Double(maxStep), max(0, value.rounded() + (direction == .increment ? 1 : -1))))
                withAnimation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.78)) { value = Double(index) }
                onCommit(index)
            }
    }
}

private struct EffortSliderInput: NSViewRepresentable {
    let value: Double
    let enabled: Bool
    let maximumIndex: Int
    let onChange: (Double) -> Void
    let onEditing: (Bool) -> Void
    let onCommit: (Int) -> Void
    func makeNSView(context: Context) -> InputView { InputView() }
    func updateNSView(_ view: InputView, context: Context) {
        view.value = value; view.enabled = enabled
        view.maximumIndex = max(1, maximumIndex); view.onChange = onChange; view.onEditing = onEditing; view.onCommit = onCommit
    }
    static func dismantleNSView(_ view: InputView, coordinator: ()) { view.finish() }
    final class InputView: NSView {
        var value = 3.0
        var enabled = true
        var maximumIndex = 7
        var onChange: ((Double) -> Void)?
        var onEditing: ((Bool) -> Void)?
        var onCommit: ((Int) -> Void)?
        private var tracking = false
        private var detents = EffortDetents(value: 3)
        private var scrollEnd: Timer?
        private var maxTrackValue: Double { Double(max(1, maximumIndex)) }
        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { enabled }
        override func resetCursorRects() { if enabled { addCursorRect(bounds, cursor: .pointingHand) } }
        private func pointer(_ event: NSEvent) -> Double {
            let x = convert(event.locationInWindow, from: nil).x
            return (x - 8) / max(1, bounds.width - 16) * maxTrackValue
        }
        override func mouseDown(with event: NSEvent) {
            guard enabled else { return }
            finish(); window?.makeFirstResponder(self)
            tracking = true; detents = EffortDetents(value: value, maximum: maxTrackValue)
            onEditing?(true)
            let point = pointer(event), previous = detents.selected
            let distance = abs(point - value) / maxTrackValue * max(1, bounds.width - 16)
            detents.begin(pointer: point, grabbingThumb: distance <= 12)
            publish(previous: previous); NSCursor.closedHand.set()
        }
        override func mouseDragged(with event: NSEvent) {
            guard tracking else { return }
            let previous = detents.selected
            detents.move(pointer: pointer(event)); publish(previous: previous)
        }
        override func mouseUp(with event: NSEvent) {
            guard tracking else { return }
            let previous = detents.selected
            detents.move(pointer: pointer(event)); publish(previous: previous)
            finish(); NSCursor.pointingHand.set()
        }
        override func scrollWheel(with event: NSEvent) {
            guard enabled, event.momentumPhase.isEmpty else { return }
            let delta = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? -event.scrollingDeltaX : event.scrollingDeltaY
            guard abs(delta) > 0 else { return }
            if !tracking {
                tracking = true; detents = EffortDetents(value: value, maximum: maxTrackValue); onEditing?(true)
            }
            let previous = detents.selected
            detents.scroll(by: event.hasPreciseScrollingDeltas ? delta * 0.035 : delta.sign == .minus ? -1 : 1)
            publish(previous: previous)
            scrollEnd?.invalidate()
            scrollEnd = Timer.scheduledTimer(withTimeInterval: 0.18, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.finish() }
            }
        }
        override func keyDown(with event: NSEvent) {
            guard enabled else { return }
            let delta: Int
            switch event.keyCode {
            case 123, 125: delta = -1
            case 124, 126: delta = 1
            case 53: finish(); super.keyDown(with: event); return
            default: super.keyDown(with: event); return
            }
            finish(); tracking = true; detents = EffortDetents(value: value, maximum: maxTrackValue); onEditing?(true)
            let previous = detents.selected
            detents.scroll(by: Double(delta)); publish(previous: previous); finish()
        }
        private func publish(previous: Int) {
            if previous != detents.selected {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                ClaudeUIAudio.shared.playEffortDetent(step: detents.selected, count: max(2, maximumIndex + 1))
            }
            onChange?(min(maxTrackValue, detents.displayValue))
        }
        func finish() {
            scrollEnd?.invalidate(); scrollEnd = nil
            guard tracking else { return }
            tracking = false
            let previous = detents.selected, index = detents.settle()
            if previous != index {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                ClaudeUIAudio.shared.playEffortDetent(step: index, count: max(2, maximumIndex + 1))
            }
            onEditing?(false); onCommit?(min(maximumIndex, index))
        }
    }
}
