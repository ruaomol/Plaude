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
        store.isConnected = true
        let panel = NSPanel(contentRect: NSRect(x: 12, y: 30, width: 680, height: 180),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        defer {
            panel.close()
            store.shutdown()
            defaults.removePersistentDomain(forName: suite)
        }
        if PlaudeEdition.isPublic {
            store.startConversationVoice()
            guard store.showModelCLI, store.modelConfigurationTarget == "chat", store.conversationVoice == nil,
                  microphoneRequests == 0 else { throw RPCError("Unexpected chat dial before configuration") }
            store.showModelCLI = false
            guard !store.requireCallModel(), store.showModelCLI, store.modelConfigurationTarget == "call",
                  microphoneRequests == 0 else { throw RPCError("Missing voice model gate") }
            store.showModelCLI = false
        }
        let call = ConversationVoiceController(store: store, voice: voice)
        store.conversationVoice = call
        call.start()
        let header = ConversationCallHeader(call: call, layout: .init(width: 680, leading: 30), locale: "zh-CN") { _ in Color.clear }
            .environmentObject(store).environmentObject(prefs).environment(\.plaudeReduceMotion, true)
        panel.contentView = NSHostingView(rootView: header)
        panel.orderFrontRegardless()
        try await Task.sleep(for: .milliseconds(450))
        guard call.active, voice.error != nil, microphoneRequests == 1, call.started == nil else {
            throw RPCError("Expected one failed authorization and a dismissible call")
        }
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
        try await press("duet.call.end")
        guard !call.active, store.conversationVoice == nil, call.lifetime == lifetime,
              microphoneRequests == 1, store.draft == "keep draft" else { throw RPCError("Dismissal retried the call") }
        print("PASS: failed call closes without redial, additional microphone request or draft loss")
    }
}
