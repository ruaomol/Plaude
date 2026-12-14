import AppKit
import SwiftUI
import PiKit
import PiriAssistant

/// Only the public app mounts the guide. The composer must not compete
/// for first responder while the model sheet is open.
struct PublicSetupGate: ViewModifier {
    let isPublic: Bool
    @EnvironmentObject private var store: AppStore
    @AppStorage("plaude.public.setup.finished.v1") private var finished = false
    @Environment(\.plaudeReduceMotion) private var reduced

    func body(content: Content) -> some View {
        if isPublic && (!finished || store.showPublicSetupGuide) {
            PublicSetupView {
                withAnimation(reduced ? nil : AppMotion.panel) {
                    finished = true
                    store.showPublicSetupGuide = false
                }
            }
        } else { content }
    }
}

struct PublicSetupView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var settings = PiriSettings.shared
    @Environment(\.plaudeReduceMotion) private var reduced
    @ViewState private var cuet = false
    @ViewState private var configuringChat = false
    @ViewState private var editingAPI = false
    let finish: () -> Void

    private func ui(_ key: String) -> String { InterfaceLanguage.text(key, locale: store.interfaceLocale) }
    private var loading: Bool { store.publicPiChecking || store.isConnecting || store.isStarting }
    private var bundled: Bool { FileManager.default.isExecutableFile(atPath: PiRuntime.bundledPublicPi.path) }
    private var missingPi: Bool { !store.isConnected && !loading }
    private var cuetModel: String {
        if settings.backend == .openAI { return settings.directAPIReady ? settings.apiModel : ui("尚未配置") }
        if settings.piModel.isEmpty { return ui("跟随聊天模型") }
        return store.companionModelChoices(nil).first { $0.id == settings.piModel }?.displayName
            ?? ui("当前 Pi 列表中没有已选模型。")
    }

    var body: some View {
        GeometryReader { window in
            ScrollView {
                VStack(spacing: 0) {
                    HStack {
                        if cuet {
                            IconButton(icon: "CaretLeft", label: ui("返回")) { move(false) }
                                .accessibilityIdentifier("public.setup.back")
                        }
                        Spacer()
                        if !cuet {
                            Button(ui("稍后设置"), action: finish)
                                .font(Theme.sans(13)).foregroundStyle(Theme.secondary)
                                .buttonStyle(ReferenceButtonStyle())
                                .accessibilityIdentifier("public.setup.skip")
                        }
                    }.frame(height: 32)
                    Spacer(minLength: 20)
                    VStack(spacing: 24) {
                        if cuet { assistant } else { welcome }
                    }
                    .frame(maxWidth: 368)
                    .id(cuet)
                    .transition(reduced ? .identity : .opacity.combined(with: .offset(y: 6)))
                    Spacer(minLength: 26)
                    if !cuet { runtime } else { Color.clear.frame(height: 32) }
                }
                .padding(.horizontal, 26).padding(.top, 38).padding(.bottom, 24)
                .frame(maxWidth: .infinity, minHeight: window.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(Theme.canvas)
            .overlay(alignment: .top) { WindowDragArea(preservesResizeEdges: true).frame(height: 32) }
        }
        .foregroundStyle(Theme.text)
        .environment(\.locale, Locale(identifier: store.interfaceLocale))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("public.setup")
        .onChange(of: store.showModelCLI) { _, shown in
            guard !shown else { return }
            store.startWithEndpointEditor = false
            if configuringChat && store.publicChatModelReady { move(true) }
            configuringChat = false
        }
        .sheet(isPresented: $editingAPI) {
            ModelEndpointEditor(direct: true, canSave: true, saving: false,
                                cancel: { editingAPI = false }) { _ in editingAPI = false }
                .environmentObject(store).frame(width: 460)
        }
    }

    @ViewBuilder private var welcome: some View {
        VStack(spacing: 18) {
            OfficialSpark(size: 52).launchDestination()
            VStack(spacing: 10) {
                Text(ui("欢迎使用 Plaude")).font(Theme.serif(32)).accessibilityAddTraits(.isHeader)
                Text(welcomeDetail)
                    .font(Theme.sans(15)).foregroundStyle(Theme.secondary).lineSpacing(3)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
        }.launchReveal(.greeting)
        VStack(spacing: 10) {
            if missingPi {
                primary(bundled ? ui("使用随附 Pi") : ui("选择已有 Pi"), id: "pi") {
                    if bundled { Task { await store.useBundledPublicPi() } }
                    else { store.choosePublicPi() }
                }
                if !bundled {
                    Button(ui("安装指引")) {
                        if let url = URL(string: "https://docs.pi.dev/latest/quickstart") { NSWorkspace.shared.open(url) }
                    }.buttonStyle(OriginalLibraryButtonStyle()).accessibilityIdentifier("public.setup.install")
                }
            } else {
                primary(loading ? ui("正在连接…") : store.publicChatModelReady ? ui("继续") : ui("连接聊天模型"), id: "chat") {
                    if store.publicChatModelReady { move(true) }
                    else { openModels("chat") }
                }.disabled(loading || !store.isConnected)
                if store.publicChatModelReady {
                    link(store.activeWorkspaceModelLabel, icon: "CaretDown", id: "change") { openModels("chat") }
                }
            }
        }
        .frame(maxWidth: 286).launchReveal(.composer)
    }

    private var welcomeDetail: String {
        if missingPi {
            return store.publicPiReady || bundled || PiRuntime.selectedPublicPi != nil
                ? ui("无法连接 Pi，请重试或选择其他版本。")
                : ui("选择本机的 Pi 运行环境，再连接聊天模型。")
        }
        return store.publicChatModelReady ? ui("聊天模型已就绪。") : ui("连接自己的模型，开始聊天、写作或编程。")
    }

    private var runtime: some View {
        VStack(spacing: 8) {
            if store.publicPiError != nil && store.isConnected {
                Text(ui("无法使用所选 Pi，已保留当前连接。"))
                    .font(Theme.sans(12)).foregroundStyle(Theme.clay)
            }
            HStack(spacing: 12) {
                if store.isConnected && !store.publicPiVersion.isEmpty {
                    Text(verbatim: "Pi " + store.publicPiVersion.replacingOccurrences(of: #"(?i)^pi\s+"#, with: "", options: .regularExpression))
                        .font(Theme.sans(12)).foregroundStyle(Theme.quiet)
                }
                if store.isConnected || bundled {
                    link(ui("选择已有 Pi"), icon: "Folder", id: "choose") { store.choosePublicPi() }
                }
                if !missingPi && bundled && PiRuntime.selectedPublicPi != nil {
                    link(ui("使用随附 Pi"), icon: "ArrowClockwise", id: "reset") { Task { await store.useBundledPublicPi() } }
                } else if missingPi && PiRuntime.selectedPublicPi != nil {
                    link(ui("重新连接"), icon: "ArrowClockwise", id: "retry") { Task { await store.reloadPublicModels() } }
                }
            }.disabled(loading || !store.canConfigurePiModels)
        }
    }

    @ViewBuilder private var assistant: some View {
        VStack(spacing: 8) {
            CallDuetInk(activity: .listening, reduced: reduced).frame(width: 108, height: 76)
            Text(ui("认识 Cuet")).font(Theme.serif(30)).accessibilityAddTraits(.isHeader)
            Text(ui("在任何应用里划词、圈选，或直接和 Cuet 说话。"))
                .font(Theme.sans(14)).foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        VStack(spacing: 0) {
            HStack {
                Text(ui("全局快捷键"))
                Spacer()
                Text(ui("⌥ 空格 · 双击右 ⌘")).foregroundStyle(Theme.secondary)
                ClawdSettingsToggle("全局快捷键", value: $settings.hotKeyEnabled)
                    .accessibilityIdentifier("public.setup.hotkey")
            }.frame(minHeight: 48)
            Rectangle().fill(Theme.border).frame(height: 1)
            HStack {
                Text(ui("模型"))
                Spacer()
                link(cuetModel, icon: "CaretDown", id: "cuet") { openModels("cuet") }
            }.frame(minHeight: 48)
            Rectangle().fill(Theme.border).frame(height: 1)
            HStack {
                Text(ui("OpenAI 兼容 API"))
                Spacer()
                link(ui(settings.backend == .openAI ? "编辑接口" : "独立接口"), icon: "CaretRight", id: "api") { editingAPI = true }
            }.frame(minHeight: 48)
        }
        .font(Theme.sans(14))
        primary(ui("开始使用"), id: "finish", action: finish).frame(maxWidth: 286)
    }

    private func move(_ next: Bool) {
        withAnimation(reduced ? nil : AppMotion.panel) { cuet = next }
    }

    private func openModels(_ target: String) {
        configuringChat = target == "chat"
        store.modelConfigurationTarget = target
        store.startWithEndpointEditor = configuringChat && store.isConnected && store.models.isEmpty && !store.busy
        store.showModelCLI = true
    }

    private func link(_ text: String, icon: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(verbatim: text).lineLimit(1).truncationMode(.middle)
                CDSIcon(symbol: icon, size: 13)
            }
            .font(Theme.sans(13)).foregroundStyle(Theme.secondary).padding(.horizontal, 6).frame(height: 32)
        }.buttonStyle(ReferenceButtonStyle()).accessibilityIdentifier("public.setup." + id)
    }

    private func primary(_ text: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: text).font(Theme.sans(15, weight: .medium)).foregroundStyle(Theme.canvas)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(ReferenceButtonStyle(kind: .primary, radius: 10))
        .keyboardShortcut(.defaultAction)
        .accessibilityIdentifier("public.setup." + id)
    }
}
