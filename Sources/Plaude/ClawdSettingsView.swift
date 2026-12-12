import SwiftUI
import ApplicationServices

/// Uses the existing settings segments and CDS button feedback. Only the
/// selected section is mounted; preference values remain in their owners.
struct ClawdSettingsView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var preferences: InterfacePreferences
    @Environment(\.plaudeReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale
    @ViewState private var section = "appearance"

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(ui("桌宠")).font(Theme.sans(16, weight: .semibold)).padding(.bottom, 20)
            SettingsSegments(selection: $section, options: [
                .init(value: "appearance", title: "外观"),
                .init(value: "interaction", title: "互动"),
                .init(value: "advanced", title: "高级")
            ]).accessibilityIdentifier("companion.settings.sections").padding(.bottom, 16)
            Group {
                switch section {
                case "interaction": interaction
                case "advanced":
                    ClawdCompanionSettings(store: store, session: store.companionSettingsSession,
                        locked: store.companionConversations().first(where: { $0.id == store.companionSettingsSession })?.running == true)
                default: appearance
                }
            }.id(section).transition(.opacity)
        }.animation(reduceMotion ? nil : AppMotion.panel, value: section)
            .accessibilityIdentifier("companion.settings")
    }

    private var appearance: some View {
        VStack(spacing: 0) {
            ClawdSettingsRow("显示桌宠") { ClawdSettingsToggle("显示桌宠", value: $preferences.desktopClawdEnabled) }
            ClawdSettingsRow("位置") {
                SettingsSegments(selection: Binding(get: { preferences.desktopClawdDetached ? "desktop" : "window" },
                    set: { preferences.desktopClawdDetached = $0 == "desktop" }),
                    options: [.init(value: "window", title: "主窗口"), .init(value: "desktop", title: "桌面")])
                    .disabled(!preferences.desktopClawdEnabled)
            }
            ClawdSettingsRow("大小") {
                ClawdSettingsSlider("桌宠大小", value: $preferences.desktopClawdScale, range: 0.7...1.6,
                    display: "\(Int((preferences.desktopClawdScale * 100).rounded()))%")
                    .disabled(!preferences.desktopClawdEnabled)
            }
            ClawdSettingsRow("声音") {
                SettingsSegments(selection: Binding(get: { !preferences.clawdSounds ? "off" : preferences.clawdVoice ? "voice" : "effects" }, set: {
                    preferences.clawdSounds = $0 != "off"
                    if $0 != "off" { preferences.clawdVoice = $0 == "voice" }
                }), options: [.init(value: "off", title: "关闭"), .init(value: "effects", title: "音效"), .init(value: "voice", title: "音效与拟声")])
            }
            if preferences.clawdSounds {
                ClawdSettingsRow("音量") {
                    HStack(spacing: 8) {
                        ClawdSettingsSlider("音量", value: $preferences.clawdSoundVolume, range: 0...1,
                            display: "\(Int((preferences.clawdSoundVolume * 100).rounded()))%", width: 116)
                        Button { preferences.previewDesktopClawdSound?() } label: {
                            CDSIcon(symbol: "Speaker", size: 16).frame(width: 28, height: 28)
                        }.buttonStyle(ReferenceButtonStyle()).accessibilityLabel(ui("试听"))
                    }
                }
            }
            ClawdSettingsRow("自动收起") {
                ReferenceMenuButton(accessibilityLabel: ui("自动收起"), items: [0, 15, 30, 60, 120, 300, 600].map {
                    .init(id: String($0), title: idleLabel(Double($0)), checked: preferences.companionIdleSeconds == Double($0))
                }, onSelect: { if let value = Double($0) { preferences.companionIdleSeconds = value } }) {
                    HStack(spacing: 6) { Text(idleLabel(preferences.companionIdleSeconds)); CDSIcon(symbol: "CaretDown", size: 12) }.font(Theme.sans(13))
                }
            }
            HStack {
                Spacer()
                Button { preferences.resetDesktopClawdPosition?() } label: {
                    Text(ui("恢复位置")).padding(.horizontal, 10).frame(height: 30)
                }.buttonStyle(ReferenceButtonStyle(kind: .secondary, radius: 8))
                    .disabled(!preferences.desktopClawdEnabled)
            }.font(Theme.sans(13)).padding(.top, 16)
        }
    }

    private var interaction: some View {
        VStack(spacing: 0) {
            ClawdSettingsRow("语音唤醒") { ClawdSettingsToggle("语音唤醒", value: $preferences.companionWakeEnabled) }
            if preferences.companionWakeEnabled {
                wakePhraseRow
                if let error = preferences.companionWakeError {
                    Text(ui(error)).font(Theme.sans(12)).foregroundStyle(Theme.activity).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
                }
            }
            ClawdSettingsRow("主动搭话") { ClawdSettingsToggle("主动搭话", value: $preferences.clawdCallTopics) }
            ClawdSettingsRow("划词与圈选") { ClawdSettingsToggle("划词与圈选", value: $preferences.companionSelectionEnabled) }
            ClawdCapturePermissionRow()
            if preferences.companionSelectionEnabled {
                Text(ui("左键拖动划词，右键拖动画圈。"))
                    .font(Theme.sans(12)).foregroundStyle(Theme.secondary).frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,8)
                ClawdSettingsRow("翻译成") {
                    SettingsSegments(selection: $preferences.companionTranslationLanguage,
                        options: [.init(value: "zh", title: "中文"), .init(value: "en", title: "English")])
                }
                ClawdAccessibilityPermissionRow()
            }
            ClawdSettingsDisclosure("快捷操作", id: "companion.settings.shortcuts") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 126), spacing: 8)], alignment: .leading, spacing: 8) {
                    ForEach([("chat", "与小 C 聊聊"), ("dictation", "语音输入"), ("voice", "语音通话"), ("capture", "圈选屏幕"),
                             ("history", "对话历史"), ("sound", "声音"), ("main", "打开 Plaude")], id: \.0) { id, title in
                        let selected = preferences.companionHoverActions.contains(id)
                        Button {
                            if selected { preferences.companionHoverActions.removeAll { $0 == id } }
                            else if preferences.companionHoverActions.count < 6 { preferences.companionHoverActions.append(id) }
                        } label: {
                            HStack(spacing: 6) {
                                CDSIcon(symbol: selected ? "Check" : "Add", size: 12)
                                Text(ui(title)).font(Theme.sans(13)); Spacer(minLength: 0)
                            }.padding(.horizontal, 10).frame(height: 32)
                        }.buttonStyle(ReferenceButtonStyle(kind: .secondary, radius: 8))
                            .disabled(!selected && preferences.companionHoverActions.count >= 6)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }.padding(.vertical, 8)
            }
            ClawdVoiceSettings(preferences: preferences)
            if !preferences.desktopClawdShortcutsAvailable {
                Text(ui("快捷键已被占用")).font(Theme.sans(12)).foregroundStyle(Theme.quiet).padding(.top, 8)
            }
        }
    }

    private var wakePhraseRow: some View {
        ClawdSettingsRow("唤醒词") {
            ClawdSettingsEntry("唤醒词", value: $preferences.companionWakePhrase)
                .accessibilityIdentifier("companion.settings.wakePhrase")
        }
    }

    private func idleLabel(_ seconds: Double) -> String {
        if seconds == 0 { return ui("从不") }
        if seconds >= 60, seconds.truncatingRemainder(dividingBy: 60) == 0 { return String(format: ui("%d 分钟"), Int(seconds / 60)) }
        return String(format: ui("%d 秒"), Int(seconds))
    }
    private func ui(_ value: String) -> String { InterfaceLanguage.text(value, locale: locale.identifier) }
}

private struct ClawdAccessibilityPermissionRow: View {
    @EnvironmentObject private var preferences: InterfacePreferences
    @Environment(\.locale) private var locale
    @ViewState private var trusted = false
    private func ui(_ key: String) -> String { InterfaceLanguage.text(key, locale: locale.identifier) }
    var body: some View {
        ClawdSettingsRow("辅助功能权限") {
            HStack(spacing: 10) {
                Text(ui(trusted ? "已授权" : "未授权")).foregroundStyle(Theme.secondary).font(Theme.sans(12))
                Button {
                    preferences.requestCompanionSelectionAccess?()
                    trusted = AXIsProcessTrusted()
                } label: { Text(ui("检查授权")).padding(.horizontal, 10).frame(height: 30) }
                    .buttonStyle(ReferenceButtonStyle(kind: .secondary, radius: 8)).font(Theme.sans(13))
                    .accessibilityIdentifier("companion.selection.check-accessibility")
                Button {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") { NSWorkspace.shared.open(url) }
                } label: { Text(ui("打开系统设置")).padding(.horizontal, 10).frame(height: 30) }
                    .buttonStyle(ReferenceButtonStyle(kind: .secondary, radius: 8)).font(Theme.sans(13))
            }
        }.onAppear { trusted = AXIsProcessTrusted() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in trusted = AXIsProcessTrusted() }
    }
}

private struct ClawdCapturePermissionRow: View {
    @Environment(\.locale) private var locale
    @ViewState private var hintAllowed = false
    @ViewState private var verified = false
    @ViewState private var checking: Task<Void,Never>?
    private func ui(_ key: String) -> String { InterfaceLanguage.text(key,locale:locale.identifier) }
    var body: some View {
        ClawdSettingsRow("屏幕录制") {
            HStack(spacing:10) {
                Text(ui(verified ? "可用" : hintAllowed ? "已授权" : "待验证")).foregroundStyle(Theme.secondary).font(Theme.sans(12))
                Button {
                    checking = Task { @MainActor in
                        defer { checking = nil }
                        do { try await ClawdScreenCaptureAccess.shared.verifyWindow(); verified = true }
                        catch {
                            if !Task.isCancelled {
                                verified = false
                                if ClawdScreenCaptureAccess.isPermissionFailure(error) { ClawdScreenCaptureAccess.recover() }
                                else { NSAlert(error:error).runModal() }
                            }
                        }
                    }
                } label: { Text(ui("检查授权")).padding(.horizontal,10).frame(height:30) }
                    .buttonStyle(ReferenceButtonStyle(kind:.secondary,radius:8)).font(Theme.sans(13)).disabled(checking != nil)
                    .accessibilityIdentifier("companion.selection.check-screen-capture")
                Button { ClawdScreenCaptureAccess.openSettings() } label: {
                    Text(ui("打开系统设置")).padding(.horizontal,10).frame(height:30)
                }.buttonStyle(ReferenceButtonStyle(kind:.secondary,radius:8)).font(Theme.sans(13))
            }
        }.onAppear { hintAllowed = ClawdScreenCaptureAccess.shared.systemHint }
            .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in hintAllowed = ClawdScreenCaptureAccess.shared.systemHint; verified = false }
            .onDisappear { checking?.cancel(); checking = nil }
    }
}

/// Fixed control widths keep sliders and values together. At narrow sizes the
/// whole control moves below its label instead of compressing or wrapping units.
struct ClawdSettingsRow<Content: View>: View {
    @Environment(\.locale) private var locale
    let title: String
    @ViewBuilder var content: () -> Content
    init(_ title: String, @ViewBuilder content: @escaping () -> Content) { self.title = title; self.content = content }
    var body: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 20) { Text(text).fixedSize(); Spacer(minLength: 8); content().fixedSize() }
                VStack(alignment: .leading, spacing: 10) { Text(text); content() }.frame(maxWidth: .infinity, alignment: .leading)
            }.font(Theme.sans(14)).padding(.vertical, 13).frame(minHeight: 54)
            Theme.border.opacity(0.7).frame(height: 0.5)
        }
    }
    private var text: String { InterfaceLanguage.text(title, locale: locale.identifier) }
}

struct ClawdSettingsDisclosure<Content: View>: View {
    let title: String
    let id: String
    @ViewBuilder var content: () -> Content
    @ViewState private var expanded = false
    @Environment(\.plaudeReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale
    init(_ title: String, id: String, @ViewBuilder content: @escaping () -> Content) { self.title = title; self.id = id; self.content = content }
    var body: some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : AppMotion.panel) { expanded.toggle() }
            } label: {
                HStack {
                    Text(InterfaceLanguage.text(title, locale: locale.identifier)).font(Theme.sans(14)); Spacer()
                    CDSIcon(symbol: "CaretRight", size: 14).rotationEffect(.degrees(expanded ? 90 : 0)).foregroundStyle(Theme.secondary)
                }.padding(.vertical, 16).contentShape(Rectangle())
            }.buttonStyle(ReferenceButtonStyle()).accessibilityIdentifier(id)
                .accessibilityValue(InterfaceLanguage.text(expanded ? "已展开" : "已收起", locale: locale.identifier))
            if expanded { content().padding(.leading, 12).padding(.bottom, 8).transition(.opacity) }
            Theme.border.opacity(0.7).frame(height: 0.5)
        }
    }
}

struct ClawdSettingsToggle: View {
    @Environment(\.locale) private var locale
    let title: String
    @Binding var value: Bool
    init(_ title: String, value: Binding<Bool>) { self.title = title; _value = value }
    var body: some View { Toggle(InterfaceLanguage.text(title, locale: locale.identifier), isOn: $value).toggleStyle(.switch).controlSize(.small).labelsHidden().tint(Theme.text) }
}

struct ClawdSettingsSlider: View {
    @Environment(\.locale) private var locale
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let display: String
    var width: CGFloat = 156
    init(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, display: String, width: CGFloat = 156) {
        self.title = title; _value = value; self.range = range; self.display = display; self.width = width
    }
    var body: some View {
        HStack(spacing: 10) {
            Slider(value: Binding(get: { value }, set: { next in
                value = min(range.upperBound, max(range.lowerBound, next))
            }), in: range).tint(Theme.clay).frame(width: width).accessibilityLabel(InterfaceLanguage.text(title, locale: locale.identifier))
            Text(display).font(Theme.sans(13)).monospacedDigit().lineLimit(1).fixedSize().frame(minWidth: 44, alignment: .trailing)
        }
    }
}

struct ClawdSettingsEntry: View {
    @Environment(\.locale) private var locale
    let title: String
    @Binding var value: String
    init(_ title: String, value: Binding<String>) { self.title = title; _value = value }
    var body: some View {
        TextField(InterfaceLanguage.text(title, locale: locale.identifier), text: $value).textFieldStyle(.plain).font(Theme.sans(13))
            .padding(.horizontal, 9).frame(width: 202, height: 30)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.border, lineWidth: 0.7))
            .accessibilityLabel(InterfaceLanguage.text(title, locale: locale.identifier))
    }
}
