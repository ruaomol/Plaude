import AppKit
import SwiftUI
import PiriAssistant

/// The Cuet panel owns geometry, the voice mark and the selection lifetime.
/// These controls never create a second selection window or take keyboard focus.
struct ClawdSelectionToolbar: View {
    enum Action { case search, translate, sendToAgent }
    let store: AppStore
    @ObservedObject var preferences: InterfacePreferences
    let selection: CuetSelectionContext
    let perform: (Action, String) -> Void

    private var target: String { preferences.companionTranslationLanguage }
    private var language: String { target == "en" ? "English" : "中文" }

    private var items: [ReferenceMenuItem] {
        var rows = [ReferenceMenuItem(id: "copy", title: InterfaceLanguage.text("复制"), symbol: "Copy")]
        if selection.text != nil {
            rows.append(.init(id: "search", title: InterfaceLanguage.text("搜索"), symbol: "Search"))
            if !selection.callOnly {
                rows.append(.init(id: "sendToAgent", title: InterfaceLanguage.text("发给小 C"), symbol: "Chat"))
            }
            rows += [
                .divider, .section("language", title: InterfaceLanguage.text("翻译目标语言")),
                .init(id: "zh", title: "中文", checked: target == "zh"),
                .init(id: "en", title: "English", checked: target == "en"),
                .divider
            ]
        }
        rows.append(.init(id: "close", title: InterfaceLanguage.text("关闭"), symbol: "X", shortcut: "Esc"))
        return rows
    }

    private func select(_ item: String) {
        guard selection.valid() else { return }
        switch item {
        case "copy": if selection.copy() { selection.close() }
        case "close": selection.close()
        case "zh", "en": preferences.companionTranslationLanguage = item
        case "search": if let text = selection.text { perform(.search, text) }
        case "sendToAgent": if let text = selection.text { perform(.sendToAgent, text) }
        default: break
        }
    }

    var body: some View {
        HStack(spacing: 2) {
            Button {
                guard selection.valid() else { return }
                if selection.callOnly { select("sendToAgent") } else { selection.ask() }
            } label: {
                SelectionPrimaryLabel(title: selection.callOnly ? "发给小 C" : "问 Cuet")
            }
            .buttonStyle(ReferenceButtonStyle(radius: 14))
            .accessibilityIdentifier(selection.callOnly ? "selection.external.sendToAgent" : "selection.external.ask")

            if let text = selection.text {
                Button {
                    if selection.valid() { perform(.translate, text) }
                } label: {
                    Group {
                        if #available(macOS 15, *) {
                            Image(systemName: "translate").font(.system(size: 13, weight: .regular))
                        } else {
                            CDSIcon(symbol: "Globe", size: 16)
                        }
                    }
                    .frame(width: 28, height: 28)
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(ReferenceButtonStyle(radius: 14))
                .accessibilityLabel(InterfaceLanguage.text("翻译"))
                .accessibilityValue(language)
                .accessibilityIdentifier("selection.external.translate")
                .help(InterfaceLanguage.text("翻译成") + " " + language)
            }

            SelectionMoreButton(items: items, select: select)
                .accessibilityIdentifier("selection.external.more")
        }
        .fixedSize()
        .environmentObject(store)
        .environment(\.plaudeReduceMotion, InterfaceMotion.reduced(
            mode: preferences.motion, system: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion))
    }
}


private struct SelectionPrimaryLabel: View {
    let title: String
    var body: some View {
        Text(InterfaceLanguage.text(title)).font(Theme.sans(12.5, weight: .medium))
            .padding(.horizontal, 5).frame(height: 28)
    }
}

private struct SelectionMoreButton: View {
    let items: [ReferenceMenuItem]
    let select: (String) -> Void
    var body: some View {
        ReferenceMenuButton(accessibilityLabel: InterfaceLanguage.text("更多操作"), items: items,
                            minimumWidth: 156, radius: 14, presentation: .sourceWindow, onSelect: select) {
            CDSIcon(symbol: "DotsHorizontal", size: 16).foregroundStyle(.secondary).frame(width: 28, height: 28)
        }
    }
}

/// Image selections reuse the same primary label and original compact menu as
/// text. One prominent destination; secondary actions never crowd the frame.
struct ClawdRegionSelectionToolbar: View {
    let store: AppStore
    @ObservedObject var capture: ClawdRegionCapture
    @ObservedObject var preferences: InterfacePreferences
    let controls: ClawdRegionCapture.SelectionControls

    var body: some View {
        VStack(spacing: 3) {
            HStack(spacing: 2) {
                Button { controls.perform(controls.primary) } label: {
                    SelectionPrimaryLabel(title: controls.primaryTitle)
                }.buttonStyle(ReferenceButtonStyle(radius: 14))
                    .accessibilityIdentifier("selection.region.primary")
                SelectionMoreButton(items: controls.items, select: controls.select)
                    .accessibilityIdentifier("selection.region.more")
            }.padding(4)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.border, lineWidth: 0.5))
                .shadow(color: .black.opacity(0.14), radius: 6, y: 2)
                .disabled(capture.working)
            if let error = capture.error {
                Text(InterfaceLanguage.text(error)).font(Theme.sans(11))
                    .lineLimit(2).padding(5).background(.regularMaterial, in: Capsule())
            }
        }.fixedSize()
            .environmentObject(store)
            .environment(\.plaudeReduceMotion, InterfaceMotion.reduced(
                mode: preferences.motion, system: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion))
    }
}
