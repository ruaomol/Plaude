import SwiftUI

/// The character is the edit target. Its palette is an anchored auxiliary
/// surface, so opening it never replaces the form or its native text editors.
struct BotAppearanceButton: View {
    @Binding var shape: String
    @Binding var presented: Bool
    var size: CGFloat = 112
    var state = "idle"
    var ambient = false
    var enabled = true
    var resetShape = "none"
    var label = "更换形象"
    var attention: CGPoint?
    var context: AnyHashable = "appearance"
    var isActive: () -> Bool = { true }
    var onPresent: (() -> Void)?
    var onActivate: (() -> Void)?
    var pickerArrow: Edge = .trailing
    var pickerCompact = true
    var pickerSize = CGSize(width: 360, height: 238)
    @Environment(\.plaudeReduceMotion) private var reduced
    @ViewState private var hovered = false
    @ViewState private var pointer: CGPoint?
    @ViewState private var presentationContext: AnyHashable?
    @ViewState private var presentationID = UUID()
    @ViewState private var returnFocusPending: UUID?
    @FocusState private var focused: Bool
    private var interactive: Bool { enabled && isActive() }
    private var editing: Bool { onActivate == nil }
    private var hint: Bool { interactive && editing && (hovered || focused || presented) }
    var body: some View {
        Button {
            guard interactive else { return }
            if let onActivate { onActivate() }
            else if presented { presented = false }
            else {
                returnFocusPending = nil; presentationID = UUID(); presentationContext = context
                onPresent?(); presented = true
            }
        } label: {
            ZStack {
                BotAvatarView(shape: shape, state: state, paused: !isActive(), ambient: ambient && !presented,
                    hovered: interactive && hovered && !presented, attention: presented ? nil : attention,
                    pointer: interactive && !presented ? pointer : nil, tracksNativePointer: false)
                if hint {
                    CDSIcon(symbol: "Edit", size: max(9, min(11, size * 0.09)))
                        .foregroundStyle(Theme.secondary).frame(width: max(17, min(23, size * 0.2)), height: max(17, min(23, size * 0.2)))
                        .background(Theme.surface, in: Circle()).overlay(Circle().stroke(Theme.border, lineWidth: 0.5))
                        .offset(x: size * 0.2, y: size * 0.18)
                        .transition(reduced ? .opacity : .opacity.combined(with: .scale(scale: 0.9)))
                        .allowsHitTesting(false)
                }
            }.frame(width: size, height: size * 0.94).contentShape(Rectangle())
        }.botCharacterButton().focusable().focused($focused).focusEffectDisabled()
            .disabled(!interactive)
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    guard interactive else { pointer = nil; return }
                    hovered = true
                    pointer = CGPoint(x: min(1, max(-1, (point.x / max(1, size) - 0.5) * 2)),
                                      y: min(1, max(-1, (point.y / max(1, size * 0.94) - 0.5) * 2)))
                case .ended: hovered = false; pointer = nil
                }
            }
            .help(InterfaceLanguage.text(label)).accessibilityLabel(InterfaceLanguage.text(label))
            .animation(reduced ? nil : BotMotion.state, value: hint)
            .popover(isPresented: $presented, arrowEdge: pickerArrow) {
                let token = presentationID
                BotAppearancePicker(shape: $shape, resetShape: resetShape,
                                    enabled: interactive && presented && presentationContext == context, compact: pickerCompact,
                                    isActive: { presented && enabled && isActive() && presentationContext == context && presentationID == token })
                    .id(token)
                    .frame(width: pickerSize.width, height: pickerSize.height).padding(8).background(Theme.canvas)
            }
            .onChange(of: interactive) { _, value in if !value { returnFocusPending = nil; hovered = false; pointer = nil; focused = false; presented = false } }
            .onChange(of: context) { _, _ in returnFocusPending = nil; hovered = false; pointer = nil; focused = false; presentationContext = nil; presented = false }
            .onDisappear { hovered = false; pointer = nil }
            .onChange(of: presented) { old, value in
                if value { presentationContext = context }
                else if old {
                    returnFocusPending = interactive && presentationContext == context ? presentationID : nil
                    presentationContext = nil
                }
            }
            .task(id: returnFocusPending) {
                guard let token = returnFocusPending else { return }
                // Yield the completed SwiftUI update to AppKit's key-view
                // restoration, then revalidate this exact presentation.
                await Task.yield()
                guard !Task.isCancelled, !presented, interactive, presentationID == token, returnFocusPending == token else { return }
                focused = true; returnFocusPending = nil
            }
    }
}
