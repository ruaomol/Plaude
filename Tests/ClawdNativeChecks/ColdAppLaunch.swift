import AppKit

@MainActor private final class FixtureLifecycle: NSObject, NSApplicationDelegate {
    let control: URL?
    let receipt: URL?

    init(bundle: Bundle) {
        control = (bundle.object(forInfoDictionaryKey: "FixtureQuitControl") as? String).map { URL(fileURLWithPath: $0) }
        receipt = (bundle.object(forInfoDictionaryKey: "FixtureQuitReceipt") as? String).map { URL(fileURLWithPath: $0) }
    }

    func applicationShouldTerminate(_ application: NSApplication) -> NSApplication.TerminateReply {
        let mode = control.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "allow"
        if let receipt { try? mode.write(to: receipt, atomically: true, encoding: .utf8) }
        if mode == "refuse" { return .terminateCancel }
        if mode == "defer" {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(170))
                application.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }
        return .terminateNow
    }
}

/// Own windowless app: LaunchServices can accept launch before any frame exists.
@main struct ColdAppLaunchFixture {
    @MainActor static func main() {
        let app=NSApplication.shared
        app.setActivationPolicy(.accessory)
        let lifecycle = FixtureLifecycle(bundle: .main)
        app.delegate = lifecycle
        if let path=Bundle.main.object(forInfoDictionaryKey:"FixturePIDPath") as? String {
            try? Data(String(ProcessInfo.processInfo.processIdentifier).utf8).write(to:URL(fileURLWithPath:path))
        }
        withExtendedLifetime(lifecycle) { app.run() }
    }
}
