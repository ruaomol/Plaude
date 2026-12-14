import SwiftUI
import PiriAssistant
import Speech
import AVFoundation

/// The selected preference pane owns its rows; unrelated controls are not mounted.
struct CuetSettingsView: View {
    enum Tab: String, CompanionSettingsSection {
        case interaction, voice, feedback, model, access

        var title: String {
            switch self {
            case .interaction: "互动"
            case .voice: "语音"
            case .feedback: "反馈"
            case .model: "模型"
            case .access: "权限"
            }
        }
    }

    @ObservedObject var assistant: PlaudeAssistant
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var settings = PiriSettings.shared
    @ObservedObject private var access = PiriPermissions.shared
    @ObservedObject private var memory = PlaudeMemory.shared
    @Environment(\.plaudeReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale
    @ViewState private var tab: Tab = .interaction
    @ViewState private var voices: [(String, String)] = []
    @ViewState private var removing: PlaudeMemory.Fact?
    @ViewState private var activeRevision = 0
    @ViewState private var editingAPI = false

    var body: some View {
        CompanionSettingsPage(title: "Cuet", id: "cuet.settings", selection: $tab) {
            switch tab {
            case .interaction: interaction
            case .voice: speech
            case .feedback: feedback
            case .model: model
            case .access: permissions
            }
        }
        .sheet(isPresented: $editingAPI) {
            ModelEndpointEditor(direct: true, canSave: true, saving: false, cancel: {
                editingAPI = false
            }) { _ in editingAPI = false }
                .environmentObject(store).frame(width: 460)
        }
        .onAppear { assistant.beginPreferences() }
        .onDisappear { assistant.close() }
        .onChange(of: settings.windowHaloEnabled) { _, enabled in if !enabled { assistant.clearHalo() } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            activeRevision &+= 1
        }
    }

    private var shortcuts: some View {
        ClawdSettingsRow("全局快捷键") {
            HStack(spacing: 12) {
                Text(ui("⌥ 空格 · 双击右 ⌘")).font(Theme.sans(13)).foregroundStyle(Theme.secondary)
                ClawdSettingsToggle("全局快捷键", value: $settings.hotKeyEnabled)
            }
        }
    }

    @ViewBuilder private var interaction: some View {
        ClawdSettingsRow("快速唤起") {
            button("唤起 Cuet") {
                store.showSettings = false
                assistant.summon(typing: false)
            }
        }
        shortcuts
        toggle("桌面操控", $settings.desktopControl)
        toggle("按住 Fn 听写", $settings.fnDictation)
        CuetSelectionSettings()
        ClawdSettingsRow("Apple Music") { button("登录…", assistant.signInToMusic) }
        ClawdSettingsDisclosure("快捷短语", id: "cuet.phrases") {
            VStack(alignment: .leading, spacing: 9) {
                let rows = assistant.savedPhrases()
                if rows.isEmpty {
                    Text(ui("暂无快捷短语")).font(Theme.sans(13)).foregroundStyle(Theme.secondary)
                }
                ForEach(rows, id: \.0) { item in
                    HStack {
                        Text(item.0).font(Theme.sans(13, weight: .medium))
                        Text(item.1).lineLimit(2).foregroundStyle(Theme.secondary)
                        Spacer()
                        Button { assistant.removePhrase(item.0) } label: { CDSIcon(symbol: "Trash", size: 16) }
                            .buttonStyle(.plain).help(ui("删除"))
                    }
                }
            }
        }
        ClawdSettingsDisclosure("助手记忆", id: "cuet.memory") {
            VStack(alignment: .leading, spacing: 10) {
                if let error = memory.error { Text(ui(error)).foregroundStyle(.red) }
                if memory.facts.isEmpty {
                    Text(ui("暂无记忆"))
                        .foregroundStyle(Theme.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(memory.facts) { fact in
                    HStack {
                        Text(fact.text).plaudeSelectableText().frame(maxWidth: .infinity, alignment: .leading)
                        Button { removing = fact } label: { CDSIcon(symbol: "Trash", size: 16).frame(width: 28, height: 28) }
                            .buttonStyle(ReferenceButtonStyle()).accessibilityLabel(ui("删除这条记忆"))
                    }
                }
            }.font(Theme.sans(13))
        }.alert(ui("删除这条记忆？"), isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { fact in
            Button(ui("删除"), role: .destructive) { memory.remove(fact.id) }
            Button(ui("取消"), role: .cancel) {}
        } message: { fact in Text(fact.text) }
    }

    private var wake: some View {
        ClawdSettingsRow("离线唤醒") {
            HStack {
                if settings.wakeEnabled {
                    Text(ui(assistant.wakeState)).font(Theme.sans(12)).foregroundStyle(Theme.secondary)
                }
                ClawdSettingsToggle("离线唤醒", value: $settings.wakeEnabled)
            }
        }
    }

    @ViewBuilder private var speech: some View {
        wake
        if settings.wakeEnabled {
            ClawdSettingsRow("唤醒词") {
                HStack {
                    field("唤醒词", $settings.wakePhrases, prompt: "小 C, Hey Cuet", width: 214)
                    button("恢复默认", settings.restoreWakePhrases)
                }
            }
        }
        toggle("连续对话", $settings.followUpListening)
        toggle("朗读回答", $settings.speakResponses)
        if settings.speakResponses {
            picker("声线", $settings.voiceIdentifier, voices).task(id: activeRevision) {
                let result = await assistant.voices()
                if !Task.isCancelled { voices = result }
            }
            ClawdSettingsRow("语速") {
                ClawdSettingsSlider("语速", value: $settings.speechRate, range: 0.40...0.62,
                                    display: String(format: "%.2f×", settings.speechRate / 0.5))
            }
        }
    }

    @ViewBuilder private var feedback: some View {
        ClawdSettingsRow("动效强度") {
            ClawdSettingsSlider("动效强度", value: $settings.orbResponsiveness, range: 0.6...1.5,
                                display: percent(settings.orbResponsiveness)).disabled(reduceMotion)
        }
        toggle("最小化时显示摘要", $settings.minimizedSummary)
        toggle("柔光", $settings.orbGlowEnabled)
        toggle("窗口光晕", $settings.windowHaloEnabled)
        CompanionSettingsHeading("声音", top: 22)
        toggle("提示音", $settings.playSounds)
        if settings.playSounds {
            ClawdSettingsRow("音量") {
                HStack(spacing: 8) {
                    ClawdSettingsSlider("提示音音量", value: $settings.cueVolume, range: 0...1,
                                        display: percent(settings.cueVolume), width: 116)
                    Button(action: assistant.previewAudio) {
                        CDSIcon(symbol: "Speaker", size: 16).frame(width: 28, height: 28)
                    }.buttonStyle(ReferenceButtonStyle()).accessibilityLabel(ui("试听"))
                }
            }
            toggle("等待音", $settings.playWaitingSounds)
        }
    }

    @ViewBuilder private var model: some View {
        ClawdSettingsRow("运行方式") {
            SettingsSegments(selection: Binding(get: { settings.backend.rawValue }, set: {
                guard let next = PiriBackendKind(rawValue: $0), next != settings.backend else { return }
                if next == .openAI { editingAPI = true }
                else { settings.backend = next; assistant.updateModel() }
            }), options: [.init(value: "pi", title: "Pi"), .init(value: "openAI", title: "OpenAI 兼容 API")])
        }
        if settings.backend == .pi {
            let choices = store.cuetPiModelChoices.map { model in
                let provider = model.id.split(separator: ":", maxSplits: 1).first.map(String.init) ?? ""
                return (model.id, provider.isEmpty ? model.displayName : provider + " · " + model.displayName)
            }
            let autoLabel = store.activeWorkspaceModelLabel.isEmpty
                ? ui("自动")
                : ui("自动") + " · " + store.activeWorkspaceModelLabel
            picker("模型", $settings.piModel, choices, automaticLabel: autoLabel)
                .accessibilityIdentifier("cuet.settings.modelPicker")
                .onChange(of: settings.piModel) { _, _ in assistant.updateModel() }
                .task(id: store.isConnected ? store.profile : nil) {
                    if store.isConnected && choices.isEmpty { await store.refreshCuetModelCatalog() }
                }
            if settings.piModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                picker("复杂任务模型", $settings.complexModel, choices)
                    .onChange(of: settings.complexModel) { _, _ in assistant.updateModel() }
            }
            picker("思考强度", $settings.complexEffort, [("low", ui("低")), ("medium", ui("中")), ("high", ui("高"))])
                .onChange(of: settings.complexEffort) { _, _ in assistant.updateModel() }
            ClawdSettingsRow("模型管理") {
                HStack(spacing: 8) {
                    if store.cuetModelCatalogLoading {
                        catalogStatus("正在读取可用模型…")
                    } else if !store.isConnected {
                        catalogStatus("Pi 尚未连接，请在设置中重新连接。")
                    } else if let error = store.cuetModelCatalogError {
                        catalogStatus(error)
                    } else if !settings.piModel.isEmpty && !choices.isEmpty && !choices.contains(where: { $0.0 == settings.piModel }) {
                        catalogStatus("当前 Pi 列表中没有已选模型。")
                    } else if choices.isEmpty {
                        catalogStatus("尚未添加可用模型")
                    }
                    button("配置模型…") {
                        store.showSettings = false
                        store.modelConfigurationTarget = "cuet"
                        store.showModelCLI = true
                    }
                    button("刷新") { Task { await store.refreshCuetModelCatalog() } }
                        .disabled(!store.isConnected || store.cuetModelCatalogLoading)
                }
            }
            ClawdSettingsRow("运行文件") {
                Text(assistant.runtimePath).font(Theme.sans(12)).foregroundStyle(Theme.secondary)
                    .lineLimit(1).truncationMode(.middle).frame(maxWidth: 320).help(assistant.runtimePath)
            }
        } else {
            ClawdSettingsRow("模型") {
                HStack(spacing: 10) {
                    Text(settings.directAPIReady ? settings.apiModel : ui("尚未配置"))
                        .font(Theme.sans(13)).foregroundStyle(Theme.secondary)
                        .lineLimit(1).truncationMode(.middle)
                    button("编辑接口") { editingAPI = true }
                        .accessibilityIdentifier("cuet.settings.editAPI")
                }
            }
            ClawdSettingsRow("接口地址") {
                Text(settings.apiBaseURL).font(Theme.sans(12)).foregroundStyle(Theme.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
        }
    }

    private func catalogStatus(_ text: String) -> some View {
        Text(ui(text)).font(Theme.sans(12)).foregroundStyle(Theme.secondary)
            .lineLimit(1).truncationMode(.tail).frame(maxWidth: 218, alignment: .trailing).help(ui(text))
    }

    @ViewBuilder private var permissions: some View {
        permission("麦克风", access.microphone == .authorized, access.requestMicrophone, status(access.microphone))
        if #unavailable(macOS 26) {
            permission("语音识别", access.speech == .authorized, access.requestSpeech, status(access.speech))
        }
        permission("辅助功能", access.accessibility && access.canPostEvents, access.requestAccessibility,
                   access.accessibility ? "鼠标与键盘输入未授权" : "未生效")
        permission("输入监控", access.inputMonitoring, access.requestInputMonitoring, "可选")
        ClawdCapturePermissionRow(identifier: "cuet.check-screen-capture")
        ClawdSettingsRow("自动化") { button("打开系统设置", access.openAutomationSettings) }
    }

    private func status(_ value: AVAuthorizationStatus) -> String {
        switch value {
        case .authorized: "已授权"
        case .denied: "已拒绝"
        case .restricted: "受限制"
        case .notDetermined: "未请求"
        @unknown default: "未知"
        }
    }
    private func status(_ value: SFSpeechRecognizerAuthorizationStatus) -> String {
        switch value {
        case .authorized: "已授权"
        case .denied: "已拒绝"
        case .restricted: "受限制"
        case .notDetermined: "未请求"
        @unknown default: "未知"
        }
    }
    private func permission(_ title: String, _ granted: Bool, _ request: @escaping () -> Void, _ state: String = "未生效") -> some View {
        ClawdSettingsRow(title) { HStack(spacing: 10) { accessButton(granted, request, state) } }
    }
    @ViewBuilder private func accessButton(_ granted: Bool, _ request: @escaping () -> Void, _ state: String) -> some View {
        Text(ui(granted ? "已授权" : state)).font(Theme.sans(13)).foregroundStyle(Theme.secondary)
        if !granted { button("检查授权", request) }
    }
    private func toggle(_ key: String, _ value: Binding<Bool>) -> some View {
        ClawdSettingsRow(key) { ClawdSettingsToggle(key, value: value) }
    }
    private func picker(_ key: String, _ selection: Binding<String>, _ options: [(String, String)], automaticLabel: String? = nil) -> some View {
        let choices = [("", automaticLabel ?? ui("自动"))] + options
        let selected = choices.first { $0.0 == selection.wrappedValue }?.1 ?? selection.wrappedValue
        return ClawdSettingsRow(key) {
            ReferenceMenuButton(accessibilityLabel: ui(key), items: choices.map { item in
                .init(id: "choice:" + item.0, title: item.1, checked: item.0 == selection.wrappedValue)
            }, onSelect: { id in
                if let item = choices.first(where: { "choice:" + $0.0 == id }) { selection.wrappedValue = item.0 }
            }) {
                HStack(spacing: 6) {
                    Text(selected).lineLimit(1).truncationMode(.middle).frame(maxWidth: 280, alignment: .trailing)
                    CDSIcon(symbol: "CaretDown", size: 12)
                }.font(Theme.sans(13))
            }
        }
    }
    private func field(_ key: String, _ value: Binding<String>, prompt: String, width: CGFloat = 276) -> some View {
        TextField(ui(key), text: value, prompt: Text(prompt)).textFieldStyle(.plain)
            .font(Theme.sans(13)).padding(.horizontal, 9).frame(width: width, height: 32)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border, lineWidth: 0.7))
    }
    private func button(_ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(ui(label)).padding(.horizontal, 10).frame(height: 30) }
            .font(Theme.sans(13)).buttonStyle(ReferenceButtonStyle(kind: .secondary, radius: 8))
    }
    private func ui(_ key: String) -> String { InterfaceLanguage.text(key, locale: locale.identifier) }
    private func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }
}

struct CuetSelectionSettings: View {
    @ObservedObject private var settings = PiriSettings.shared
    var body: some View {
        ClawdSettingsRow("左键划词") { ClawdSettingsToggle("左键划词", value: $settings.leftSelectionEnabled) }
        ClawdSettingsRow("右键圈选") { ClawdSettingsToggle("右键圈选", value: $settings.rightLassoEnabled) }
    }
}
