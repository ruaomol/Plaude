import SwiftUI
import AppKit
import PiKit

/// Both tracks use the live Pi catalog. Selecting a call model writes the
/// profile revision and never changes the current conversation's model.
struct ModelConfigurationView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @ViewState private var query = ""
    @ViewState private var focus = -1
    @ViewState private var refreshing = false
    @ViewState private var folderError = false
    @ViewState private var adding = false
    @ViewState private var saving = false
    @ViewState private var addedID: String?

    private func ui(_ key: String) -> String { InterfaceLanguage.text(key, locale: store.interfaceLocale) }
    private var call: Bool { store.modelConfigurationTarget == "call" }
    private var selected: String { call ? store.companionConfiguration["callModel"].string : store.currentModelID }
    private var catalog: [ModelChoice] { call ? store.companionModelChoices(nil) : store.models }
    private var choices: [ModelChoice] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return catalog.filter { needle.isEmpty || ($0.displayName + " " + $0.id + " " + $0.detail).localizedCaseInsensitiveContains(needle) }
    }
    private var loading: Bool { refreshing || store.isConnecting || store.isLoading || store.publicPiChecking }
    private var canReload: Bool {
        !loading && store.canConfigurePiModels
    }
    private var failure: String? {
        if let addedID, !catalog.contains(where: { $0.id == addedID }) {
            return ui("模型已保存，Pi 尚未载入。请检查配置并重新连接。")
        }
        if folderError { return ui("无法打开配置目录") }
        if call, let error = store.companionSettingsError { return ui(error) }
        guard let error = store.modelCatalogError, error != "Pi 暂未返回可用模型" else { return nil }
        return ui(error)
    }

    var body: some View {
        VStack(spacing: 0) {
            if adding {
                ModelEndpointForm(canSave: canReload, saving: saving, cancel: { adding = false }) { id in
                    saving = true
                    Task {
                        await reload(reconnect: true)
                        addedID = id
                        query = ""
                        focus = catalog.firstIndex(where: { $0.id == id }) ?? -1
                        saving = false
                        adding = false
                    }
                }
            } else if !store.isConnected || catalog.isEmpty {
                if loading {
                    SparkLoadingView(size: 30, variant: .inline)
                        .frame(maxWidth: .infinity, minHeight: 292)
                } else {
                    setup
                }
            } else {
                picker
            }
        }
        .frame(width: 448)
        .background(Theme.canvas).foregroundStyle(Theme.text)
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 4) {
                if !adding && store.isConnected && catalog.isEmpty {
                    IconButton(icon: "ArrowClockwise", label: ui("重新连接")) {
                        Task { await reload(reconnect: true) }
                    }.disabled(!canReload).accessibilityIdentifier("models.reload")
                }
                IconButton(icon: "X", label: ui("关闭")) {
                    if adding { adding = false } else { dismiss() }
                }.disabled(saving).keyboardShortcut(.cancelAction)
            }.padding(14)
        }
        .interactiveDismissDisabled(saving)
        .task {
            if store.mode == .bot && !PlaudeEdition.isPublic { store.modelConfigurationTarget = "call" }
            await reload(reconnect: false)
        }
        .onDisappear { store.modelConfigurationTarget = "chat" }
    }

    private var setup: some View {
        VStack(spacing: 0) {
            OriginalIllustration(name: "connectors", size: 82)
            Text(store.isConnected ? (failure == nil ? ui("添加第一个模型") : ui("无法载入模型")) : ui("连接 Pi"))
                .font(Theme.serif(22)).accessibilityAddTraits(.isHeader).padding(.top, 14)
            if !store.isConnected || failure != nil {
                Text(setupMessage)
                    .font(Theme.sans(14)).foregroundStyle(Theme.secondary).lineSpacing(4)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 338).padding(.top, 9)
            }
            HStack(spacing: 10) {
                if store.isConnected {
                    addButton
                    folderButton(primary: false)
                } else if PlaudeEdition.isPublic {
                    Button { store.choosePublicPi() } label: {
                        action(ui("选择已有 Pi"), icon: "Folder", primary: true)
                    }.buttonStyle(ReferenceButtonStyle(kind: .primary, radius: 9)).disabled(!canReload)
                } else {
                    folderButton(primary: false)
                }
                if !store.isConnected { reconnectButton(primary: !PlaudeEdition.isPublic) }
            }.padding(.top, 22)
        }
        .padding(.horizontal, 28).padding(.top, 35).padding(.bottom, 36)
        .frame(maxWidth: .infinity)
    }

    private var setupMessage: String {
        if folderError { return ui("无法打开配置目录") }
        if !store.isConnected {
            return PlaudeEdition.isPublic
                ? ui("请重新连接，或选择本机已安装的 Pi。")
                : ui("确认已安装 Pi 后重新连接，即可选择聊天和通话模型。")
        }
        return failure ?? ""
    }

    private var picker: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(ui("选择模型")).font(Theme.serif(21)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if loading || store.companionSettingsBusy { SparkLoadingView(size: 18, variant: .inline) }
                if store.mode != .bot || PlaudeEdition.isPublic {
                    SettingsSegments(selection: $store.modelConfigurationTarget, options: [
                        .init(value: "chat", title: "聊天"), .init(value: "call", title: "通话")
                    ]).environment(\.locale, Locale(identifier: store.interfaceLocale))
                        .disabled(store.companionSettingsBusy || loading)
                }
            }.padding(.leading, 22).padding(.trailing, 56).frame(height: 60)
            OriginalLibrarySearchField(placeholder: ui("搜索模型"), text: $query, hideCloseWhenEmpty: true) {
                if query.isEmpty { dismiss() } else { query = "" }
            }
            .padding(.horizontal, 18).padding(.bottom, 8)
            .onKeyPress(.downArrow) { focus = min(focus + 1, choices.count - 1); return .handled }
            .onKeyPress(.upArrow) { focus = max(0, focus - 1); return .handled }
            .onSubmit { if !choices.isEmpty { choose(choices.indices.contains(focus) ? choices[focus] : choices[0]) } }
            .onChange(of: query) { _, _ in focus = -1 }
            .onChange(of: call) { _, _ in query = ""; focus = -1 }
            if let failure {
                Text(failure).font(Theme.sans(13)).foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 22).padding(.vertical, 6)
            }
            modelList
            Rectangle().fill(Theme.border).frame(height: 0.6)
            HStack(spacing: 6) {
                folderButton(primary: false)
                Spacer()
                reconnectButton(primary: false)
                addButton
            }.padding(.horizontal, 10).frame(height: 52)
        }
    }

    private var modelList: some View {
        let rows = choices
        return ScrollViewReader { scroller in
            ScrollView {
                LazyVStack(spacing: 2) {
                    if rows.isEmpty {
                        OriginalLibraryNoMatches(message: ui("没有匹配的结果")) { query = "" }
                    }
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, model in
                        ModelOption(model: model, selected: model.id == selected, detail: true,
                                    compact: false, focused: index == focus) { choose(model) }
                            .id(index).accessibilityIdentifier("models.option." + model.id)
                    }
                }.padding(.horizontal, 10).padding(.vertical, 4)
            }
            .disabled(store.busy || !store.isConnected || (call && store.companionSettingsBusy))
            .onAppear { if focus >= 0 { scroller.scrollTo(focus) } }
            .onChange(of: focus) { _, index in scroller.scrollTo(max(0, index)) }
            .onChange(of: call) { _, _ in scroller.scrollTo(0, anchor: .top) }
        }
        .frame(height: CGFloat(min(6, max(3, catalog.count))) * 52 + 12)

    }

    private func action(_ label: String, icon: String, primary: Bool) -> some View {
        HStack(spacing: 6) {
            CDSIcon(symbol: icon, size: 15)
            Text(label).font(Theme.sans(13, weight: .medium)).lineLimit(1)
        }
        .foregroundStyle(primary ? Theme.canvas : Theme.text)
        .padding(.horizontal, 12).frame(height: 35)
    }
    private var addButton: some View {
        Button { adding = true } label: {
            action(ui("添加模型"), icon: "Plus", primary: true)
        }.buttonStyle(ReferenceButtonStyle(kind: .primary, radius: 9))
            .disabled(!canReload).accessibilityIdentifier("models.add")
    }
    private func folderButton(primary: Bool) -> some View {
        Button {
            do {
                try PiRuntime.prepareDirectories()
                try FileManager.default.createDirectory(at: PiRuntime.agentDirectory, withIntermediateDirectories: true)
                folderError = !NSWorkspace.shared.open(PiRuntime.agentDirectory)
            } catch { folderError = true }
        } label: { action(ui("打开配置目录"), icon: "Folder", primary: primary) }
            .buttonStyle(ReferenceButtonStyle(kind: primary ? .primary : catalog.isEmpty ? .secondary : .ghost, radius: 9))
            .accessibilityIdentifier("models.folder")
    }
    private func reconnectButton(primary: Bool) -> some View {
        Button { Task { await reload(reconnect: true) } } label: {
            action(ui("重新连接"), icon: "ArrowClockwise", primary: primary)
        }
        .buttonStyle(ReferenceButtonStyle(kind: primary ? .primary : .ghost, radius: 9))
        .disabled(!canReload).accessibilityIdentifier("models.reload")
    }
    private func reload(reconnect: Bool) async {
        guard !refreshing, !reconnect || canReload else { return }
        refreshing = true; folderError = false; addedID = nil
        defer { refreshing = false }
        if reconnect {
            if PlaudeEdition.isPublic { await store.reloadPublicModels(); return }
            await store.connect()
        }
        guard store.isConnected, !Task.isCancelled else { return }
        await store.prepareModelPicker()
        await store.refreshCompanionConfiguration()
        if !PlaudeEdition.isPublic || store.mode == .bot { await store.refreshCompanionModels() }
    }

    private func choose(_ model: ModelChoice) {
        guard store.isConnected, !store.busy, !refreshing, catalog.contains(where: { $0.id == model.id }) else { return }
        let owner = store.profile, forCall = call
        Task {
            if forCall {
                guard await store.saveCompanionConfiguration(["callModel": .string(model.id)]),
                      store.companionConfiguration["callModel"] == .string(model.id) else { return }
            } else {
                await store.selectModel(model)
                guard store.modelCatalogError == nil, store.currentModelID == model.id else { return }
            }
            if owner == store.profile && forCall == call { dismiss() }
        }
    }
}

private struct ModelEndpointForm: View {
    @EnvironmentObject private var store: AppStore
    @ViewState private var format = PiEndpointCatalog.Format.chat.rawValue
    @ViewState private var address = ""
    @ViewState private var name = ""
    @ViewState private var key = ""
    @ViewState private var error: String?
    @FocusState private var focused: Input?
    enum Input { case address, model, key }
    let canSave: Bool
    let saving: Bool
    let cancel: () -> Void
    let saved: (String) -> Void

    private func ui(_ key: String) -> String { InterfaceLanguage.text(key, locale: store.interfaceLocale) }
    private var endpoint: String { format == PiEndpointCatalog.Format.messages.rawValue ? "https://api.anthropic.com" : "https://api.openai.com/v1" }
    private func field<Content: View>(_ label: String, _ input: Input, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(label).font(Theme.sans(13, weight: .medium))
            content().textFieldStyle(.plain).font(Theme.sans(14))
                .focused($focused, equals: input).accessibilityLabel(label)
                .padding(.horizontal, 12).frame(height: 38)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(focused == input ? Theme.clay : Theme.border))
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(ui("添加模型")).font(Theme.serif(22)).accessibilityAddTraits(.isHeader)
            SettingsSegments(selection: $format, options: [
                .init(value: PiEndpointCatalog.Format.chat.rawValue, title: "OpenAI 兼容"),
                .init(value: PiEndpointCatalog.Format.responses.rawValue, title: "Responses"),
                .init(value: PiEndpointCatalog.Format.messages.rawValue, title: "Anthropic")
            ]).environment(\.locale, Locale(identifier: store.interfaceLocale))
            field(ui("接口地址"), .address) {
                TextField(endpoint, text: $address).accessibilityIdentifier("models.address")
            }
            field(ui("模型 ID"), .model) {
                TextField("model-id", text: $name).accessibilityIdentifier("models.id")
            }
            field("API Key", .key) {
                SecureField(ui("本机服务可留空"), text: $key).accessibilityIdentifier("models.key")
                    .help(ui("密钥保存在本机的 models.json 中。"))
            }
            if let error {
                Text(ui(error)).font(Theme.sans(13)).foregroundStyle(Theme.clay)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Spacer()
                Button(action: cancel) {
                    Text(ui("取消")).padding(.horizontal, 14).frame(height: 34)
                }.buttonStyle(ReferenceButtonStyle(kind: .secondary, radius: 9))
                Button(action: save) {
                    Text(saving ? ui("正在连接…") : ui("保存并连接")).foregroundStyle(Theme.canvas)
                        .padding(.horizontal, 14).frame(height: 34)
                }.buttonStyle(ReferenceButtonStyle(kind: .primary, radius: 9))
                    .disabled(!canSave || address.isEmpty || name.isEmpty).accessibilityIdentifier("models.save")
            }.font(Theme.sans(13, weight: .medium)).padding(.top, 4)
        }
        .padding(24).disabled(saving).onAppear { focused = .address }
        .onSubmit {
            switch focused {
            case .address: focused = .model
            case .model: focused = .key
            default: save()
            }
        }
    }
    private func save() {
        guard canSave, !saving, let api = PiEndpointCatalog.Format(rawValue: format) else { return }
        do {
            let id = try store.addPiModel(format: api, address: address, name: name, key: key)
            key = ""; error = nil
            saved(id)
        } catch let issue as RPCError { error = issue.message }
        catch { self.error = "无法保存模型，请检查配置目录的写入权限。" }
    }
}
