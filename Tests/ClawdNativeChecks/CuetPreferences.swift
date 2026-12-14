import AppKit
import SwiftUI
@testable import PiriAssistant
@testable import Plaude

@main struct CuetPreferencesChecks {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true, forAttribute: .init(rawValue: "AXEnhancedUserInterface"))
        Task { @MainActor in
            do { try await run(); app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }
        app.run()
    }

    @MainActor static func run() async throws {
        let suite = "local.plaude.cuet-preferences." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = AppStore(starting: false, defaults: defaults)
        let preferences = InterfacePreferences(defaults: defaults)
        let assistant = PlaudeAssistant(profile: store.profile, window: nil, openMain: {})
        store.assistant = assistant
        let output = URL(fileURLWithPath: "Artifacts/cuet-delivery/settings-tabs")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let assistantDefaults = UserDefaults(suiteName: PiriSettings.defaultsSuiteName)!
        let keys = ["desktopControl", "speakResponses", "piModel", "leftSelectionEnabled"]
        let originalSettings = keys.map { assistantDefaults.string(forKey: $0) }
        let wasVisible = preferences.desktopClawdEnabled

        func nodes(_ object: Any) -> [NSObject] {
            guard let node = object as? NSObject else { return [] }
            let descendants = (node.responds(to: NSSelectorFromString("accessibilityChildren"))
                ? node.value(forKey: "accessibilityChildren") : nil) ?? node.accessibilityAttributeValue(.children)
            return [node] + ((descendants as? [Any]) ?? []).flatMap(nodes)
        }
        func string(_ node: NSObject, _ key: String) -> String? {
            node.responds(to: NSSelectorFromString(key)) ? node.value(forKey: key) as? String : nil
        }
        func probe(_ name: String, view: AnyView, tabs: [(String, String)], width: CGFloat,
                   locale: String, appearance: NSAppearance.Name) async throws {
            let host = NSHostingView(rootView: view
                .environmentObject(store).environmentObject(preferences)
                .environment(\.locale, Locale(identifier: locale))
                .environment(\.plaudeReduceMotion, true)
                .frame(width: width, height: 610, alignment: .topLeading)
                .background(Theme.canvas))
            // Render and exercise only this offscreen test window; no global pointer
            // events, input permissions or user application window are touched.
            let offscreen = (NSScreen.screens.map { $0.frame.maxX }.max() ?? 0) + 100
            let window = NSPanel(contentRect: CGRect(x: offscreen, y: 0, width: width, height: 610),
                                 styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: appearance)
            window.contentView = host
            window.ignoresMouseEvents = true
            window.orderFrontRegardless()
            defer { window.close() }

            func tree() -> [NSObject] {
                let direct = nodes(host)
                return direct.count > 1 ? direct : nodes(window)
            }

            func settle(_ selected: String) async throws {
                for _ in 0..<40 {
                    host.layoutSubtreeIfNeeded()
                    if tree().contains(where: {
                        string($0, "accessibilityIdentifier") == name + ".settings.panel." + selected
                    }) { return }
                    try await Task.sleep(for: .milliseconds(12))
                }
                throw NSError(domain: "CueSettingsFixture", code: 2, userInfo: [
                    NSLocalizedDescriptionKey: "Missing active panel \(name)/\(selected). Identifiers: " +
                        tree().compactMap { string($0, "accessibilityIdentifier") }.joined(separator: ", ")
                ])
            }
            func verify(_ selected: String) {
                let prefix = name + ".settings.panel."
                let instances = tree().compactMap { string($0, "accessibilityIdentifier") }
                    .filter { $0.hasPrefix(prefix) }
                precondition(instances == [prefix + selected], "Inactive panes mounted: \(instances)")
            }

            let route = tabs + tabs.prefix(1)
            for (index, tab) in route.enumerated() {
                if index != 0 {
                    let group = tree().first { string($0, "accessibilityIdentifier") == name + ".settings.tabs" }
                    let label = InterfaceLanguage.text(tab.1, locale: locale)
                    let matches = (group.map(nodes) ?? tree()).filter { node in
                        ["accessibilityLabel", "accessibilityTitle", "accessibilityHelp"].contains {
                            string(node, $0) == label
                        }
                    }
                    let acted = matches.contains { ($0 as AnyObject).accessibilityPerformPress?() == true }
                    if !acted {
                        let details = tree().map { node in
                            ["accessibilityRole", "accessibilityIdentifier", "accessibilityLabel", "accessibilityTitle", "accessibilityHelp"]
                                .map { string(node, $0) ?? "-" }.joined(separator: ":")
                        }.joined(separator: "\n")
                        throw NSError(domain: "CueSettingsFixture", code: 3, userInfo: [
                            NSLocalizedDescriptionKey: "Tab \(name)/\(label) could not press:\n" + details
                        ])
                    }
                }
                try await settle(tab.0)
                verify(tab.0)
                if name == "cuet", tab.0 == "voice" {
                    let labels = tree().flatMap { node in
                        ["accessibilityLabel", "accessibilityTitle", "accessibilityHelp"].compactMap { string(node, $0) }
                    }
                    precondition(labels.contains { $0.contains(InterfaceLanguage.text("朗读回答", locale: locale)) },
                                 "Voice settings lost the read-aloud control")
                    let retired = ["会议助手", "会议记录", "查看本机记录", "Meeting copilot", "Meeting notes", "Show local notes"]
                    precondition(!labels.contains { label in retired.contains { label.localizedCaseInsensitiveContains($0) } },
                                 "The retired meeting assistant remains in voice settings")
                }
                if index == tabs.count { continue }
                precondition(host.bounds.width == width && host.bounds.height == 610)
                host.layoutSubtreeIfNeeded()
                host.displayIfNeeded()
                let pixels = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
                host.cacheDisplay(in: host.bounds, to: pixels)
                let file = "\(name)-\(tab.0)-\(locale)-\(Int(width)).png"
                try pixels.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(file))
                print("PASS \(name)/\(tab.0) \(locale) width \(Int(width)): one active panel, native tab and snapshot")
            }
        }
        let cuet = CuetSettingsView.Tab.allCases.map { ($0.rawValue, $0.title) }
        let pet = ClawdSettingsView.Tab.allCases.map { ($0.rawValue, $0.title) }
        try await probe("cuet", view: AnyView(CuetSettingsView(assistant: assistant)), tabs: cuet,
                        width: 610, locale: "zh-CN", appearance: .aqua)
        try await probe("companion", view: AnyView(ClawdSettingsView()), tabs: pet,
                        width: 610, locale: "zh-CN", appearance: .aqua)
        try await probe("cuet", view: AnyView(CuetSettingsView(assistant: assistant)), tabs: cuet,
                        width: 414, locale: "en-US", appearance: .darkAqua)
        precondition(keys.map { assistantDefaults.string(forKey: $0) } == originalSettings,
                     "Navigating settings changed Cuet preferences")
        let saved = store.companionTranslations.count
        let original = store.companionInput.selection
        precondition(store.translateSelectionInCuet("Example", language: "en"))
        // Stop on the same actor before the read-only provider task starts.
        assistant.stop()
        precondition(store.companionTranslations.count == saved && store.companionInput.selection == original)
        precondition(preferences.desktopClawdEnabled == wasVisible)
        print("PASS tabs do not change preferences; external translation preserves companion state")
    }
}
