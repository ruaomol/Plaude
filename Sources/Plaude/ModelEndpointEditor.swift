import SwiftUI
import AppKit
import PiKit
import PiriAssistant

/// Quick-fill endpoint presets that never store credentials or invent availability.
enum ModelProviderPreset: String, CaseIterable, Identifiable {
    case anthropic, openAI, deepseek, openRouter, gemini, ollama, custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .anthropic: "Anthropic"
        case .openAI: "OpenAI"
        case .deepseek: "DeepSeek"
        case .openRouter: "OpenRouter"
        case .gemini: "Gemini"
        case .ollama: "Ollama"
        case .custom: "自定义"
        }
    }

    var format: PiEndpointCatalog.Format {
        switch self {
        case .anthropic: .messages
        case .openAI: .responses
        case .deepseek, .openRouter, .gemini, .ollama, .custom: .chat
        }
    }

    var baseURL: String {
        switch self {
        case .anthropic: "https://api.anthropic.com"
        case .openAI: "https://api.openai.com/v1"
        case .deepseek: "https://api.deepseek.com/v1"
        case .openRouter: "https://openrouter.ai/api/v1"
        case .gemini: "https://generativelanguage.googleapis.com/v1beta/openai"
        case .ollama: "http://127.0.0.1:11434/v1"
        case .custom: ""
        }
    }

    var modelPlaceholder: String {
        switch self {
        case .anthropic: "claude-sonnet-4-6"
        case .openAI: "gpt-5.4"
        case .deepseek: "deepseek-chat"
        case .openRouter: "anthropic/claude-sonnet-4-6"
        case .gemini: "gemini-2.5-pro"
        case .ollama: "qwen2.5:14b"
        case .custom: "model-id"
        }
    }

    var defaultVision: Bool {
        switch self {
        case .deepseek: false
        default: true
        }
    }
}

/// A credential belongs to an endpoint. Never transfer it to another preset
/// or silently commit a partially edited Cuet connection.
struct ModelEndpointDraft {
    var preset: ModelProviderPreset = .anthropic
    var format = PiEndpointCatalog.Format.messages
    var address = ModelProviderPreset.anthropic.baseURL
    var name = ""
    var key = ""
    var images = true

    mutating func choose(_ provider: ModelProviderPreset, direct: Bool) {
        guard provider != preset else { return }
        preset = provider
        format = direct ? .chat : provider.format
        address = provider.baseURL
        images = provider.defaultVision
        key = ""
        name = ""
    }

    mutating func editAddress(_ value: String) {
        if address != value {
            key = ""
            address = value
        }
    }
}

struct ModelEndpointEditor: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduced
    @Environment(\.plaudeWindowSize) private var window
    @ViewState private var draft = ModelEndpointDraft()
    @ViewState private var showKey = false
    @ViewState private var advanced = false
    @ViewState private var error: String?
    @FocusState private var focused: Input?
    private enum Input { case address, model, key }

    let direct: Bool
    let canSave: Bool
    let saving: Bool
    let cancel: () -> Void
    let saved: (String) -> Void

    private func ui(_ key: String) -> String { InterfaceLanguage.text(key, locale: store.interfaceLocale) }
    private var local: Bool { PiEndpointCatalog.isLocal(draft.address) }
    private var providers: [ModelProviderPreset] {
        ModelProviderPreset.allCases.filter { !direct || $0 != .anthropic }
    }
    private var protocols: [ReferenceMenuItem] {
        PiEndpointCatalog.Format.allCases.map {
            .init(id: $0.rawValue, title: protocolName($0), checked: draft.format == $0)
        }
    }
    private func protocolName(_ format: PiEndpointCatalog.Format) -> String {
        switch format {
        case .chat: ui("OpenAI 兼容")
        case .responses: "OpenAI Responses"
        case .messages: "Anthropic Messages"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text(direct ? ui("Cuet 独立接口") : ui("添加模型"))
                    .font(Theme.serif(23)).accessibilityAddTraits(.isHeader)
                Spacer()
                IconButton(icon: "X", label: ui("关闭"), action: cancel)
            }
            let available = max(180, min(468, window.height - (error == nil ? 192 : 238)))
            ViewThatFits(in: .vertical) {
                fields.fixedSize(horizontal: false, vertical: true)
                ScrollView { fields.padding(.horizontal, 1) }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(height: available)
            }
            .frame(maxHeight: available)
            if let error {
                Text(ui(error)).font(Theme.sans(13)).foregroundStyle(Theme.clay)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("models.error")
            }
            HStack(spacing: 8) {
                Spacer()
                Button(ui("取消"), action: cancel)
                    .buttonStyle(OriginalLibraryButtonStyle()).keyboardShortcut(.cancelAction)
                Button(action: save) {
                    HStack(spacing: 6) {
                        if saving { ProgressView().controlSize(.mini) }
                        Text(saving ? ui("正在连接…") : direct ? ui("保存") : ui("保存并连接"))
                    }
                }
                .buttonStyle(OriginalLibraryButtonStyle(primary: true))
                .disabled(!canSave || draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                          draft.address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("models.save")
            }
        }
        .padding(24)
        .background(Theme.surface)
        .disabled(saving)
        .interactiveDismissDisabled(saving)
        .onAppear {
            if direct {
                let current = PiriSettings.shared
                if current.apiBaseURL.isEmpty && current.apiModel.isEmpty && current.apiKey.isEmpty {
                    draft.choose(.openAI, direct: true)
                } else {
                    draft = ModelEndpointDraft(
                        preset: providers.first { $0.baseURL == current.apiBaseURL } ?? .custom,
                        format: .chat, address: current.apiBaseURL, name: current.apiModel,
                        key: current.apiKey, images: current.apiSupportsImages)
                    advanced = draft.preset == .custom
                }
            }
            focused = .model
        }
        .onChange(of: draft.name) { _, _ in error = nil }
        .onChange(of: draft.address) { _, _ in error = nil }
        .onChange(of: draft.key) { _, _ in error = nil }
        .onSubmit {
            switch focused {
            case .address: focused = .model
            case .model: focused = .key
            default: save()
            }
        }
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 16) {
            field(ui("服务商")) {
                ReferenceMenuButton(accessibilityLabel: ui("服务商"), items: providers.map {
                    .init(id: $0.rawValue, title: ui($0.title), checked: draft.preset == $0)
                }, minimumWidth: 240, kind: .secondary, radius: 8, presentation: .sourceWindow, onSelect: { id in
                    guard let provider = providers.first(where: { $0.rawValue == id }), provider != draft.preset else { return }
                    draft.choose(provider, direct: direct)
                    showKey = false
                    error = nil
                    advanced = provider == .custom
                    focused = provider == .custom ? .address : .model
                }) {
                    HStack(spacing: 8) {
                        if draft.preset == .anthropic { OfficialSpark(size: 19) }
                        Text(ui(draft.preset.title))
                        Spacer()
                        CDSIcon(symbol: "CaretDown", size: 14).foregroundStyle(Theme.secondary)
                    }
                    .padding(.horizontal, 12).frame(height: 38).font(Theme.sans(14))
                }.accessibilityIdentifier("models.provider")
            }
            if draft.preset == .custom { connectionFields }
            field(ui("模型 ID")) {
                input(.model, label: ui("模型 ID")) {
                    TextField("", text: $draft.name, prompt: prompt(draft.preset.modelPlaceholder))
                        .accessibilityIdentifier("models.id")
                }
            }
            field("API Key") {
                input(.key, label: "API Key") {
                    Group {
                        if showKey { TextField("", text: $draft.key, prompt: prompt(keyPrompt)) }
                        else { SecureField("", text: $draft.key, prompt: prompt(keyPrompt)) }
                    }.accessibilityIdentifier("models.key")
                }
                Text(direct ? ui("密钥保存在 macOS 钥匙串中。") : ui("密钥保存在本机的 models.json 中。"))
                    .font(Theme.sans(12)).foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if draft.preset != .custom {
                Button {
                    withAnimation(reduced ? nil : AppMotion.panel) { advanced.toggle() }
                } label: {
                    HStack(spacing: 5) {
                        CDSIcon(symbol: "CaretRight", size: 13).rotationEffect(.degrees(advanced ? 90 : 0))
                        Text(ui("高级选项")).font(Theme.sans(13, weight: .medium))
                    }
                    .foregroundStyle(Theme.secondary).padding(.horizontal, 4).frame(height: 26)
                }
                .buttonStyle(ReferenceButtonStyle()).accessibilityIdentifier("models.advanced")
                if advanced { connectionFields }
            }
            if advanced || draft.preset == .custom {
                HStack {
                    Text(ui("支持图片输入")).font(Theme.sans(13))
                    Spacer()
                    ClawdSettingsToggle("支持图片输入", value: $draft.images)
                }
            }
        }
        .environment(\.locale, Locale(identifier: store.interfaceLocale))
    }

    private func prompt(_ value: String) -> Text {
        Text(verbatim: value).foregroundColor(Theme.quiet)
    }

    private var keyPrompt: String { local ? ui("本机服务可留空") : ui("粘贴 API Key") }

    private var connectionFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !direct {
                HStack {
                    Text(ui("接口协议")).font(Theme.sans(13, weight: .medium))
                    Spacer()
                    ReferenceMenuButton(accessibilityLabel: ui("接口协议"), items: protocols,
                                        presentation: .sourceWindow, onSelect: { id in
                        if let format = PiEndpointCatalog.Format(rawValue: id) { draft.format = format; error = nil }
                    }) {
                        HStack(spacing: 5) {
                            Text(protocolName(draft.format)).font(Theme.sans(13))
                            CDSIcon(symbol: "CaretDown", size: 12)
                        }.frame(height: 28).padding(.horizontal, 6)
                    }.accessibilityIdentifier("models.protocol")
                }
            }
            field(ui("接口地址")) {
                input(.address, label: ui("接口地址")) {
                    TextField("", text: Binding(
                        get: { draft.address }, set: { draft.editAddress($0); showKey = false }
                    ), prompt: prompt("https://api.example.com/v1")).accessibilityIdentifier("models.address")
                }
            }
        }
    }

    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(Theme.sans(13, weight: .medium))
            content()
        }
    }

    private func input<Content: View>(_ input: Input, label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 6) {
            content().textFieldStyle(.plain).font(Theme.sans(14))
                .focused($focused, equals: input).accessibilityLabel(label)
            if input == .key {
                Button { showKey.toggle(); focused = .key } label: {
                    CDSIcon(symbol: showKey ? "EyeSlash" : "Eye", size: 16)
                        .foregroundStyle(Theme.secondary).frame(width: 26, height: 26)
                }
                .buttonStyle(ReferenceButtonStyle())
                .accessibilityLabel(ui(showKey ? "隐藏密钥" : "显示密钥"))
            }
        }
        .padding(.horizontal, 11).frame(height: 38)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(
            focused == input ? Theme.text.opacity(0.6) : Theme.rail, lineWidth: focused == input ? 1.2 : 0.8))
    }

    private func save() {
        guard canSave, !saving else { return }
        do {
            if direct {
                try PiriSettings.shared.saveDirectAPI(address: draft.address, model: draft.name, key: draft.key, images: draft.images)
                store.assistant?.updateModel()
                saved(draft.name)
            } else {
                let id = try store.addPiModel(format: draft.format, address: draft.address, name: draft.name,
                                              key: draft.key, supportsImages: draft.images)
                draft.key = ""
                saved(id)
            }
        } catch let issue as RPCError {
            error = issue.message
            if issue.message.contains("Key") { focused = .key }
            else if issue.message.contains("ID") { focused = .model }
            else { advanced = true }
        } catch { self.error = "无法保存模型，请检查配置目录的写入权限。" }
    }
}
