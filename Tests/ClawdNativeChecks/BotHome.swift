import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

@main struct BotHomeChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        Task { @MainActor in do { try await run(); app.terminate(nil) } catch { fputs("FAIL: \(error)\n", stderr); exit(1) } }
        app.run()
    }
    @MainActor static func run() async throws {
        let suite = "plaude.bot-home." + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        let output = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Artifacts/bot-clawd-1.0.1/home")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let index = output.appendingPathComponent("unused-home-index.json")
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: index) }
        var rows: JSON = .object(["bots": .array([.object(["id": .string("home-existing"), "name": .string("Plaude"), "role": .string("团队协调"), "sessionID": .string("home-existing-session"), "revision": .string("home-1"), "workspace": .string("/tmp")])]), "rooms": .array([]), "tasks": .array([]), "activity": .array([])])
        var fail = true, createIDs: [String] = [], createShapes: [String] = []
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: index)
        defer { store.shutdown() }
        store.botTransport = { fields in
            switch fields["action"]?.string {
            case "list": return rows
            case "create":
                createIDs.append(fields["request_id"]!.string)
                createShapes.append(fields["avatar_shape"]!.string)
                try await Task.sleep(for: .milliseconds(260))
                if fail { throw RPCError("Probe lost creation acknowledgement") }
                return .object(["bot": rows["bots"].array.first { $0["id"].string == "home-created" } ?? .null])
            default: throw RPCError("Unexpected home fixture action")
            }
        }
        store.isConnected = true; store.switchMode(.bot); await store.refreshBotTeam()
        precondition(store.page == .botHome && store.activeCoworkers.count == 1)
        let prefs = InterfacePreferences(defaults: defaults); prefs.appearance = "light"; prefs.motion = "reduced"; prefs.desktopClawdEnabled = false
        let host = NSHostingView(rootView: RootView().environmentObject(store).environmentObject(prefs).defaultAppStorage(defaults))
        let window = NSWindow(contentRect: .init(x: 25, y: 50, width: 1060, height: 720), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        let foreground = NSWorkspace.shared.frontmostApplication
        window.isReleasedWhenClosed = false; window.contentView = host
        NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
        defer {
            window.orderOut(nil)
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier { foreground?.activate(options: []) }
        }
        @MainActor func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        @MainActor func value(_ node: NSObject, _ key: String) -> Any? { node.responds(to: NSSelectorFromString(key)) ? node.value(forKey: key) : nil }
        @MainActor func nodes(_ object: Any) -> [NSObject] {
            guard let node = object as? NSObject else { return [] }
            return [node] + (((value(node, "accessibilityChildren") ?? node.accessibilityAttributeValue(.children)) as? [Any]) ?? []).flatMap(nodes)
        }
        @MainActor func wait(_ check: () async throws -> Bool, line: UInt = #line) async throws {
            for _ in 0..<180 { if (try? await check()) == true { return }; try await Task.sleep(for: .milliseconds(30)) }
            throw RPCError("Home did not become ready at line \(line)")
        }
        @MainActor func button(_ id: String) -> NSObject? { nodes(host).first { value($0, "accessibilityIdentifier") as? String == id } }
        @MainActor func press(_ id: String) async throws {
            do { try await wait { button(id) != nil } }
            catch {
                let dump = nodes(host).map { "\(type(of: $0)) \(value($0, "accessibilityIdentifier") ?? "-") \(value($0, "accessibilityLabel") ?? "-")" }.joined(separator: "\n")
                try dump.write(to: output.appendingPathComponent("bot-home-ax.txt"), atomically: true, encoding: .utf8)
                throw error
            }
            precondition((button(id) as AnyObject?)?.accessibilityPerformPress?() == true, "Home button did not activate: \(id)")
        }
        @MainActor func capture(_ name: String) async throws {
            host.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(280))
            let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name + ".png"))
        }
        var hero: WKWebView?
        try await wait {
            for web in all(host).compactMap({ $0 as? WKWebView }) {
                if (try? await web.evaluateJavaScript("!!window.plaudeBot")) as? Bool == true { hero = web; return true }
            }; return false
        }
        let actor = hero!
        try await wait { window.isKeyWindow }
        let homeFrame = actor.convert(actor.bounds, to: host)
        precondition(abs(homeFrame.width - 142) < 1, "The welcome portrait changed from its original 142pt size")
        precondition(button("workspace-sidebar-toggle") == nil, "Bot exposed a sidebar collapse button")
        try await wait { (try await actor.evaluateJavaScript("window.plaudeBot.options.ambient===true")) as? Bool == true }
        precondition(button("bot-home-appearance") != nil && button("bot-home-primary") == nil && button("bot-home-back") == nil,
                     "The landing page duplicated its setup actions")
        let homeInput = all(host).compactMap { $0 as? ComposerTextView }.first { $0.accessibilityIdentifier() == "bot-home-input" }!
        precondition(homeInput.enclosingScrollView!.frame.width > 540 && homeInput.enclosingScrollView!.frame.width < 650, "The home input did not use the shared composer width")
        store.botSetup.goal = "还未发送的输入"
        store.botHomeFocusRevision += 1
        try await wait { homeInput.string == store.botSetup.goal && window.firstResponder === homeInput }
        store.botSetup.goal = ""
        try await wait { homeInput.string.isEmpty && window.firstResponder === homeInput }
        let emptyEnter = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
        if !window.performKeyEquivalent(with: emptyEnter) { window.sendEvent(emptyEnter) }
        try await Task.sleep(for: .milliseconds(40))
        precondition(store.botHomeStep == .welcome && createIDs.isEmpty, "An empty editor activated the avatar's creation shortcut")
        store.botSetup.goal = "还未发送的输入"
        try await press("bot-home-preset-search")
        try await wait { store.botHomeStep == .identity && store.botSetup.name == "研究搭档" }
        precondition(createIDs.isEmpty && store.botSetup.role == "资料调研与整理" && store.botSetup.goal == "还未发送的输入", "The preset dispatched work or replaced the input")
        try await press("bot-home-back"); try await wait { store.botHomeStep == .welcome }
        store.botSetup = BotSetupDraft(); window.makeFirstResponder(nil)
        let greeting = store.botHomeGreeting
        await store.refreshBotTeam(); store.prepareBotHome()
        precondition(store.botHomeGreeting == greeting)
        for locale in ["en-US", "ja-JP", "zh-CN"] {
            store.setInterfaceLocale(locale)
            try await Task.sleep(for: .milliseconds(35))
            precondition(store.botHomeStep == .welcome && button("bot-home-primary") == nil,
                         "Changing language reintroduced the old landing form")
            precondition(HomeCopy.botGreetings(hasTeam: true, locale: locale).contains { $0.text == store.botHomeGreeting })
        }
        _ = try await actor.evaluateJavaScript("window.homeHero=window.plaudeBot.svg;true")
        try await capture("bot-start-light")
        prefs.appearance = "dark"; try await capture("bot-start-dark"); prefs.appearance = "light"
        window.setContentSize(.init(width: 650, height: 520)); try await capture("bot-start-compact")
        window.setContentSize(.init(width: 1060, height: 720))
        prefs.motion = "system"
        let motionEnabled = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        try await Task.sleep(for: .milliseconds(80))
        var idleTransforms: [String] = []
        for _ in 0..<8 {
            try await Task.sleep(for: .milliseconds(160))
            idleTransforms.append(try await actor.evaluateJavaScript("window.homeHero.querySelector('[data-part=rig]').getAttribute('transform')") as! String)
        }
        precondition(!motionEnabled || Set(idleTransforms).count >= 3, "The visible home character did not animate: \(idleTransforms)")
        var motionSamples: [Double] = [actor.convert(actor.bounds, to: host).midY]
        var widthSamples: [Double] = [actor.convert(actor.bounds, to: host).width]
        let motionStart = ProcessInfo.processInfo.systemUptime
        var elapsed: [Double] = [0]
        let enter = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
        if !window.performKeyEquivalent(with: enter) { window.sendEvent(enter) }
        try await wait { store.botHomeStep == .identity }
        for _ in 0..<24 {
            try await Task.sleep(for: .milliseconds(16))
            motionSamples.append(actor.convert(actor.bounds, to: host).midY)
            widthSamples.append(actor.convert(actor.bounds, to: host).width)
            elapsed.append(ProcessInfo.processInfo.systemUptime - motionStart)
        }
        // Caching the whole native/WebKit hierarchy in every frame blocks the
        // very layout clock being measured. Sample geometry without rendering.
        try JSONSerialization.data(withJSONObject: ["positions": motionSamples, "widths": widthSamples, "elapsed": elapsed], options: [.prettyPrinted]).write(to: output.appendingPathComponent("setup-motion.json"))
        let positions = Set(motionSamples.map { ($0 * 10).rounded() })
        precondition(!motionEnabled || positions.count >= 3, "Setup snapped between layouts without intermediate positions: \(motionSamples)")
        precondition(widthSamples.allSatisfy { abs($0 - 142) < 1 }, "Opening setup resized the original portrait: \(widthSamples)")
        try await wait { (try await actor.evaluateJavaScript("window.plaudeBot.options.ambient===false")) as? Bool == true }
        // Reverse an unfinished layout twice through actual controls. No queued
        // completion may put the character or the form back on an old step.
        try await press("bot-home-back")
        try await Task.sleep(for: .milliseconds(32))
        try await press("bot-home-appearance")
        try await Task.sleep(for: .milliseconds(32))
        try await press("bot-home-back")
        try await wait { store.botHomeStep == .welcome && button("bot-home-primary") == nil }
        try await Task.sleep(for: .milliseconds(520))
        precondition(abs(actor.convert(actor.bounds, to: host).midY - motionSamples[0]) < 1,
                     "An interrupted return did not settle at the landing anchor")
        try await capture("bot-start-returned")
        try await press("bot-home-appearance")
        prefs.motion = "reduced"
        store.botSetup.name = "小蓝"; store.botSetup.role = "研究与整理"
        try await wait { (window.firstResponder as? NSTextView)?.string == "小蓝" }
        let nameEditor = all(host).compactMap { $0 as? NSTextField }.first { $0.stringValue == "小蓝" }!
        try await capture("bot-setup-identity")
        let beforePalette = actor.convert(actor.bounds, to: host)
        try await press("bot-home-appearance"); try await wait { store.botSetupShowsAppearance }
        var picker: WKWebView?
        try await wait {
            for web in NSApp.windows.flatMap({ $0.contentView.map(all) ?? [] }).compactMap({ $0 as? WKWebView }) {
                if (try? await web.evaluateJavaScript("!!document.querySelector('.appearance-shape')")) as? Bool == true { picker = web; return true }
            }; return false
        }
        _ = try await picker!.evaluateJavaScript("document.querySelector('[aria-label=蝴蝶结]').click();true")
        try await wait { store.botSetup.shape == "bow" && store.botSetup.color == "clay" }
        let paletteAnchor = actor.convert(actor.bounds, to: host)
        let snapshot = try await actor.takeSnapshot(configuration: nil)
        try NSBitmapImageRep(data: snapshot.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent("hero-identity.png"))
        try JSONSerialization.data(withJSONObject: ["before": NSStringFromRect(beforePalette), "after": NSStringFromRect(paletteAnchor), "frame": NSStringFromRect(actor.frame), "hidden": actor.isHiddenOrHasHiddenAncestor, "options": try await actor.evaluateJavaScript("JSON.stringify(window.plaudeBot.options)") ?? ""], options: [.prettyPrinted]).write(to: output.appendingPathComponent("palette-geometry.json"))
        precondition(store.botHomeStep == .identity && abs(paletteAnchor.midY - beforePalette.midY) < 0.5, "The palette moved the form or changed its step")
        let paletteWindow = picker!.window!
        paletteWindow.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: paletteWindow.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!)
        try await wait { !store.botSetupShowsAppearance }
        try await capture("bot-avatar-focused")
        let afterClose: [String: Any] = ["responder": String(describing: window.firstResponder), "keyWindow": String(describing: NSApp.keyWindow), "appActive": NSApp.isActive, "mainKey": window.isKeyWindow,
            "options": try await actor.evaluateJavaScript("JSON.stringify(window.plaudeBot.options)") ?? "",
            "focusedNodes": nodes(host).filter { value($0, "isAccessibilityFocused") as? Bool == true }.map { ["type": String(describing: type(of: $0)), "id": value($0,"accessibilityIdentifier") as? String ?? "", "label": value($0,"accessibilityLabel") as? String ?? ""] }]
        try JSONSerialization.data(withJSONObject: afterClose, options: [.prettyPrinted]).write(to: output.appendingPathComponent("palette-focus.json"))
        try await wait {
            window.isKeyWindow && nodes(host).contains {
                value($0, "accessibilityIdentifier") as? String == "bot-home-appearance"
                    && value($0, "isAccessibilityFocused") as? Bool == true
            }
        }
        _ = try? await picker!.evaluateJavaScript("window.webkit.messageHandlers.botAppearance.postMessage({action:'shape',value:'hard',nonce:window.plaudeAppearanceToken});true")
        try await Task.sleep(for: .milliseconds(80))
        precondition(store.botSetup.shape == "bow", "A closed palette changed the active draft")
        let firstPicker = picker!
        try await press("bot-home-appearance")
        try await wait {
            for web in NSApp.windows.filter(\.isVisible).flatMap({ $0.contentView.map(all) ?? [] }).compactMap({ $0 as? WKWebView }) where web !== firstPicker {
                if (try? await web.evaluateJavaScript("!!document.querySelector('.appearance-shape')")) as? Bool == true { picker = web; return store.botSetupShowsAppearance }
            }; return false
        }
        _ = try? await firstPicker.evaluateJavaScript("window.webkit.messageHandlers.botAppearance.postMessage({action:'shape',value:'hard',nonce:window.plaudeAppearanceToken});true")
        try await Task.sleep(for: .milliseconds(80))
        precondition(store.botSetup.shape == "bow", "Reopening a palette revived messages from a closed presentation")
        store.botSetupShowsAppearance = false
        let sameHero = try await actor.evaluateJavaScript("window.homeHero===window.plaudeBot.svg && window.plaudeBot.options.shape==='bow'") as? Bool
        precondition(sameHero == true)
        let outgoingPrimary = button("bot-home-primary")!
        try await press("bot-home-primary"); try await wait { store.botHomeStep == .task }
        _ = (outgoingPrimary as AnyObject).accessibilityPerformPress?()
        precondition(createIDs.isEmpty && store.botHomeStep == .task, "An inactive step retained its keyboard/accessibility action")
        store.botSetup.goal = "帮我研究闹钟的提醒方案。"
        try await wait { all(host).compactMap { $0 as? NSTextView }.contains { $0.string == store.botSetup.goal } }
        let taskEditor = all(host).compactMap { $0 as? NSTextView }.first { $0.string == store.botSetup.goal && $0.isEditable }!
        try await press("bot-home-appearance"); try await wait { store.botSetupShowsAppearance }
        precondition(store.botHomeStep == .task && all(host).contains { $0 === taskEditor }, "Appearance editing replaced the task editor")
        // An external step change also closes its old palette. A late close or
        // WebKit choice cannot steal the new field's focus or change its draft.
        store.botHomeStep = .identity
        try await wait { !store.botSetupShowsAppearance && (window.firstResponder as? NSTextView)?.string == "小蓝" }
        _ = try? await picker!.evaluateJavaScript("window.webkit.messageHandlers.botAppearance.postMessage({action:'shape',value:'hard',nonce:window.plaudeAppearanceToken});true")
        try await Task.sleep(for: .milliseconds(100))
        precondition(store.botSetup.shape == "bow" && (window.firstResponder as? NSTextView)?.string == "小蓝")
        precondition(store.botSetup.goal == "帮我研究闹钟的提醒方案。" && store.botSetup.name == "小蓝")
        precondition(all(host).contains { $0 === nameEditor } && all(host).contains { $0 === taskEditor }, "Changing steps rebuilt the original native editors")
        try await press("bot-home-primary"); try await wait { store.botHomeStep == .task }
        try await capture("bot-setup-task")
        prefs.appearance = "dark"; try await capture("bot-setup-dark"); prefs.appearance = "light"
        window.setContentSize(.init(width: 650, height: 520)); try await capture("bot-setup-compact")
        window.setContentSize(.init(width: 1060, height: 720))
        let storedRequest = UUID().uuidString
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        let legacyFields: [String: JSON] = ["name": .string("小蓝"), "role": .string(store.botSetup.role),
            "instructions": .string(""), "workspace": .string(store.workspace), "avatar_shape": .string("heart"), "avatar_color": .string("clay")]
        let legacyPayload = try encoder.encode(legacyFields)
        defaults.set(["id": storedRequest, "payload": String(decoding: legacyPayload, as: UTF8.self)], forKey: "botMutation." + store.profile + ".create")
        try await press("bot-home-primary")
        try await wait { !store.botSetupOpening && store.botError != nil }
        precondition(store.botSetup.goal == "帮我研究闹钟的提醒方案。" && store.botSetupCreatedID == nil && store.botHomeStep == .task)
        // A lost ACK can be followed by a roster that already contains the
        // created name. Back/forward must still replay the original request.
        if case .object(var data) = rows {
            data["bots"] = .array(data["bots"]!.array + [.object(["id": .string("home-created"), "name": .string("小蓝"), "role": .string("研究与整理"), "sessionID": .string("home-created-session"), "revision": .string("home-created-1"), "workspace": .string("/tmp")])]); rows = .object(data)
        }
        await store.refreshBotTeam()
        try await press("bot-home-back"); try await wait { store.botHomeStep == .identity }
        try await press("bot-home-back"); try await wait { store.botHomeStep == .welcome }
        try await press("bot-home-appearance"); try await wait { store.botHomeStep == .identity }
        precondition(store.botSetup.name == "小蓝" && store.botSetupNameValid)
        try await press("bot-home-primary"); try await wait { store.botHomeStep == .task }
        fail = false; try await press("bot-home-primary")
        try await wait { createIDs.count == 2 }
        store.page = .botTeam
        try await wait { !store.botSetupOpening }
        precondition(store.page == .botTeam && store.botSetupCreatedID == "home-created" &&
            createIDs == [storedRequest, storedRequest] && createShapes == ["heart", "heart"],
            "The replacement avatar lost an already submitted creation request")
        if case .object(var data) = rows { data["bots"] = .array(data["bots"]!.array.filter { $0["id"].string != "home-created" }); rows = .object(data) }
        await store.refreshBotTeam()
        store.page = .botHome; try await press("bot-home-primary")
        try await wait { !store.botSetupOpening && store.botError != nil }
        precondition(createIDs.count == 2 && store.botSetupCreatedID == "home-created", "Reopening a created identity duplicated it")
        let result: [String: Any] = ["passed": true, "scope": "Native presentation and transaction fixture; no native profiles or model requests created", "defaultInitialPageWithExistingTeam": true, "sharedComposerAndThreeCreationPresets": true, "actualAccessibleButtons": true, "sameHeroAcrossSteps": true, "sameNativeEditorsAcrossSteps": true, "motionEnabled": motionEnabled, "nativeHeroPositionSamples": motionSamples, "intermediateLayoutPositions": positions.count, "interruptedReturnSettles": true, "inactiveActionsRejected": true, "appearanceBridge": true, "stalePaletteDoesNotStealFocus": true, "landingLocales": ["zh-CN", "en-US", "ja-JP"], "backRetainsDraft": true, "failedCreateRetainsDraft": true, "sameRetryIdentity": true, "observedCreationRetainsOriginalRequest": true, "lateCreatePreservesNavigation": true, "createdIdentityNotDuplicatedOnOpenFailure": true]
        try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("bot-home.json"))
        try JSONSerialization.data(withJSONObject: ["homeFrame": NSStringFromRect(homeFrame), "idleTransforms": idleTransforms, "portraitWidthSamples": widthSamples, "motionEnabled": motionEnabled], options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("home-presence.json"))
        print("PASS: Bot work entry and identity presets, keyboard entry, interrupted layout, persistent native editors, palette focus, drafts and creation identity")
    }
}
