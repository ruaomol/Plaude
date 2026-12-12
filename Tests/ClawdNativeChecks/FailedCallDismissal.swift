import AppKit
import SwiftUI
import PiKit
@testable import Plaude

@MainActor private final class FailedDialMicrophone: DictationSession {
    var onPartial: ((String)->Void)?;var onError: ((String)->Void)?;var onStatus: ((String)->Void)?;var onLevel: ((Float)->Void)?
    var onUtterance: ((String)->Void)?;var onSpeechStart: (()->Void)?;var onEndpoint: (()->Void)?
    var cancellations=0
    func configureForCall() {}
    func start() { onStatus?("正在听写…") }
    func finish() async -> String { "" }
    func cancel() { cancellations += 1 }
}

@main struct FailedCallDismissalChecks {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        Task { @MainActor in
            do { try await run(); app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }
        app.run()
    }

    @MainActor static func run() async throws {
        let fm = FileManager.default
        guard let path = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"], path.contains("/plaude-probe-"),
              URL(fileURLWithPath: path).resolvingSymlinksInPath().path == fm.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path
        else { throw RPCError("Isolated home required") }
        let suite = "plaude-probe-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defaults.set("zh-CN", forKey: "interfaceLocale")
        let index = URL(fileURLWithPath: path).appendingPathComponent("probe.json")
        let prefs = InterfacePreferences(defaults: defaults)
        prefs.clawdSounds = false
        prefs.motion = "reduced"
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: index)
        store.draft = "keep draft"
        var microphoneRequests = 0
        let microphone = FailedDialMicrophone()
        let voice = VoiceInput(requestMicrophone: { microphoneRequests += 1; return false }, makeSession: { microphone })
        let desktop = DesktopClawdController(store: store, preferences: prefs, defaults: defaults,
                                            callVoice: voice, pointerLocation: { .zero })
        let call = desktop.callController
        let surface = ClawdCallWindow(controller: call, frameAutosaveName: suite, observeGlobalClicks: { _ in nil })
        defer {
            surface.close()
            desktop.stop()
            store.shutdown()
            defaults.removePersistentDomain(forName: suite)
        }
        if PlaudeEdition.isPublic {
            store.isConnected = true
            desktop.showCall()
            guard store.showModelCLI, store.modelConfigurationTarget == "call", !call.active,
                  microphoneRequests == 0, !store.companionInCall else { throw RPCError("Unexpected dial before configuration") }
            store.showModelCLI = false
        }
        store.isConnected = false
        call.start()
        surface.show()
        try await Task.sleep(for: .milliseconds(450))
        guard let panel = surface.window, panel.isVisible, call.phase == .ended, call.error != nil,
              !call.canRedial else { throw RPCError("Expected a visible, failed dial") }
        let lifetime = call.lifetime
        func node(_ id: String) -> NSObject? {
            func visit(_ object: Any) -> NSObject? {
                guard let item = object as? NSObject else { return nil }
                if item.responds(to: NSSelectorFromString("accessibilityIdentifier")),
                   item.value(forKey: "accessibilityIdentifier") as? String == id { return item }
                let children = ((item.responds(to: NSSelectorFromString("accessibilityChildren"))
                    ? item.value(forKey: "accessibilityChildren") : nil) ?? item.accessibilityAttributeValue(.children)) as? [Any] ?? []
                for child in children { if let result = visit(child) { return result } }
                return nil
            }
            return visit(panel.contentView!) ?? visit(panel)
        }
        func press(_ id: String) async throws {
            guard let button = node(id), (button as AnyObject).accessibilityPerformPress?() == true else { throw RPCError("Cannot activate " + id) }
            try await Task.sleep(for: .milliseconds(300))
        }
        // If the button attempted a redial after recovery, a new lifetime or
        // microphone request would be observable even on an immediate failure.
        store.isConnected = true
        try await press("clawd.call.hangup")
        guard !panel.isVisible, !call.active, !store.companionInCall, call.lifetime == lifetime,
              microphoneRequests == 0, store.draft == "keep draft" else { throw RPCError("Dismissal retried the call") }
        print("PASS: failed call button closes without redial, microphone request or draft loss")
    }
}
