import SwiftUI
import AppKit
import PiKit

struct PlaudeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var store = AppStore()
    @StateObject private var preferences = InterfacePreferences()
    private func ui(_ key:String)->String { InterfaceLanguage.text(key,locale:store.interfaceLocale) }
    var body: some Scene {
        WindowGroup {
            AppLaunchPresentation(stage: store.startupStage) { RootView() }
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
                Button(ui("New Chat")) { store.newConversation(.chat) }.keyboardShortcut("n").disabled(store.busy || store.hasBlockingDialog)
                Button(ui("New Code Session")) { store.newConversation(.code) }.keyboardShortcut("n", modifiers: [.command, .shift]).disabled(store.busy || store.hasBlockingDialog)
                Button(ui("Open Folder…")) { store.chooseWorkspace() }.keyboardShortcut("o").disabled(store.busy || store.hasBlockingDialog)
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
    func install(store: AppStore, preferences: InterfacePreferences) {
        self.store = store
        if companion == nil { companion = DesktopClawdController(store: store, preferences: preferences) }
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { companion?.preferences.desktopClawdEnabled != true }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        companion?.showMainWindow(); return companion == nil
    }
    func applicationWillTerminate(_ notification: Notification) {
        companion?.stop()
        store?.shutdown()
    }
}

struct WindowConfiguration: NSViewRepresentable {
    func makeNSView(context: Context) -> WindowChromeView { WindowChromeView() }
    func updateNSView(_ nsView: WindowChromeView, context: Context) {}
}

