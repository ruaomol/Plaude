import PiriAssistant
import Combine
import SwiftUI
import AppKit
import PiKit
import UniformTypeIdentifiers

struct PlaudeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var store = AppStore()
    @StateObject private var preferences = InterfacePreferences()
    private func ui(_ key:String)->String { InterfaceLanguage.text(key,locale:store.interfaceLocale) }
    var body: some Scene {
        WindowGroup {
            AppLaunchPresentation(stage: store.startupStage, playSound: { cue in
                preferences.applyInterfaceAudio()
                ClaudeUIAudio.shared.playStartupStage(cue)
            }) {
                RootView()
            }
                .environmentObject(store).environmentObject(preferences)
                .environment(\.locale, Locale(identifier: store.interfaceLocale))
                .environment(\.plaudeReduceMotion, preferences.motion == "reduced")
                .frame(minWidth: 760, minHeight: 540)
                .background(WindowConfiguration())
                .preferredColorScheme(preferences.colorScheme)
                .task { preferences.applyAppearance(); preferences.applyInterfaceAudio(); store.start(); delegate.install(store: store, preferences: preferences) }
        }
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unifiedCompact)
        .defaultSize(width: 1240, height: 820)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button(ui("关于 Pi")) { store.openPiAbout() }
            }
            CommandGroup(replacing: .newItem) {
                Button(ui("New Chat")) { store.requestNewConversation(.chat) }.keyboardShortcut("n").disabled(store.busy || store.hasBlockingDialog)
                Button(ui("New Code Session")) { store.requestNewConversation(.code) }.keyboardShortcut("n", modifiers: [.command, .shift]).disabled(store.busy || store.hasBlockingDialog)
                Button(ui("Open Folder…")) { store.chooseWorkspace() }.keyboardShortcut("o").disabled(store.busy || store.hasBlockingDialog)
                Button(ui("打开 Markdown…")) { delegate.chooseMarkdownDocument() }.disabled(store.hasBlockingDialog)
            }
            CommandGroup(replacing: .appSettings) {
                Button(ui("设置…")) { store.openSettings() }.keyboardShortcut(",").disabled(store.isStarting || store.hasBlockingDialog)
            }
            CommandGroup(after: .textEditing) {
                if store.mode == .duet {
                    Button(ui("在频道中查找")) { store.dot.findOpen.toggle() }
                        .keyboardShortcut("f").disabled(store.page != .conversation || store.hasBlockingDialog || store.transcript.items.isEmpty)
                }
                Button(ui("Search Conversations…")) { store.showSearch = true }.keyboardShortcut("k").disabled(store.isStarting || store.hasBlockingDialog)
                Button(ui("Export Conversation…")) { store.exportConversation() }.keyboardShortcut("e", modifiers: [.command, .shift]).disabled(store.transcript.items.isEmpty || store.hasBlockingDialog)
            }
            CommandGroup(replacing: .help) {
                Button(ui("键盘快捷键")) { store.openAccountSheet("shortcuts") }.keyboardShortcut("/").disabled(store.isStarting || store.hasBlockingDialog)
            }
            CommandGroup(after: .sidebar) {
                Button(ui("唤起语音助手")) { store.summonAssistant() }.disabled(!store.canSummonAssistant)
                Button(ui("打开助手")) { store.assistant?.showWorkspace() }
                Button(ui("助手设置")) { store.assistant?.showSettings() }
                Divider()
                Button(ui("上一个已打开的会话")) { store.selectWorkspaceNeighbor(-1) }.keyboardShortcut("[",modifiers:[.command,.shift]).disabled(store.workspaceSessions.count < 2 || store.hasBlockingDialog)
                Button(ui("下一个已打开的会话")) { store.selectWorkspaceNeighbor(1) }.keyboardShortcut("]",modifiers:[.command,.shift]).disabled(store.workspaceSessions.count < 2 || store.hasBlockingDialog)
                Button(ui(preferences.desktopClawdEnabled ? "隐藏 Clawd 桌宠":"显示 Clawd 桌宠")) { preferences.desktopClawdEnabled.toggle() }
                Button(ui("与小 C 聊聊")) { delegate.companion?.showCompanion() }.disabled(!preferences.desktopClawdEnabled)
                Button(ui("工作会话输入")) { delegate.companion?.showQuickChat() }.disabled(!preferences.desktopClawdEnabled)
                if store.mode != .bot {
                    Button(ui("Toggle Sidebar")) { store.toggleSidebar() }.keyboardShortcut("b", modifiers: .command).disabled(store.hasBlockingDialog)
                }
                Button(ui("侧聊")) { store.toggleCodeSideChat() }.keyboardShortcut(";", modifiers: .command).disabled(!store.codeSideChatAvailable || store.hasBlockingDialog)
                Button(ui("关闭分屏")) { if let id = store.sessionID { store.closeCodePane(id) } }.keyboardShortcut("w", modifiers: [.command,.control]).disabled(store.codePaneSessionIDs.count < 2 || store.hasBlockingDialog)
                Button(ui(store.mode == .chat || store.mode == .duet ? "Toggle Task Sidebar":"Show Workspace")) {
                    if store.mode == .duet { store.dot.panelOpen.toggle() } else if store.mode == .chat { store.showChatActivity.toggle() } else { store.showInspector.toggle() }
                }.keyboardShortcut("i", modifiers: [.command, .option]).disabled(store.mode == .bot || store.page != .conversation || store.hasBlockingDialog)
            }
        }
    }
}

/// Set the per-app native language before AppKit creates its standard menus.
@main enum PlaudeLauncher {
    static func main() {
        AppLaunchMetrics.mark(.processEntry)
        let locale=InterfaceLanguage.current
        UserDefaults.standard.set([locale == "zh-CN" ? "zh-Hans":locale],forKey:"AppleLanguages")
        PlaudeApp.main()
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var store: AppStore?
    private(set) var companion: DesktopClawdController?
    private let textSelectionAppearance = TextSelectionAppearance()
    private var bindings = Set<AnyCancellable>()
    private var pendingMarkdownURL: URL?

    func chooseMarkdownDocument() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [
            MarkdownDocumentOpening.type,
            UTType(filenameExtension: "md") ?? MarkdownDocumentOpening.type,
            UTType(filenameExtension: "markdown") ?? MarkdownDocumentOpening.type
        ]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.begin { [weak self] reply in
            guard reply == .OK, let file = panel.url else { return }
            self?.openMarkdownDocument(file)
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if let url = urls.first(where: MarkdownDocumentOpening.supports) { openMarkdownDocument(url) }
    }

    private func openMarkdownDocument(_ url: URL) {
        guard let store else { pendingMarkdownURL = url; return }
        companion?.showMainWindow()
        if let document = MarkdownDocumentOpening.file(url) {
            store.presentAttachment(document)
        } else {
            let alert = NSAlert()
            alert.messageText = InterfaceLanguage.text("无法读取文件。", locale: store.interfaceLocale)
            alert.informativeText = url.lastPathComponent
            alert.runModal()
        }
    }

    func install(store: AppStore, preferences: InterfacePreferences) {
        self.store = store
        guard companion == nil else { return }
        let assistant = PlaudeAssistant(profile: store.profile,
            window: NSApp.windows.first { !($0 is NSPanel) && $0.canBecomeMain },
            openMain: { [weak self] in self?.companion?.showMainWindow() })
        assistant.installConversationActivityMark { writing, reducedMotion in
            AnyView(ClaudeActivity(phase: writing ? .streaming : .waiting, size: 14)
                .environment(\.plaudeReduceMotion, reducedMotion))
        }
        store.bindCuet(assistant) { [weak self] in self?.companion?.showMainWindow() }
        let nativeNotices = PlaudeTaskNotificationCoordinator.shared
        nativeNotices.otherForegroundPresentation = { identifier in
            CuetLocalReminderNotification.owns(identifier) ? [.banner, .list, .sound] : []
        }
        nativeNotices.onOtherDefaultOpen = { [weak self] identifier in
            if CuetLocalReminderNotification.owns(identifier) { self?.companion?.showMainWindow() }
        }
        nativeNotices.onOpen = { [weak self, weak store] route in
            guard let self, let store, self.store === store, store.profile == route.owner else { return }
            self.companion?.showMainWindow()
            Task { @MainActor [weak store] in
                guard let store else { return }
                for _ in 0..<48 {
                    guard store.profile == route.owner, !Task.isCancelled else { return }
                    if !store.isStarting && !store.isConnecting && store.canLocateNativeTaskNotice(route) { break }
                    try? await Task.sleep(for: .milliseconds(250))
                }
                guard store.profile == route.owner, !Task.isCancelled, store.canLocateNativeTaskNotice(route) else { return }
                await store.revealNativeTaskNotice(route)
            }
        }
        Publishers.CombineLatest(store.$profile, store.$interfaceLocale)
            .receive(on: DispatchQueue.main)
            .sink { [weak store] owner, locale in
                guard let store, store.profile == owner else { return }
                nativeNotices.configure(enabled: UserDefaults.standard.bool(forKey: PlaudeNativeNotificationPreferences.enabledKey),
                                        owner: owner, localeIdentifier: locale)
            }.store(in: &bindings)
        companion = DesktopClawdController(store: store, preferences: preferences)
        if let url = pendingMarkdownURL {
            pendingMarkdownURL = nil
            openMarkdownDocument(url)
        }
        store.configureAssistant()
        assistant.start()
        Publishers.MergeMany([
            store.$profile.map { _ in () }.eraseToAnyPublisher(),
            store.$executable.map { _ in () }.eraseToAnyPublisher(),
            store.$workspace.map { _ in () }.eraseToAnyPublisher(),
            store.$models.map { _ in () }.eraseToAnyPublisher(),
            store.$companionPickerModels.map { _ in () }.eraseToAnyPublisher(),
            store.$currentModelID.map { _ in () }.eraseToAnyPublisher(),
            store.$publicChatModelID.map { _ in () }.eraseToAnyPublisher(),
            store.$companionConfiguration.map { _ in () }.eraseToAnyPublisher()
        ]).receive(on: DispatchQueue.main).sink { [weak store] _ in store?.configureAssistant() }.store(in: &bindings)
        let botMicrophone = store.$botVoice.map { call -> AnyPublisher<Bool, Never> in
            guard let call else { return Just(false).eraseToAnyPublisher() }
            return call.$phase.map { $0 != .ended }.eraseToAnyPublisher()
        }.switchToLatest()
        Publishers.CombineLatest4(store.$isDictating, store.$companionInCall,
                                  store.$conversationVoice.map { $0 != nil }, botMicrophone)
            .map { $0 || $1 || $2 || $3 }.removeDuplicates()
            .sink { [weak assistant] in assistant?.setMicrophoneBusy($0) }.store(in: &bindings)
        if CommandLine.arguments.contains("--summon") { assistant.summon() }
        else if CommandLine.arguments.contains("--type") { assistant.summon(typing: true) }
        else if CommandLine.arguments.contains("--assistant") { assistant.showWorkspace() }
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        if Bundle.main.bundleURL.pathExtension == "app" {
            PlaudeTaskNotificationCoordinator.shared.installDelegate()
        }
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { store?.assistant == nil && companion?.preferences.desktopClawdEnabled != true }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        companion?.showMainWindow(); return companion == nil
    }
    func applicationWillTerminate(_ notification: Notification) {
        bindings.removeAll()
        store?.assistant?.stop()
        companion?.stop()
        store?.shutdown()
    }
}

struct WindowConfiguration: NSViewRepresentable {
    func makeNSView(context: Context) -> WindowChromeView { WindowChromeView() }
    func updateNSView(_ nsView: WindowChromeView, context: Context) {}
}

