import AppKit
import PiKit
import SwiftUI
import WebKit
@testable import Plaude

@MainActor private final class SkinSelection: ObservableObject {
    @Published var character: CompanionCallCharacter?
    var finished: [URL] = []

    func artwork(_ asset: String) -> URL {
        character?.artwork(asset) ?? ClawdAssets.directory.appendingPathComponent(asset)
    }
}

private struct SkinFixture: View {
    @ObservedObject var selection: SkinSelection
    let asset: String

    var body: some View {
        let url = selection.artwork(asset)
        OriginalClawdSVG(url: url, viewport: "-4 1 26 17", reduceMotion: false,
                         onReady: { selection.finished.append(url) }, transitionDuration: 0.18,
                         expressive: true)
            .frame(width: 156, height: 102)
    }
}

@MainActor private final class SkinMicrophone: DictationSession {
    var onPartial: ((String) -> Void)?
    var onError: ((String) -> Void)?
    var onStatus: ((String) -> Void)?
    var onLevel: ((Float) -> Void)?
    func start() { onStatus?("正在听写…") }
    func finish() async -> String { "" }
    func cancel() {}
}

@main @MainActor struct CallSkinTransitions {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        Task {
            do { try await verifyTransitions(); try await verifyCallMenu(); app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }
        app.run()
    }

    private static func verifyTransitions() async throws {
        let selection = SkinSelection()
        let asset = ClawdCallActivityState.speaking.asset
        let root = NSHostingView(rootView: SkinFixture(selection: selection, asset: asset))
        let window = NSWindow(contentRect: .init(x: 50, y: 50, width: 156, height: 102),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.contentView = root
        window.orderFrontRegardless()
        defer { window.close() }

        try await wait("Little C is visible") { selection.finished.count == 1 }
        guard let surface = findSurface(root) else { throw RPCError("Missing original SVG renderer") }
        let littleC = selection.artwork(asset)
        for (character, skin) in [(CompanionCallCharacter.iroha, "IrohaUniform"),
                                  (.yukino, "YukinoUniform"), (.yui, "YuiUniform")] {
            guard let outgoing = surface.subviews.compactMap({ $0 as? WKWebView }).first else {
                throw RPCError("Existing \(skin) transition is blank")
            }
            selection.character = character
            let incoming = selection.artwork(asset)
            guard incoming.pathComponents.contains(skin), incoming != littleC else {
                throw RPCError("\(skin) artwork resolved to the default skin")
            }
            try await wait("\(skin) starts navigating") { surface.loaded.hasPrefix(incoming.path) }
            guard outgoing.superview === surface else { throw RPCError("\(skin) removed its outgoing SVG before the fade") }
            try await wait("\(skin) crossfade completes") { selection.finished.last == incoming }
            guard findSurface(root) === surface, outgoing.superview == nil,
                  surface.subviews.compactMap({ $0 as? WKWebView }).count == 1 else {
                throw RPCError("\(skin) replaced its hosting renderer or retained duplicate art")
            }
        }
        selection.character = nil
        try await wait("Little C returns") { selection.finished.count == 5 && selection.finished.last == littleC }
        print("PASS: one native renderer crossfades Little C, Iroha, Yukino and Yui, and retires each previous SVG")
    }

    private static func verifyCallMenu() async throws {
        let suite = "call-skin-menu-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let indexURL = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: indexURL)
            NSWindow.removeFrame(usingName: suite)
        }
        let transport = ClawdSessionTransport(request: { method, _, _ in
            switch method {
            case "session/new": .object(["sessionId": .string(suite)])
            case "_plaude/companion": .object([:])
            case "session/prompt": .object(["stopReason": .string("end_turn")])
            default: throw RPCError("Unexpected test request: " + method)
            }
        }, notify: { _, _ in }, bridge: { method, _, _ in method == "call_tasks" ? .array([]) : .null })
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: indexURL, companionTransport: transport)
        store.isConnected = true
        let preferences = InterfacePreferences(defaults: defaults)
        preferences.clawdSounds = false
        preferences.clawdCallTopics = false
        let microphone = VoiceInput(requestMicrophone: { true }, makeSession: { SkinMicrophone() })
        let call = ClawdCallController(store: store, preferences: preferences, voice: microphone)
        let panel = ClawdCallWindow(controller: call, frameAutosaveName: suite, observeGlobalClicks: { _ in nil })
        defer { panel.close(); call.end(); store.shutdown() }
        call.start()
        panel.show()
        try await wait("Call with the character picker") { call.canSwitchVoice && call.session == suite && panel.window?.isVisible == true }
        guard let window = panel.window else { throw RPCError("Call panel did not mount") }
        let lifetime = call.lifetime
        var picker: NSObject?
        try await wait("Character picker accessibility element") {
            picker = accessibilityTree(window).first {
                $0.responds(to: NSSelectorFromString("accessibilityIdentifier")) &&
                    $0.value(forKey: "accessibilityIdentifier") as? String == "clawd.call.character-picker"
            }
            return picker != nil
        }
        guard let picker else { throw RPCError("Character picker did not expose a press action") }
        _ = (picker as AnyObject).accessibilityPerformPress?()
        try await wait("Detached character menu") { store.referenceMenu?.externalPresentation == true }
        guard let roles = store.referenceMenu?.items, roles.map(\.id) == ["clawd", "iroha", "yukino", "yui"],
              roles.first?.checked == true else { throw RPCError("Incorrect initial menu choices") }
        let options = "[role=menuitemradio][data-recipient-kind=call-character]"
        let inspectAvatars = """
            Array.from(document.querySelectorAll('\(options)'), item => {
                const image = item.querySelector('img.menu-call-character-avatar');
                if (!image?.complete || !image.naturalWidth) return null;
                const bounds = image.getBoundingClientRect();
                const row = item.getBoundingClientRect();
                const popup = item.closest('[role=menu]');
                const popupBounds = popup.getBoundingClientRect();
                const canvas = document.createElement('canvas');
                canvas.width = Math.round(bounds.width);
                canvas.height = Math.round(bounds.height);
                if (!canvas.width || !canvas.height || getComputedStyle(image).visibility !== 'visible') return null;
                const scale = Math.min(canvas.width / image.naturalWidth, canvas.height / image.naturalHeight);
                const width = image.naturalWidth * scale;
                const height = image.naturalHeight * scale;
                const context = canvas.getContext('2d');
                context.drawImage(image, (canvas.width - width) / 2, (canvas.height - height) / 2, width, height);
                const pixels = context.getImageData(0, 0, canvas.width, canvas.height).data;
                let left = canvas.width, right = -1, top = canvas.height, bottom = -1;
                for (let y = 0; y < canvas.height; y++) {
                    for (let x = 0; x < canvas.width; x++) {
                        if (pixels[(y * canvas.width + x) * 4 + 3] < 32) continue;
                        left = Math.min(left, x);
                        right = Math.max(right, x);
                        top = Math.min(top, y);
                        bottom = Math.max(bottom, y);
                    }
                }
                return {
                    name: item.getAttribute('aria-label') ?? '',
                    tooltip: item.getAttribute('title') ?? item.querySelector('[title]')?.getAttribute('title') ?? '',
                    text: item.innerText.trim(),
                    selected: item.getAttribute('aria-checked') ?? '',
                    imageLabel: image.getAttribute('alt') ?? '__missing__',
                    image: image.currentSrc,
                    paintedWidth: String(right - left + 1),
                    paintedHeight: String(bottom - top + 1),
                    centered: String(Math.abs((bounds.left + bounds.right - row.left - row.right) / 2) <= 2),
                    fits: String(popup.scrollHeight <= popup.clientHeight + 1 &&
                        bounds.top >= popupBounds.top && bounds.bottom <= popupBounds.bottom),
                    hasIcon: String(!!item.querySelector('[data-cds=Icon], svg'))
                };
            })
            """

        let clock = ContinuousClock()
        let end = clock.now.advanced(by: .seconds(8))
        var menu: WKWebView?
        while menu == nil, clock.now < end {
            let child = window.childWindows?.first { $0.identifier?.rawValue == "PlaudeReferencePermissionMenu" }
            if let content = child?.contentView, let web = firstWebView(content),
               let ready = (try? await web.evaluateJavaScript("""
                    document.querySelectorAll('\(options) img.menu-call-character-avatar').length === 4 &&
                    Array.from(document.querySelectorAll('\(options) img.menu-call-character-avatar'))
                        .every(image => image.complete && image.naturalWidth > 0)
                    """)) as? Bool, ready {
                menu = web
            } else { try await Task.sleep(for: .milliseconds(25)) }
        }
        guard let menu else { throw RPCError("Detached menu did not render four selectable avatars") }
        try await Task.sleep(for: .milliseconds(300))
        guard let avatars = try await menu.evaluateJavaScript(inspectAvatars) as? [[String: String]],
              avatars.count == 4 else { throw RPCError("Could not inspect the four rendered avatars") }
        guard avatars.compactMap({ $0["selected"] }) == ["true", "false", "false", "false"] else {
            throw RPCError("Wrong selected role in the rendered menu")
        }
        let names = roles.map(\.title)
        let accessibleNames = avatars.compactMap { $0["name"] }
        let tooltips = avatars.compactMap { $0["tooltip"] }
        let visibleLabels = avatars.compactMap { $0["text"] }
        let imageLabels = avatars.compactMap { $0["imageLabel"] }
        guard accessibleNames == names, tooltips == names,
              visibleLabels == ["", "", "", ""], imageLabels == ["", "", "", ""],
              avatars.allSatisfy({ $0["hasIcon"] == "false" }) else {
            throw RPCError("Role labels expected \(names), accessibility \(accessibleNames), hover \(tooltips), visible \(visibleLabels), image alt \(imageLabels)")
        }
        let widths = avatars.compactMap { Int($0["paintedWidth"] ?? "") }
        let heights = avatars.compactMap { Int($0["paintedHeight"] ?? "") }
        let centered = avatars.compactMap { $0["centered"] }
        let fits = avatars.compactMap { $0["fits"] }
        guard widths.count == 4 && widths.allSatisfy({ $0 >= 45 }),
              heights.count == 4 && heights.allSatisfy({ $0 >= 25 }),
              centered == ["true", "true", "true", "true"], fits == ["true", "true", "true", "true"] else {
            throw RPCError("Call avatar geometry widths \(widths), heights \(heights), centered \(centered), fits \(fits)")
        }
        let images = avatars.compactMap { $0["image"] }
        let characters: [CompanionCallCharacter?] = [nil, .iroha, .yukino, .yui]
        let prefix = "data:image/svg+xml;base64,"
        guard images == characters.map(ClawdCallPortrait.menuImage), Set(images).count == roles.count,
              images.allSatisfy({ source in
            guard source.hasPrefix(prefix), let data = Data(base64Encoded: String(source.dropFirst(prefix.count))),
                  let svg = String(data: data, encoding: .utf8) else { return false }
            return svg.contains("<svg") && svg.contains("viewBox=\"\(ClawdCallPortrait.viewport)\"")
        }) else {
            throw RPCError("Call avatars use missing or repeated artwork")
        }
        _ = try await menu.evaluateJavaScript("document.querySelectorAll('\(options)')[1].click(); void 0")
        try await wait("Applied Iroha and closed the detached role menu") { call.character == .iroha && store.referenceMenu == nil }
        guard store.nativeMenuDepth == 0, call.phase == .connected, call.lifetime == lifetime, call.session == suite,
              panel.window === window, microphone.active else { throw RPCError("Skin menu interrupted the call or left a window lease") }
        let sizes = zip(widths, heights).map { "\($0.0)×\($0.1)" }
        print("PASS: all four call portraits fit without scrolling at \(sizes.joined(separator: ", ")). No checkmarks. Accessible names, hover titles, selected role and live call stay intact.")
    }

    private static func accessibilityTree(_ node: NSObject) -> [NSObject] {
        let children = (node.responds(to: NSSelectorFromString("accessibilityChildren")) ? node.value(forKey: "accessibilityChildren") as? [NSObject] : nil)
            ?? node.accessibilityAttributeValue(.children) as? [NSObject] ?? []
        return [node] + children.flatMap(accessibilityTree)
    }

    private static func firstWebView(_ view: NSView) -> WKWebView? {
        if let view = view as? WKWebView { return view }
        return view.subviews.lazy.compactMap(firstWebView).first
    }

    private static func findSurface(_ view: NSView) -> ClawdSVGSurface? {
        if let view = view as? ClawdSVGSurface { return view }
        return view.subviews.lazy.compactMap(findSurface).first
    }

    private static func wait(_ description: String, ready: () -> Bool) async throws {
        let clock = ContinuousClock()
        let end = clock.now.advanced(by: .seconds(8))
        while !ready() {
            guard clock.now < end else { throw RPCError("Timed out: \(description)") }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}
