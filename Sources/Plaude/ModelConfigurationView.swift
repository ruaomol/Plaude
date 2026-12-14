import SwiftUI
import AppKit
import PiKit
import PiriAssistant

/// Unified Claude-styled model manager for Chat/Code, Cuet assistant, and Duet/Bot voice.
/// Selecting a Cuet or voice model writes its own owner and never mutates the active chat session.
struct ModelConfigurationView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var cuetSettings = PiriSettings.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.plaudeReduceMotion) private var reduced
    @ViewState private var query = ""
    @ViewState private var focus = -1
    @ViewState private var refreshing = false
    @ViewState private var folderError = false
    @Environment(\.plaudeWindowSize) private var window
    @ViewState private var adding = false
    @ViewState private var direct = false
    @ViewState private var confirmingRemoval: PiEndpointCatalog.CustomModel?
    @ViewState private var saving = false
    @ViewState private var removingID: String?
    @ViewState private var removeError: String?
    @ViewState private var addedID: String?
    @ViewState private var customModels: [PiEndpointCatalog.CustomModel] = []

    private func ui(_ key: String) -> String { InterfaceLanguage.text(key, locale: store.interfaceLocale) }
    private var target: String { store.modelConfigurationTarget }
    private var isCall: Bool { target == "call" }
    private var isCuet: Bool { target == "cuet" }
    private var selected: String {
        if isCuet { return cuetSettings.backend == .pi ? cuetSettings.piModel : "" }
        if isCall { return store.companionConfiguration["callModel"].string }
        return store.currentModelID
    }
    private var catalog: [ModelChoice] {
        (isCall || isCuet) ? store.companionModelChoices(nil) : store.models
    }
    private var choices: [ModelChoice] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var seen = Set<String>()
        return catalog.filter { !$0.id.isEmpty && seen.insert($0.id).inserted }.filter {
            needle.isEmpty || ($0.displayName + " " + $0.id + " " + $0.detail).localizedCaseInsensitiveContains(needle)
        }
    }
    private var customByID: [String: PiEndpointCatalog.CustomModel] {
        Dictionary(uniqueKeysWithValues: customModels.map { ($0.id, $0) })
    }
    private var loading: Bool { refreshing || store.isConnecting || store.isLoading || store.publicPiChecking }
    private var canReload: Bool { !loading && store.canConfigurePiModels }
    private var subtitle: String {
        if isCuet { return ui("选择 Pi 模型，或为 Cuet 设置独立接口。") }
        if isCall { return ui("用于 Duet 和 Bot 通话。") }
        return ui("用于聊天和 Code。")
    }
    private var failure: String? {
        if let removeError { return ui(removeError) }
        if let addedID, !catalog.contains(where: { $0.id == addedID }) {
            return ui("模型已保存，Pi 尚未载入。请检查配置并重新连接。")
        }
        if folderError { return ui("无法打开配置目录") }
        if isCall, let error = store.companionSettingsError { return ui(error) }
        guard let error = store.modelCatalogError, error != "Pi 暂未返回可用模型" else { return nil }
        return ui(error)
    }

    var body: some View {
        VStack(spacing: 0) {
            if direct {
                ModelEndpointEditor(direct: true, canSave: true, saving: false, cancel: { direct = false }) { _ in dismiss() }
            } else if adding || store.startWithEndpointEditor {
                addSheet
            } else if !store.isConnected || catalog.isEmpty {
                if loading {
                    VStack(spacing: 12) {
                        SparkLoadingView(size: 30, variant: .inline)
                        Text(ui("正在读取可用模型…"))
                            .font(Theme.sans(13))
                            .foregroundStyle(Theme.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 280)
                } else {
                    emptySetup
                }
            } else {
                catalogPicker
            }
        }
        .frame(width: min(480, max(320, window.width - 40)))
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.canvas)
        .foregroundStyle(Theme.text)
        .overlay(alignment: .topTrailing) {
            if !adding && !direct && !store.startWithEndpointEditor {
                HStack(spacing: 4) {
                    if store.isConnected && catalog.isEmpty {
                        IconButton(icon: "ArrowClockwise", label: ui("重新连接")) {
                            Task { await reload(reconnect: true) }
                        }.disabled(!canReload).accessibilityIdentifier("models.reload")
                    }
                    IconButton(icon: "X", label: ui("关闭")) {
                        dismiss()
                    }.disabled(saving).keyboardShortcut(.cancelAction)
                }.padding(14)
            }
        }
        .alert(ui("删除模型？"), isPresented: Binding(get: { confirmingRemoval != nil }, set: {
            if !$0 { confirmingRemoval = nil }
        }), presenting: confirmingRemoval) { entry in
            Button(ui("删除"), role: .destructive) { remove(entry) }
            Button(ui("取消"), role: .cancel) {}
        } message: { entry in
            Text(entry.model + " · " + entry.provider + "\n" + ui("使用此模型的会话需要重新选择模型。"))
        }
        .interactiveDismissDisabled(saving)
        .task {
            if store.mode == .bot && !PlaudeEdition.isPublic && store.modelConfigurationTarget == "chat" {
                store.modelConfigurationTarget = "call"
            }
            refreshCustomModels()
            if !store.startWithEndpointEditor { await reload(reconnect: false) }
        }
        .onDisappear { store.modelConfigurationTarget = "chat"; store.startWithEndpointEditor = false }
    }

    private var addSheet: some View {
        ModelEndpointEditor(direct: false, canSave: canReload, saving: saving, cancel: {
            if store.startWithEndpointEditor { dismiss() } else { adding = false }
        }) { id in
            let owner = store.profile, destination = target
            saving = true
            Task { @MainActor in
                defer { saving = false }
                await reload(reconnect: true)
                guard owner == store.profile, destination == target, !Task.isCancelled else { return }
                addedID = id
                query = ""
                focus = catalog.firstIndex(where: { $0.id == id }) ?? -1
                if let matched = catalog.first(where: { $0.id == id }) {
                    await applySelection(matched, closeAfter: store.startWithEndpointEditor)
                }
                store.startWithEndpointEditor = false
                adding = false
            }
        }
    }

    private var directButton: some View {
        Button { direct = true } label: {
            Text(ui("独立接口")).font(Theme.sans(13)).foregroundStyle(Theme.secondary)
                .padding(.horizontal, 8).frame(height: 32)
        }
        .buttonStyle(ReferenceButtonStyle())
        .accessibilityIdentifier("models.cuet.api")
    }

    private var emptySetup: some View {
        VStack(spacing: 0) {
            OriginalIllustration(name: "connectors", size: 74)
            Text(store.isConnected ? (failure == nil ? ui("添加第一个模型") : ui("无法载入模型")) : ui("连接 Pi"))
                .font(Theme.serif(23))
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 14)
            Text(setupMessage)
                .font(Theme.sans(13.5))
                .foregroundStyle(Theme.secondary)
                .lineSpacing(4)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 380)
                .padding(.top, 8)

            HStack(spacing: 10) {
                if store.isConnected {
                    addButton(label: ui("添加模型"))
                    folderButton(primary: false)
                } else if PlaudeEdition.isPublic {
                    Button { store.choosePublicPi() } label: {
                        action(ui("选择已有 Pi"), icon: "Folder", primary: true)
                    }.buttonStyle(ReferenceButtonStyle(kind: .primary, radius: 9)).disabled(!canReload)
                } else {
                    folderButton(primary: false)
                }
                if !store.isConnected { reconnectButton(primary: !PlaudeEdition.isPublic) }
            }
            .padding(.top, 22)
            if isCuet { directButton.padding(.top, 8) }
        }
        .padding(.horizontal, 28)
        .padding(.top, 34)
        .padding(.bottom, 34)
        .frame(maxWidth: .infinity)
    }

    private var setupMessage: String {
        if folderError { return ui("无法打开配置目录") }
        if !store.isConnected {
            return PlaudeEdition.isPublic
                ? ui("请重新连接，或选择本机已安装的 Pi。")
                : ui("确认已安装 Pi 后重新连接，即可选择对话、Cuet 与语音模型。")
        }
        return failure ?? ui("连接自己的 API Key 或本机模型，配置仅保存在本机。")
    }

    private var catalogPicker: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text(ui("模型配置")).font(Theme.serif(23)).accessibilityAddTraits(.isHeader)
                if loading || store.companionSettingsBusy { SparkLoadingView(size: 16, variant: .inline) }
            }
            .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 18)
            HStack {
                if store.mode != .bot || PlaudeEdition.isPublic {
                    SettingsSegments(selection: $store.modelConfigurationTarget, options: [
                        .init(value: "chat", title: "聊天"),
                        .init(value: "cuet", title: "Cuet"),
                        .init(value: "call", title: "语音")
                    ])
                    .environment(\.locale, Locale(identifier: store.interfaceLocale))
                    .disabled(store.companionSettingsBusy || loading)
                }
                Spacer()
                if isCuet { directButton }
            }
            .padding(.horizontal, 22)
            Text(isCuet && cuetSettings.backend == .openAI
                 ? ui("正在使用独立接口") + " · " + cuetSettings.apiModel : subtitle)
                .font(Theme.sans(13)).foregroundStyle(Theme.secondary)
                .lineLimit(2).padding(.horizontal, 24).padding(.vertical, 12)

            OriginalLibrarySearchField(placeholder: ui("搜索模型或服务商"), text: $query, hideCloseWhenEmpty: true) {
                if query.isEmpty { dismiss() } else { query = "" }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 10)
            .onKeyPress(.downArrow) { focus = min(focus + 1, choices.count - 1); return .handled }
            .onKeyPress(.upArrow) { focus = max(0, focus - 1); return .handled }
            .onSubmit { if !choices.isEmpty { choose(choices.indices.contains(focus) ? choices[focus] : choices[0]) } }
            .onChange(of: query) { _, _ in focus = -1 }
            .onChange(of: target) { _, _ in query = ""; focus = -1; addedID = nil; removeError = nil }

            if let failure {
                HStack(spacing: 7) {
                    CDSIcon(symbol: "WarningCircle", size: 14).foregroundStyle(Theme.clay)
                    Text(failure)
                        .font(Theme.sans(12.5))
                        .foregroundStyle(Theme.clay)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.softClay.opacity(0.45), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
            }

            modelList
                .padding(.horizontal, 12)
                .padding(.bottom, 12)

            Rectangle().fill(Theme.border.opacity(0.7)).frame(height: 0.5)

            HStack(spacing: 6) {
                folderButton(primary: false)
                reconnectButton(primary: false)
                Spacer()
                addButton(label: ui("添加模型"))
            }
            .padding(.horizontal, 16)
            .frame(height: 54)
        }
    }

    private var modelList: some View {
        let rows = choices
        let rowCount = rows.count + (isCuet && query.isEmpty ? 1 : 0)
        return ScrollViewReader { scroller in
            ScrollView {
                LazyVStack(spacing: 2) {
                    if isCuet && query.isEmpty {
                        cuetAutoRow.id(-1)
                    }
                    if rows.isEmpty {
                        OriginalLibraryNoMatches(message: ui("没有匹配的结果")) { query = "" }
                    }
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, model in
                        let custom = customByID[model.id]
                        HStack(spacing: 4) {
                            ModelOption(model: display(model), selected: model.id == selected, detail: true,
                                        compact: false, focused: index == focus) { choose(model) }
                                .accessibilityIdentifier("models.option." + model.id)
                            if let custom {
                                IconButton(icon: "Trash", label: ui("删除")) { confirmingRemoval = custom }
                                    .disabled(!canReload || removingID != nil)
                                    .accessibilityIdentifier("models.remove." + model.id)
                            }
                        }
                        .id(index)
                    }
                }
                .padding(6)
            }
            .disabled(store.busy || !store.isConnected || (isCall && store.companionSettingsBusy))
            .onAppear { if focus >= 0 { scroller.scrollTo(focus) } }
            .onChange(of: focus) { _, index in scroller.scrollTo(max(0, index)) }
            .onChange(of: target) { _, _ in scroller.scrollTo(isCuet ? -1 : 0, anchor: .top) }
        }
        .frame(height: min(CGFloat(min(5, max(3, rowCount))) * 52 + 12, max(110, window.height - 320)))
    }

    private func display(_ model: ModelChoice) -> ModelChoice {
        var row = model
        if row.detail.isEmpty { row.description = String(row.id.prefix { $0 != ":" }) }
        if row.supportsImages == true { row.description += " • " + ui("视觉") }
        return row
    }

    private var cuetAutoRow: some View {
        let isAuto = cuetSettings.backend == .pi && cuetSettings.piModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let activeChat = store.activeWorkspaceModelLabel
        return Button {
            store.configureCuetPi(model: "")
            dismiss()
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(ui("自动（跟随聊天模型）"))
                        .font(Theme.sans(13.5, weight: isAuto ? .medium : .regular))
                        .foregroundStyle(Theme.text)
                    Text(activeChat.isEmpty ? ui("按当前已选聊天模型自动路由") : ui("当前跟随") + " · " + activeChat)
                        .font(Theme.sans(11.5))
                        .foregroundStyle(Theme.quiet)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                CDSIcon(symbol: "Check", size: 17)
                    .foregroundStyle(Theme.clay)
                    .opacity(isAuto ? 1 : 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(ReferenceButtonStyle(radius: 8))
        .accessibilityIdentifier("models.option.cuet.auto")
    }

    private func action(_ label: String, icon: String, primary: Bool) -> some View {
        HStack(spacing: 6) {
            CDSIcon(symbol: icon, size: 14)
            Text(label).font(Theme.sans(13, weight: .medium)).lineLimit(1)
        }
        .foregroundStyle(primary ? Theme.canvas : Theme.text)
        .padding(.horizontal, 12).frame(height: 34)
    }
    private func addButton(label: String) -> some View {
        Button { adding = true; removeError = nil } label: {
            action(label, icon: "Add", primary: true)
        }
        .buttonStyle(ReferenceButtonStyle(kind: .primary, radius: 9))
        .disabled(!canReload)
        .accessibilityIdentifier("models.add")
    }
    private func folderButton(primary: Bool) -> some View {
        Button {
            do {
                try PiRuntime.prepareDirectories()
                try FileManager.default.createDirectory(at: PiRuntime.agentDirectory, withIntermediateDirectories: true)
                folderError = !NSWorkspace.shared.open(PiRuntime.agentDirectory)
            } catch { folderError = true }
        } label: { action(ui("配置目录"), icon: "Folder", primary: primary) }
            .buttonStyle(ReferenceButtonStyle(kind: primary ? .primary : catalog.isEmpty ? .secondary : .ghost, radius: 9))
            .accessibilityIdentifier("models.folder")
    }
    private func reconnectButton(primary: Bool) -> some View {
        Button { Task { await reload(reconnect: true) } } label: {
            action(ui("重新连接"), icon: "ArrowClockwise", primary: primary)
        }
        .buttonStyle(ReferenceButtonStyle(kind: primary ? .primary : .ghost, radius: 9))
        .disabled(!canReload)
        .accessibilityIdentifier("models.reload")
    }

    private func refreshCustomModels() {
        customModels = PiEndpointCatalog.listCustomModels()
    }

    private func reload(reconnect: Bool) async {
        guard !refreshing, !reconnect || canReload else { return }
        refreshing = true; folderError = false; addedID = nil; removeError = nil
        defer { refreshing = false }
        if reconnect {
            if PlaudeEdition.isPublic { await store.reloadPublicModels(); refreshCustomModels(); return }
            await store.connect()
        }
        guard store.isConnected, !Task.isCancelled else { return }
        await store.prepareModelPicker()
        await store.refreshCompanionConfiguration()
        if !PlaudeEdition.isPublic || store.mode == .bot || isCuet { await store.refreshCompanionModels() }
        refreshCustomModels()
    }

    private func choose(_ model: ModelChoice) {
        guard store.isConnected, !store.busy, !refreshing, catalog.contains(where: { $0.id == model.id }) else { return }
        Task { await applySelection(model, closeAfter: true) }
    }

    private func applySelection(_ model: ModelChoice, closeAfter: Bool) async {
        let owner = store.profile, currentTarget = target
        if currentTarget == "cuet" {
            store.configureCuetPi(model: model.id)
            if closeAfter, owner == store.profile && currentTarget == target { dismiss() }
            return
        }
        if currentTarget == "call" {
            guard await store.saveCompanionConfiguration(["callModel": .string(model.id)]),
                  store.companionConfiguration["callModel"] == .string(model.id) else { return }
        } else {
            await store.selectModel(model)
            guard store.modelCatalogError == nil, store.currentModelID == model.id else { return }
        }
        if closeAfter, owner == store.profile && currentTarget == target { dismiss() }
    }

    private func remove(_ entry: PiEndpointCatalog.CustomModel) {
        guard canReload, removingID == nil else { return }
        removingID = entry.id
        removeError = nil
        do {
            try store.removePiModel(entry)
            if PiRuntime.publicChatSelection == entry.id { PiRuntime.publicChatSelection = "" }
            if cuetSettings.piModel == entry.id { cuetSettings.piModel = ""; store.assistant?.updateModel() }
            if cuetSettings.complexModel == entry.id { cuetSettings.complexModel = ""; store.assistant?.updateModel() }
            Task {
                await reload(reconnect: true)
                refreshCustomModels()
                removingID = nil
            }
        } catch let issue as RPCError {
            removeError = issue.message
            removingID = nil
        } catch {
            removeError = "无法删除该模型，请检查配置目录权限。"
            removingID = nil
        }
    }
}
