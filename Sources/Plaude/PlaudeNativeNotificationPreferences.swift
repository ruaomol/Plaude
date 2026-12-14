import AppKit
import SwiftUI
import UserNotifications

/// One in-app preference plus the real macOS authorization status.
struct PlaudeNativeNotificationPreferences: View {
    static let enabledKey = "plaudeNativeTaskNoticesEnabled"
    @EnvironmentObject private var store: AppStore
    @AppStorage(PlaudeNativeNotificationPreferences.enabledKey) private var enabled: Bool = false
    @ViewState private var permission: UNAuthorizationStatus? = nil
    @ViewState private var asking: Bool = false
    private var allowed: Bool { permission == .authorized || permission == .provisional }
    private func ui(_ key: String) -> String { InterfaceLanguage.text(key, locale: store.interfaceLocale) }

    var body: some View {
        Group {
            if permission == .denied {
                Button {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    Text(ui("打开通知设置")).font(Theme.sans(14)).lineLimit(1)
                        .padding(.horizontal, 10).frame(height: 30)
                }
                .buttonStyle(ReferenceButtonStyle(kind: .secondary, radius: 8))
            } else {
                ClawdSettingsToggle("后台任务通知", value: Binding(get: { enabled && allowed }, set: update))
                    .disabled(asking || permission == nil)
            }
        }
        .accessibilityHint(ui("Plaude 不在前台时，提醒任务完成、失败或需要确认。"))
        .task { await refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await refresh() }
        }
    }

    private func refresh() async {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        permission = await PlaudeTaskNotificationCoordinator.shared.authorizationStatus()
    }

    private func update(_ value: Bool) {
        if !value {
            enabled = false
            configure()
            return
        }
        guard !asking, Bundle.main.bundleURL.pathExtension == "app" else { return }
        asking = true
        Task { @MainActor in
            defer { asking = false }
            permission = await PlaudeTaskNotificationCoordinator.shared.requestAuthorizationFromSettings()
            enabled = allowed
            configure()
        }
    }

    private func configure() {
        PlaudeTaskNotificationCoordinator.shared.configure(enabled: enabled, owner: store.profile,
                                                            localeIdentifier: store.interfaceLocale)
    }
}
